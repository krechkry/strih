// Ported from Bombocut/Model/ExportRange.swift (iOS 1.5 08): export part of the timeline. An In point and an Out point,
// set with the two buttons next to Play when nothing is selected and moved with the marks on the ruler. Saved in the
// project (key `exportRange`), undoable. Times are timeline seconds; the end is where the export stops.
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import kotlin.math.abs

/**
 * The project with everything after timeline time `t` left out (the clip under it ends there, the ones after go), so an
 * export of a part renders no more than it needs. Times before `t` stay as they are: layers, captions, keyframes and
 * effects land where they did. Nothing changes when `t` is at or past the end.
 */
fun Project.cutAfter(t: Double): Project {
    if (t >= duration - 1e-6 || clips.isEmpty()) return this
    val starts = clipStarts
    val k = clips.indices.lastOrNull { starts[it] < t - 1e-6 } ?: return this
    val c = clips[k]
    val local = (t - starts[k]).coerceIn(0.05, c.duration)
    val out = c.retime.source(local).coerceIn(c.inPoint + 0.01, c.outPoint)
    // its way out (fade, slide) belongs to its real end, past the cut: not at the cut
    val kept = clips.subList(0, k) + c.copy(outPoint = out, fadeOut = 0.0, anim = c.anim.copy(outAnim = MotionAnim.none))
    // the same for the Stack the cut runs through
    val stacks2 = stacks.map { st -> if (c.id in st.clipIDs) st.copy(fadeOut = 0.0, anim = st.anim.copy(outAnim = MotionAnim.none)) else st }
    return copy(clips = kept, stacks = stacks2).cleanStacks()
}

/**
 * The project with the clips well before timeline time `t` played from `blank` instead (a tiny silent still video
 * `blankLength` s long), so an export of a part doesn't decode and work out footage that is cut away afterwards. Each
 * such clip keeps its id, length and way in, so every time stays where it was; a clip in a Stack, longer than the
 * blank, or within `margin` s of `t` (a transition into the part needs the clip before it) stays as it is. Nothing
 * changes when the clips' starts would move.
 */
fun Project.blankBefore(t: Double, blank: String, blankLength: Double, margin: Double = 3.0): Project {
    if (t <= margin || clips.isEmpty()) return this
    val starts = clipStarts
    var changed = false
    val out = clips.mapIndexed { k, c ->
        val d = c.duration
        if (starts[k] + d > t - margin || d > blankLength - 2.0 || stack(c.id) != null || c.mediaFile == blank) c
        else {
            changed = true
            // footage on both sides, so a transition takes the same room as before
            Clip(mediaFile = blank, sourceDuration = blankLength, inPoint = 1.0, outPoint = 1.0 + d, still = true).copy(id = c.id, cut = c.cut)
        }
    }
    if (!changed) return this
    val p = copy(clips = out)
    val s2 = p.clipStarts
    return if (s2.indices.all { abs(s2[it] - starts[it]) < 1e-6 } && abs(p.duration - duration) < 1e-6) p else this
}

@KeepGeneratedSerializer @Serializable(with = ExportRangeKeep::class)
data class ExportRange(val start: Double, val end: Double, override val extra: Extra? = null) : Keeps {
    val length: Double get() = end - start

    /** The range inside a video `duration` long: null when too little of it is left. */
    fun clamped(duration: Double): ExportRange? {
        val s = start.coerceIn(0.0, maxOf(0.0, duration)); val e = end.coerceIn(0.0, maxOf(0.0, duration))
        return if (e - s >= MIN - 1e-9) ExportRange(s, e) else null
    }

    /** One mark dragged to `t`: at least MIN away from the other one and inside the video. */
    fun moving(isStart: Boolean, t: Double, duration: Double): ExportRange =
        if (isStart) copy(start = minOf(maxOf(0.0, t), end - MIN)) else copy(end = maxOf(minOf(duration, t), start + MIN))

    /** The export's frames on its own frame grid: the first one and the one after the last. */
    fun frames(fd: Double): Pair<Int, Int> {
        val first = maxOf(0, Math.round(start / fd).toInt())
        return first to maxOf(first + 1, Math.round(end / fd).toInt())
    }

    companion object {
        /** The shortest part that can be exported (seconds). */
        const val MIN = 0.1

        /** "[ In" at `t`: the start goes there; the end stays unless it would come before it. */
        fun settingIn(old: ExportRange?, t0: Double, duration: Double): ExportRange? {
            val t = t0.coerceIn(0.0, maxOf(0.0, duration))
            if (duration - t < MIN - 1e-9) return null
            var end = old?.clamped(duration)?.end ?: duration
            if (end - t < MIN - 1e-9) end = duration
            return ExportRange(t, end)
        }

        /** "Out ]" at `t`: the end goes there; the start stays unless it would come after it. */
        fun settingOut(old: ExportRange?, t0: Double, duration: Double): ExportRange? {
            val t = t0.coerceIn(0.0, maxOf(0.0, duration))
            if (t < MIN - 1e-9) return null
            var start = old?.clamped(duration)?.start ?: 0.0
            if (t - start < MIN - 1e-9) start = 0.0
            return ExportRange(start, t)
        }

        /** A dragged mark at `t`: the nearest cut within `cutReach` wins, else the nearest of `others` within `reach`. */
        fun snap(t: Double, cuts: List<Double>, others: List<Double>, cutReach: Double, reach: Double): Double? {
            cuts.minByOrNull { abs(it - t) }?.let { if (abs(it - t) <= cutReach) return it }
            others.minByOrNull { abs(it - t) }?.let { if (abs(it - t) <= reach) return it }
            return null
        }
    }
}
