// Ported from Bombocut/Model/Tempo.swift (iOS 1.4, b5c2bfc): the project's own tempo, typed in like in a music app.
// Beats per minute, where the first beat is on the timeline and how many beats make a bar. Kept while off.
package cz.krechler.bombocut.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlin.math.abs
import kotlin.math.ceil

@Serializable
private data class TempoStored(val bpm: Double, val offset: Double? = null, val beatsPerBar: Int? = null,
                               val on: Boolean? = null, val note: Int? = null, val extra: Extra? = null)

/** Missing keys take their defaults; the numbers are kept in range on the way in (Swift init(from:)). */
object ProjectTempoSerializer : KeepingSerializer<ProjectTempo>({ ProjectTempoPlain }, none, { ProjectTempoPlain.stored })

private object ProjectTempoPlain : KSerializer<ProjectTempo> {
    val stored = TempoStored.serializer()
    override val descriptor: SerialDescriptor = stored.descriptor
    override fun deserialize(decoder: Decoder): ProjectTempo {
        val s = decoder.decodeSerializableValue(stored)
        return ProjectTempo.make(s.bpm, s.offset ?: 0.0, s.beatsPerBar ?: 4, s.on ?: true, s.note).copy(extra = s.extra)
    }
    override fun serialize(encoder: Encoder, value: ProjectTempo) =
        encoder.encodeSerializableValue(stored, TempoStored(value.bpm, value.offset, value.beatsPerBar, value.on, value.note, value.extra))
}

@Serializable(with = ProjectTempoSerializer::class)
data class ProjectTempo(
    /** Beats per minute (decimals allowed, 20 to 400). */
    val bpm: Double,
    /** Where a bar starts on the timeline (seconds); the grid runs both ways from here. */
    val offset: Double = 0.0,
    /** Beats in a bar (4 = 4/4). */
    val beatsPerBar: Int = 4,
    /** The grid and the snapping (off keeps the numbers). */
    val on: Boolean = true,
    /** Which marks: 1 = every bar, 2 = every other beat, 4 = every beat (null), 8 = halves, 16 = quarters. */
    val note: Int? = null,
    override val extra: Extra? = null,
) : Keeps {
    /** Seconds from one beat to the next. */
    val beat: Double get() = 60 / clamped(bpm)

    data class Mark(val t: Double, val level: Int)

    /** Every mark from `from` to `to` and how strong it is (2 = bar, 1 = beat, 0 = between beats). */
    fun marks(from: Double, to: Double, note: Int? = null): List<Mark> {
        val n = note ?: this.note ?: 4
        val bar = maxOf(1, beatsPerBar)
        val step: Double; val per: Int
        if (n >= 4) { per = maxOf(1, n / 4); step = beat / per }
        else { per = 1; step = if (n == 1) beat * bar else beat * (4 / maxOf(n, 1)) }
        if (to < from || step <= 1e-4 || (to - from) / step >= 200_000) return emptyList()
        val out = mutableListOf<Mark>()
        var k = ceil((from - offset) / step).toInt()
        while (true) {
            val t = offset + k * step
            if (t > to + 1e-9) break
            val level = when {
                n >= 4 -> if (k % per != 0) 0 else { val b = k / per; if (((b % bar) + bar) % bar == 0) 2 else 1 }
                n == 1 -> 2
                else -> { val beats = k * (4 / maxOf(n, 1)); if (((beats % bar) + bar) % bar == 0) 2 else 1 }
            }
            out.add(Mark(t, level))
            k++
        }
        return out
    }

    fun times(from: Double, to: Double, note: Int? = null): List<Double> = marks(from, to, note).map { it.t }

    /** The nearest mark to `t` (at the tempo's note). */
    fun nearest(t: Double, note: Int? = null): Double {
        val span = beat * maxOf(1, beatsPerBar) * 2
        return marks(t - span, t + span, note).minByOrNull { abs(it.t - t) }?.t ?: t
    }

    companion object {
        val range = 20.0..400.0
        fun clamped(bpm: Double): Double = (if (bpm.isFinite()) bpm else 120.0).coerceIn(range.start, range.endInclusive)
        /** Swift's init: bpm kept in range, at least one beat in a bar. */
        fun make(bpm: Double, offset: Double = 0.0, beatsPerBar: Int = 4, on: Boolean = true, note: Int? = null) =
            ProjectTempo(clamped(bpm), offset, maxOf(1, beatsPerBar), on, note)

        /** A first beat at `t` moved to the bar nearest the timeline's start (the same grid, a tidier number). */
        fun tidyOffset(t: Double, bpm: Double, beatsPerBar: Int): Double {
            val bar = 60 / clamped(bpm) * maxOf(1, beatsPerBar)
            if (bar <= 0 || !t.isFinite()) return 0.0
            val r = t % bar
            return if (r < 0) r + bar else r
        }
    }
}

/** Tap tempo: taps on the beat, the tempo from their spacing (a pause of more than 2 s starts over). */
class TapTempo {
    val taps = mutableListOf<Double>()

    /** Adds a tap at `t` (seconds, any clock) and gives the tempo once there are at least two taps. */
    fun tap(t: Double): Double? {
        val last = taps.lastOrNull()
        if (last != null && (t - last > 2 || t <= last)) taps.clear()
        taps.add(t)
        if (taps.size > 8) repeat(taps.size - 8) { taps.removeAt(0) }
        if (taps.size < 2) return null
        val gap = (taps.last() - taps.first()) / (taps.size - 1)
        return if (gap > 0) ProjectTempo.clamped(60 / gap) else null
    }
}
