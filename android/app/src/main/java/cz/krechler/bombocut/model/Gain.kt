// Ported from Bombocut/Model/Gain.swift (iOS 1bc4c77, branch ios-1.4-08-hlasitost-db). Volume in decibels.
// Projects keep a plain gain (1 = 0 dB, 0.5 = about -6 dB, 0 = silent), so older projects open exactly as they
// were; the panels show and set it in dB, from silence to +32 dB. Above 0 dB the sound gets louder (preview and
// export alike) and may clip: that is allowed.
package cz.krechler.bombocut.model

import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.pow

object Gain {
    const val maxDB = 32.0
    const val minDB = -32.0
    /** Gain at +32 dB (about 39.8). */
    val max = gain(db = maxDB)
    /** Below this it counts as silent. */
    const val silent = 0.001

    /** dB from a gain (-infinity for silence). */
    fun db(gain: Double): Double = if (gain <= silent) Double.NEGATIVE_INFINITY else 20 * log10(gain)

    /** Gain from dB (-infinity: 0). */
    fun gain(db: Double): Double = if (db.isFinite()) 10.0.pow(db / 20) else 0.0

    /** The label next to the slider: "0 dB", "+6 dB", "-3.5 dB", "-∞ dB" (always a dot, like Swift String(format:)). */
    fun label(gain: Double): String {
        val d = db(gain)
        if (!d.isFinite()) return "-∞ dB"
        val r = step(d)
        if (abs(r) < 0.05) return "0 dB"
        val text = if (abs(r) < 10 && r != swiftRound(r)) cz.krechler.bombocut.app.fmt("%.1f", abs(r))
                   else swiftRound(abs(r)).toInt().toString()
        return (if (r > 0) "+" else "-") + text + " dB"
    }

    /** Rounded to the slider's steps: half a dB near 0, whole dB further out. */
    fun step(db: Double): Double = if (abs(db) < 6) swiftRound(db * 2) / 2 else swiftRound(db)

    // MARK: Slider

    /** The very left of the slider (up to here) is silence. */
    const val silentEnd = 0.01
    /** Bend of the slider: values near 0 dB get more room than the far ends. */
    private const val curve = 1.6

    /** Slider position (0..1) for a gain: middle = 0 dB, left end = silence, right end = +32 dB. */
    fun position(gain: Double): Double {
        val d = db(gain)
        if (!d.isFinite()) return 0.0
        val c = d.coerceIn(minDB, maxDB) / maxDB                     // -1..1
        val x = (if (c < 0) -1 else 1) * abs(c).pow(1 / curve)
        return silentEnd + (x + 1) / 2 * (1 - silentEnd)
    }

    /** Gain for a slider position (Swift: gain(position:)), on the slider's steps (snaps to 0 dB around the middle). */
    fun fromPosition(p: Double): Double {
        if (p <= silentEnd * 0.5) return 0.0
        val x = ((p - silentEnd) / (1 - silentEnd)).coerceIn(0.0, 1.0) * 2 - 1   // -1..1
        val d = step((if (x < 0) -1 else 1) * abs(x).pow(curve) * maxDB)
        return if (abs(d) < 0.05) 1.0 else gain(db = d)
    }

    /** Swift's .rounded(): half away from zero (Kotlin's round() goes to even). */
    private fun swiftRound(v: Double): Double = if (v < 0) -Math.round(-v).toDouble() else Math.round(v).toDouble()
}
