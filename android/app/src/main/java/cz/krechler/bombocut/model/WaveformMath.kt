// Ported from Bombocut/Engine/Waveform.swift (iOS 1.3.2): the peaks kept for a file (100 a second, shaped louder
// looking) and the columns WaveformShape draws for a stretch of it, with the fades bending it down at the ends.
package cz.krechler.bombocut.model

import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.pow
import kotlin.math.sqrt

object WaveformMath {
    /** Peaks a second (one per 10 ms). */
    const val rate = 100.0

    /** The loudest of every `per` samples (0...1), the last partial group too. */
    fun peaks(samples: FloatArray, per: Int): FloatArray {
        if (samples.isEmpty() || per <= 0) return FloatArray(0)
        val n = (samples.size + per - 1) / per
        return FloatArray(n) { k ->
            var m = 0f
            val end = minOf(samples.size, (k + 1) * per)
            for (i in k * per until end) { val v = kotlin.math.abs(samples[i]); if (v > m) m = v }
            minOf(1f, m)
        }
    }

    /** Louder looking, like editors draw it (quiet parts still visible): sqrt of the level against the loudest. */
    fun shaped(raw: FloatArray): FloatArray {
        val top = maxOf(raw.maxOrNull() ?: 1f, 0.05f)
        return FloatArray(raw.size) { minOf(1f, sqrt(raw[it] / top)) }
    }

    /** As stored in the cache (one byte each) and back. */
    fun toBytes(p: FloatArray): ByteArray = ByteArray(p.size) { Math.round(p[it] * 255).coerceIn(0, 255).toByte() }
    fun fromBytes(b: ByteArray): FloatArray = FloatArray(b.size) { (b[it].toInt() and 0xFF) / 255f }

    /**
     * Column heights (0...1, of the drawing's height) for `n` columns showing `length` seconds of the file from
     * `from`, the loudest column at 0.66 (so quiet sounds still show their shape); `fadeIn` / `fadeOut` as parts
     * of the width. All 0 when there's nothing to show. iOS 1.4 `retime`: with `source` (a clip's Retime, local
     * seconds to file seconds) the width is `local` seconds of the clip's time on the timeline, each column showing
     * the file seconds played there (speed and speed curves); `from` / `length` are not used then.
     */
    fun columns(peaks: FloatArray, from: Double, length: Double, n: Int, fadeIn: Double = 0.0, fadeOut: Double = 0.0,
                source: ((Double) -> Double)? = null, local: Double = 0.0): FloatArray {
        val out = FloatArray(maxOf(n, 0))
        if (peaks.isEmpty() || (if (source != null) local else length) <= 0 || n <= 0) return out
        val per = length / n
        val localPer = local / n
        // file seconds at the left edge of column k
        fun at(k: Int): Double = if (source != null) source(k * localPer) else from + k * per
        // the cache keeps sqrt(level / file's loudest): back to the level, then scaled to this stretch's loudest
        val cols = DoubleArray(n)
        var top = 0.0
        for (k in 0 until n) {
            // a reversed stretch reads the other way: the two edges in order
            val e0 = at(k); val e1 = at(k + 1)
            val a = maxOf(0, floor(minOf(e0, e1) * rate).toInt())
            val z = minOf(peaks.size, maxOf(a + 1, ceil(maxOf(e0, e1) * rate).toInt()))
            if (a >= z) continue
            var m = 0f
            for (i in a until z) if (peaks[i] > m) m = peaks[i]
            val level = m.toDouble() * m
            cols[k] = level
            if (level > top) top = level
        }
        if (top <= 0.0001) return out
        for (k in 0 until n) {
            val u = (k + 0.5) / n
            out[k] = (0.66 * (cols[k] / top).pow(0.7) * gain(u, fadeIn, fadeOut)).toFloat()
        }
        return out
    }

    private fun gain(u: Double, fadeIn: Double, fadeOut: Double): Double {
        var g = 1.0
        if (fadeIn > 0.0001 && u < fadeIn) g = minOf(g, u / fadeIn)
        if (fadeOut > 0.0001 && u > 1 - fadeOut) g = minOf(g, (1 - u) / fadeOut)
        return maxOf(0.0, g)
    }
}
