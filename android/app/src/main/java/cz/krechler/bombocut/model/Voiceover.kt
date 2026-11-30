// Ported from Bombocut/Engine/Voiceover.swift (iOS 1.4, AUD-02): where a take goes on the timeline and the live
// meter (pure; VoiceoverTest checks iOS VoiceoverTimingTests' numbers).
package cz.krechler.bombocut.model

import kotlin.math.log10
import kotlin.math.sqrt

object VoiceoverTiming {
    data class Spot(val start: Double, val inPoint: Double, val duration: Double)

    /**
     * `firstTimeline`: the timeline time of the take's first sample. `from`: where the picture started playing.
     * The pre-roll before `from` is skipped with the in point; nothing reaches past the video's end; under 0.3 s
     * is no take.
     */
    fun place(firstTimeline: Double, from: Double, takeLength: Double, projectDuration: Double): Spot? {
        val start = maxOf(0.0, maxOf(from, firstTimeline))
        val inPoint = maxOf(0.0, start - firstTimeline)
        val duration = minOf(takeLength - inPoint, projectDuration - start)
        if (duration < 0.3) return null
        return Spot(start, inPoint, duration)
    }

    /** The timeline time at clock time `heard` (seconds), from one reading of the player: at `clock` it was at `item`. */
    fun timeline(heard: Double, anchorItem: Double, anchorClock: Double, rate: Double = 1.0): Double =
        anchorItem + (heard - anchorClock) * rate

    /** RMS as 0...1 on a dB scale (-50 dB = 0), for the live waveform. */
    fun level(samples: ShortArray, count: Int = samples.size): Float {
        if (count <= 0) return 0f
        var sum = 0.0
        for (i in 0 until count) { val v = samples[i] / 32768.0; sum += v * v }
        val rms = sqrt(sum / count)
        val db = 20 * log10(maxOf(rms, 1e-6))
        return ((db + 50) / 50).coerceIn(0.0, 1.0).toFloat()
    }

    /** "0:12" for the REC clock. */
    fun clock(s: Double): String { val t = maxOf(0, s.toInt()); return "${t / 60}:" + (t % 60).toString().padStart(2, '0') }

    /** Next "Voice n": one more than the voiceovers already in the project. */
    fun nextNumber(p: Project): Int = p.audio.count { it.file.startsWith("voiceover-") } + 1
}
