// Ported from Bombocut/Model/ExportRange.swift (iOS 1.5 08): export part of the timeline. An In point and an Out point,
// set with the two buttons next to Play when nothing is selected and moved with the marks on the ruler. Saved in the
// project (key `exportRange`), undoable. Times are timeline seconds; the end is where the export stops.
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import kotlin.math.abs

@Serializable
data class ExportRange(val start: Double, val end: Double) {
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
