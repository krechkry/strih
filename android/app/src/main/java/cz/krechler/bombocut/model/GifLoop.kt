// Ported from Bombocut/Model/GifLoop.swift (iOS 1.5): where a GIF's loops end on the timeline, and an edge dragged
// near one lands on it. (The first length of a new GIF is in engine/GifVideo.kt.)
package cz.krechler.bombocut.model

import kotlin.math.abs
import kotlin.math.floor

object GifLoop {
    /** Timeline moments where a loop ends, for a block whose footage starts (source 0) at `origin` and plays `loop`
     *  source seconds per loop at `rate`. Only those strictly inside `from`..`to`. */
    fun ends(origin: Double, loop: Double, rate: Double, from: Double, to: Double): List<Double> {
        val step = loop / maxOf(rate, 0.01)
        if (step <= 0.02 || to <= from) return emptyList()
        val out = ArrayList<Double>()
        var k = maxOf(1, floor((from - origin) / step).toInt() + 1)
        while (out.size < 2000) {
            val t = origin + k * step
            if (t >= to - 1e-6) break
            if (t > from + 1e-6) out.add(t)
            k++
        }
        return out
    }

    /** An edge at timeline `t` lands on the nearest loop end within `reach` (null: none near). */
    fun snap(t: Double, origin: Double, loop: Double, rate: Double, reach: Double): Double? {
        val step = loop / maxOf(rate, 0.01)
        if (step <= 0.02) return null
        val k = Math.round((t - origin) / step)
        if (k < 0) return null
        val e = origin + k * step
        return if (abs(e - t) <= reach) e else null
    }
}
