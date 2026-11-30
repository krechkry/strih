// A clip's colors over its time on the timeline (iOS: the compositor asks LookState for the look at each frame, then
// EffectsRenderer.color and FilterRenderer.apply). Android bakes the colors into LUTs, so between two keyframes the
// look is sampled `steps` times and the GPU mixes the two samples around the frame (ClipColor.kt). Pure math.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.EaseDir
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.Keyframe
import kotlin.math.floor

/**
 * `zero`: the timeline second where the clip's own output time 0 would be (its start, before any head a
 * transition cuts off), which is what Media3 hands effects as the frame's presentation time.
 */
class ColorTimeline(keyframes: List<Keyframe>, effects: Effects, private val toSource: (Double) -> Double, val steps: Int = 8) {
    /** A clip's colors (keyframes on its source time). */
    constructor(clip: Clip, zero: Double, steps: Int = 8) : this(clip.keyframes, clip.effects, { t ->
        val rt = clip.retime
        rt.source((t - zero).coerceIn(0.0, rt.outDuration))
    }, steps)

    /** The look's colors at a moment: `a` and `b` mixed by `mix` (0 = all a). */
    data class Sample(val a: Effects, val b: Effects, val mix: Double)

    private val keys = keyframes.sortedBy { it.t }
    private val colors = keys.map { LookColor.colorPart(it.look.effects) }

    /** No keyframe changes a color: one LUT for the whole clip. */
    val isStatic: Boolean = colors.size < 2 || colors.all { it == colors[0] }

    /** The colors when they never change (keyframes or not). */
    val fixed: Effects = colors.firstOrNull() ?: LookColor.colorPart(effects)

    /** The keyframes' time (a clip's source second, a Stack's own second) at timeline second `t`. */
    fun source(t: Double): Double = toSource(t)

    /** The colors at timeline second `t` (Swift lookAt on the keyframes, the easing included). */
    fun at(t: Double): Sample {
        if (isStatic) return Sample(fixed, fixed, 0.0)
        val s = source(t)
        if (s <= keys.first().t) return Sample(colors.first(), colors.first(), 0.0)
        if (s >= keys.last().t) return Sample(colors.last(), colors.last(), 0.0)
        var i = 0
        while (i < keys.size - 2 && s > keys[i + 1].t) i += 1
        val a = keys[i]; val b = keys[i + 1]
        if (colors[i] == colors[i + 1]) return Sample(colors[i], colors[i], 0.0)
        var f = ((s - a.t) / maxOf(b.t - a.t, 1e-9)).coerceIn(0.0, 1.0)
        f = a.ease.apply(f, a.easeDir ?: EaseDir.both)
        val x = f * steps
        val j = floor(x).toInt().coerceIn(0, steps - 1)
        return Sample(sample(i, j), sample(i, j + 1), (x - j).coerceIn(0.0, 1.0))
    }

    /** The colors `j / steps` of the way from keyframe i to the next. */
    fun sample(i: Int, j: Int): Effects = when (j) {
        0 -> colors[i]
        steps -> colors[i + 1]
        else -> LookColor.colorPart(Effects.lerp(colors[i], colors[i + 1], j.toDouble() / steps))
    }

    /** Every look a LUT is needed for, in play order (made ahead of time). */
    fun all(): List<Effects> {
        if (isStatic) return listOf(fixed)
        val out = LinkedHashSet<Effects>()
        for (i in 0 until keys.size - 1) {
            if (colors[i] == colors[i + 1]) { out.add(colors[i]); continue }
            for (j in 0..steps) out.add(sample(i, j))
        }
        return out.toList()
    }
}
