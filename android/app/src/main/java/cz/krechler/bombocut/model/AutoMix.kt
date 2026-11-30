// Ported from Bombocut/Model/AutoMix.swift (iOS 1.4, AUD-05): Auto Mix's stored state (the same JSON), the plan
// (volumes, ducks, guesses), the ducking envelope, the BS.1770 loudness meter and the export's master limiter.
// All pure (AutoMixTest checks the same numbers as iOS AutoMixTests).
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import java.util.UUID
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.pow

@Serializable
enum class MixCategory {
    dialogue, music, effects, ambience;
    val title: String get() = when (this) { dialogue -> "Dialogue"; music -> "Music"; effects -> "Effects"; ambience -> "Ambience" }
}

/** Where the video goes: the loudness the master stage aims for at export. */
@Serializable
enum class LoudnessTarget {
    instagram, tiktok, youtube, facebook, podcast, tv, none;

    val title: String get() = when (this) {
        instagram -> "Instagram"; tiktok -> "TikTok"; youtube -> "YouTube"; facebook -> "Facebook"
        podcast -> "Podcast"; tv -> "TV"; none -> "Balance only"
    }

    /** Integrated loudness (LUFS): short-form apps louder, YouTube / Facebook -14, podcasts -16, TV (EBU R128) -23. */
    val lufs: Double? get() = when (this) {
        instagram, tiktok -> -12.0
        youtube, facebook -> -14.0
        podcast -> -16.0
        tv -> -23.0
        none -> null
    }

    /** Highest peak allowed (dBFS; the limiter keeps half a dB under it). */
    val ceiling: Double get() = -1.0
}

@Serializable
data class AutoMixSettings(
    val target: LoudnessTarget = LoudnessTarget.instagram,
    val levelDialogue: Boolean = true,
    val duckMusic: Boolean = true,
    /** How far music / ambience go down under speech (dB). */
    val duckDB: Double = 10.0,
    val balanceEffects: Boolean = true,
)

@Serializable
data class TimeSpan(val start: Double, val end: Double)

/** A sound item turned down under speech (timeline seconds). */
@Serializable
data class AutoMixDuck(
    @Serializable(with = UUIDSerializer::class) val audioID: UUID,
    val spans: List<TimeSpan>,
    val depthDB: Double,
)

/** One sound Auto Mix found: a clip's own sound or a sound item. */
@Serializable
data class AutoMixSource(
    @Serializable(with = UUIDSerializer::class) val id: UUID,
    val isClip: Boolean,
    val name: String,
    /** What it was heard as. */
    val guessed: MixCategory,
    /** What it's mixed as (the user can change it). */
    val category: MixCategory,
    /** Gated integrated loudness of its used part at volume 100 % (null: silent). */
    val lufs: Double? = null,
    /** Loudness of just its speech (dialogue levels by this). */
    val speechLUFS: Double? = null,
    /** Its loudest moment (momentary loudness, 400 ms). */
    val peakLUFS: Double? = null,
    /** Where it is on the timeline. */
    val span: TimeSpan,
    /** Where it has speech (timeline seconds). */
    val speech: List<TimeSpan> = emptyList(),
    /** The volume it had before Auto Mix (Remove puts it back). */
    val before: Double = 1.0,
)

/** What the project keeps after Auto Mix ran. */
@Serializable
data class AutoMixState(
    val settings: AutoMixSettings = AutoMixSettings(),
    val sources: List<AutoMixSource> = emptyList(),
    val ducks: List<AutoMixDuck> = emptyList(),
) {
    fun duck(audio: UUID): AutoMixDuck? = ducks.firstOrNull { it.audioID == audio }
}

// MARK: The plan

object AutoMixPlan {
    /** Relative levels (LUFS) the mix aims for before the master stage. */
    const val dialogue = -16.0
    const val musicUnder = -20.0
    const val musicAlone = -16.0
    const val effects = -20.0
    const val ambience = -26.0

    /** How loud the loudest moment of each kind may get (momentary LUFS, before the master stage). */
    const val dialoguePeak = dialogue + 6
    const val effectsPeak = dialogue - 2
    const val musicPeakUnder = dialogue - 1
    const val musicPeakAlone = dialogue + 6
    const val ambiencePeak = ambience + 4
    /** Effects are never pushed up more than this (a quiet whoosh stays a whoosh). */
    const val effectsMaxBoost = 3.0

    /**
     * Volume per source (0...1). Volumes only turn things down, so the loudest wish is 100 % and the rest is
     * relative; the master stage at export brings the whole mix to the platform.
     */
    fun volumes(sources: List<AutoMixSource>, s: AutoMixSettings): Map<UUID, Double> {
        val hasDialogue = sources.any { it.category == MixCategory.dialogue && it.lufs != null }
        val gain = LinkedHashMap<UUID, Double>()
        for (src in sources) {
            val measured = (if (src.category == MixCategory.dialogue) (src.speechLUFS ?: src.lufs) else src.lufs) ?: continue
            var g: Double
            var peakCap: Double? = null
            when (src.category) {
                MixCategory.dialogue -> {
                    g = if (s.levelDialogue) dialogue - measured else 20 * log10(maxOf(src.before, 0.001))
                    peakCap = if (s.levelDialogue) dialoguePeak else null
                }
                MixCategory.music -> {
                    g = (if (hasDialogue) musicUnder else musicAlone) - measured
                    peakCap = if (hasDialogue) musicPeakUnder else musicPeakAlone
                }
                MixCategory.effects -> {
                    if (s.balanceEffects) {
                        // by its loudest moment (an effect is short: its average says little), never pushed up much
                        g = minOf(src.peakLUFS?.let { effectsPeak - it } ?: (effects - measured), effectsMaxBoost)
                        peakCap = effectsPeak
                    } else g = 20 * log10(maxOf(src.before, 0.001))
                }
                MixCategory.ambience -> {
                    g = ambience - measured
                    peakCap = ambiencePeak
                }
            }
            val peak = src.peakLUFS
            if (peakCap != null && peak != null) g = minOf(g, peakCap - peak)
            gain[src.id] = g
        }
        val top = gain.values.maxOrNull() ?: return emptyMap()
        val shift = maxOf(0.0, top)
        return gain.mapValues { (_, g) -> 10.0.pow((g - shift) / 20).coerceIn(0.005, 1.0) }
    }

    /** Music and ambience sound items go down under everyone else's speech. */
    fun ducks(sources: List<AutoMixSource>, s: AutoMixSettings): List<AutoMixDuck> {
        if (!s.duckMusic) return emptyList()
        val out = mutableListOf<AutoMixDuck>()
        for (src in sources) {
            if (src.isClip || (src.category != MixCategory.music && src.category != MixCategory.ambience)) continue
            val speech = sources.filter { it.id != src.id && it.category == MixCategory.dialogue }.flatMap { it.speech }
            val inside = speech.mapNotNull { sp ->
                val a = maxOf(sp.start, src.span.start); val b = minOf(sp.end, src.span.end)
                if (b - a > 0.05) TimeSpan(a, b) else null
            }
            val spans = merge(inside, 0.8)
            if (spans.isNotEmpty()) out.add(AutoMixDuck(src.id, spans, s.duckDB))
        }
        return out
    }

    /** Sorted, overlapping or close (under `gap`) spans joined. */
    fun merge(spans: List<TimeSpan>, gap: Double): List<TimeSpan> {
        val out = mutableListOf<TimeSpan>()
        for (sp in spans.sortedBy { it.start }) {
            val last = out.lastOrNull()
            if (last != null && sp.start - last.end < gap) out[out.size - 1] = last.copy(end = maxOf(last.end, sp.end))
            else out.add(sp)
        }
        return out
    }

    /** Heard as: from the share of ~1 s windows called speech / music. */
    fun guess(speech: Double, music: Double, length: Double, voiceover: Boolean): MixCategory = when {
        voiceover -> MixCategory.dialogue
        speech >= 0.3 && speech >= music -> MixCategory.dialogue
        music >= 0.35 -> MixCategory.music
        speech >= 0.15 -> MixCategory.dialogue
        length <= 8 -> MixCategory.effects
        else -> MixCategory.ambience
    }
}

// MARK: Ducking envelope

object VolumeEnvelope {
    const val attack = 0.25    // music goes down this long before the words
    const val release = 0.6    // and comes back up this long after them

    /** Breakpoints (time, volume) for a sound from `start` to `end` at `volume`, with its fades and ducks. Linear between. */
    fun points(start: Double, end: Double, volume: Double, fadeIn: Double, fadeOut: Double,
               ducks: List<TimeSpan>, depthDB: Double): List<Pair<Double, Double>> {
        if (end <= start) return emptyList()
        val low = 10.0.pow(-abs(depthDB) / 20)
        val times = mutableListOf(start, end)
        if (fadeIn > 0.01) times.add(minOf(end, start + fadeIn))
        if (fadeOut > 0.01) times.add(maxOf(start, end - fadeOut))
        for (d in ducks) times += listOf(d.start - attack, d.start, d.end, d.end + release)
        val ts = times.map { it.coerceIn(start, end) }.toSortedSet().toList()
        fun fade(t: Double): Double {
            var f = 1.0
            if (fadeIn > 0.01) f = minOf(f, (t - start) / fadeIn)
            if (fadeOut > 0.01) f = minOf(f, (end - t) / fadeOut)
            return f.coerceIn(0.0, 1.0)
        }
        fun duck(t: Double): Double {
            var g = 1.0
            for (d in ducks) {
                val k = when {
                    t >= d.start && t <= d.end -> 1.0
                    t < d.start && t > d.start - attack -> (t - (d.start - attack)) / attack
                    t > d.end && t < d.end + release -> 1 - (t - d.end) / release
                    else -> 0.0
                }
                g = minOf(g, 1 - (1 - low) * k)
            }
            return g
        }
        return ts.map { it to volume * fade(it) * duck(it) }
    }

    /** The volume at `t` between the breakpoints (linear; before the first / after the last: theirs). */
    fun at(points: List<Pair<Double, Double>>, t: Double): Double {
        if (points.isEmpty()) return 1.0
        if (t <= points.first().first) return points.first().second
        if (t >= points.last().first) return points.last().second
        var lo = 0; var hi = points.size - 1
        while (hi - lo > 1) { val m = (lo + hi) / 2; if (points[m].first <= t) lo = m else hi = m }
        val (t0, v0) = points[lo]; val (t1, v1) = points[hi]
        return if (t1 - t0 < 1e-9) v1 else v0 + (v1 - v0) * (t - t0) / (t1 - t0)
    }
}

// MARK: Loudness (ITU-R BS.1770-4, 48 kHz)

/**
 * Integrated loudness with K-weighting and the -70 LUFS / -10 LU gates. Interleaved float samples at 48 kHz (the
 * standard's own coefficients, as iOS); Android also measures files at their own rate (44.1 kHz music): the same
 * filters designed for that rate (the RBJ forms pyloudnorm uses), so nothing has to be resampled first.
 */
class LoudnessMeter(channels: Int, sampleRate: Int = 48_000) {
    private class Biquad(val b0: Double, val b1: Double, val b2: Double, val a1: Double, val a2: Double) {
        var z1 = 0.0; var z2 = 0.0
        fun run(x: Double): Double {
            val y = b0 * x + z1
            z1 = b1 * x - a1 * y + z2
            z2 = b2 * x - a2 * y
            return y
        }
    }

    val channels = maxOf(1, channels)
    private val shelf = Array(this.channels) { if (sampleRate == 48_000) Biquad(1.53512485958697, -2.69169618940638, 1.19839281085285, -1.69065929318241, 0.73248077421585) else shelfAt(sampleRate) }
    private val high = Array(this.channels) { if (sampleRate == 48_000) Biquad(1.0, -2.0, 1.0, -1.99004745483398, 0.99007225036621) else highAt(sampleRate) }
    private var sum = 0.0
    private var count = 0
    /** 100 ms of samples. */
    private val step = maxOf(1, sampleRate / 10)

    private companion object {
        fun shelfAt(fs: Int): Biquad {
            val a = 10.0.pow(3.999843853973347 / 40)
            val w0 = 2 * Math.PI * 1681.974450955533 / fs
            val alpha = kotlin.math.sin(w0) / (2 * 0.7071752369554196)
            val c = kotlin.math.cos(w0); val sa = 2 * kotlin.math.sqrt(a) * alpha
            val a0 = (a + 1) - (a - 1) * c + sa
            return Biquad(a * ((a + 1) + (a - 1) * c + sa) / a0, -2 * a * ((a - 1) + (a + 1) * c) / a0,
                          a * ((a + 1) + (a - 1) * c - sa) / a0, 2 * ((a - 1) - (a + 1) * c) / a0, ((a + 1) - (a - 1) * c - sa) / a0)
        }
        fun highAt(fs: Int): Biquad {
            val w0 = 2 * Math.PI * 38.13547087602444 / fs
            val alpha = kotlin.math.sin(w0) / (2 * 0.5003270373238773)
            val c = kotlin.math.cos(w0)
            val a0 = 1 + alpha
            return Biquad(1.0, -2.0, 1.0, -2 * c / a0, (1 - alpha) / a0)
        }
    }
    /** Mean square of each 100 ms step (channels summed). */
    val steps = ArrayList<Double>()

    fun add(samples: FloatArray, from: Int = 0, to: Int = samples.size) {
        val frames = (to - from) / channels
        for (f in 0 until frames) {
            var e = 0.0
            for (c in 0 until channels) {
                val y = high[c].run(shelf[c].run(samples[from + f * channels + c].toDouble()))
                e += y * y
            }
            sum += e
            if (++count == step) { steps.add(sum / step); sum = 0.0; count = 0 }
        }
    }

    /** One stereo frame (no array needed). */
    fun add(l: Float, r: Float) {
        val yl = high[0].run(shelf[0].run(l.toDouble()))
        var e = yl * yl
        if (channels > 1) { val yr = high[1].run(shelf[1].run(r.toDouble())); e += yr * yr }
        sum += e
        if (++count == step) { steps.add(sum / step); sum = 0.0; count = 0 }
    }

    private fun lufs(ms: Double) = -0.691 + 10 * log10(maxOf(ms, 1e-12))

    /** The loudest 400 ms (momentary loudness; a shorter sound: all of it). null when silent. */
    fun momentaryMax(): Double? {
        if (steps.isEmpty()) return null
        val w = minOf(4, steps.size)
        var top = 0.0
        for (i in 0..(steps.size - w)) { var s = 0.0; for (k in i until i + w) s += steps[k]; top = maxOf(top, s / w) }
        val l = lufs(top)
        return if (l > -70) l else null
    }

    /** LUFS of the 400 ms blocks (every 100 ms) whose middle passes `include` (seconds from the first sample). */
    fun integrated(include: (Double) -> Boolean = { true }): Double? {
        if (steps.size < 4) return null
        val blocks = ArrayList<Double>()
        for (i in 0..(steps.size - 4)) {
            if (!include(i * 0.1 + 0.2)) continue
            blocks.add((steps[i] + steps[i + 1] + steps[i + 2] + steps[i + 3]) / 4)
        }
        val loud = blocks.filter { lufs(it) > -70 }
        if (loud.isEmpty()) return null
        val rel = lufs(loud.average()) - 10
        val kept = loud.filter { lufs(it) > rel }
        if (kept.isEmpty()) return null
        return lufs(kept.average())
    }
}

// MARK: Master stage (export)

/** Gain to the platform's loudness plus a look-ahead peak limiter, for interleaved float at 48 kHz (1.3 ms delay). */
class MasterLimiter(gainDB: Double, ceilingDB: Double, val channels: Int = 2, sampleRate: Double = 48_000.0) {
    val gain = 10.0.pow(gainDB / 20).toFloat()
    val ceiling = 10.0.pow(ceilingDB / 20).toFloat()
    val lookahead = 64
    private val ring = FloatArray(lookahead * channels)
    private val need = FloatArray(lookahead) { 1f }
    private var pos = 0
    private var env = 1f
    private val releaseCoef = (1 - exp(-1 / (0.08 * sampleRate))).toFloat()
    private val attackCoef = (1 - exp(-5.0 / 64)).toFloat()

    /** In place: every frame comes out `lookahead` frames later, turned up and kept under the ceiling. */
    fun process(x: FloatArray, from: Int = 0, to: Int = x.size) {
        val frames = (to - from) / channels
        for (f in 0 until frames) {
            val o = from + f * channels
            var peak = 0f
            for (c in 0 until channels) { val v = x[o + c] * gain; x[o + c] = v; peak = maxOf(peak, abs(v)) }
            val fresh = if (peak > ceiling) ceiling / peak else 1f
            var target = fresh
            for (n in need) if (n < target) target = n
            env += if (target < env) (target - env) * attackCoef else (target - env) * releaseCoef
            for (c in 0 until channels) {
                val i = pos * channels + c
                val old = ring[i]
                ring[i] = x[o + c]
                x[o + c] = (old * env).coerceIn(-ceiling, ceiling)
            }
            need[pos] = fresh
            pos = (pos + 1) % lookahead
        }
    }
}
