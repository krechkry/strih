// Ported from Bombocut/Model/AutoMix.swift (iOS 1.4, AUD-05): one tap balances the whole project's sound. Each
// clip sound and sound item is sorted into dialogue / music / effects / ambience, its loudness measured (ITU-R
// BS.1770), the volumes set so dialogue sits level and on top, music and ambience ducked under speech, and at
// export a master stage brings the mix to the platform's loudness with a peak limiter. The plan, the envelope, the
// meter and the limiter are 1:1. Android has no sound classifier like Apple's SoundAnalysis: what a sound is gets
// guessed from where it comes from (clips and voiceovers talk, sound items are music), and you can change it.
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import java.util.UUID
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.tan

@Serializable enum class MixCategory(val title: String) { dialogue("Dialogue"), music("Music"), effects("Effects"), ambience("Ambience") }

/** Where the video goes: the loudness the master stage aims for at export. */
@Serializable
enum class LoudnessTarget(val title: String, val lufs: Double?) {
    instagram("Instagram", -12.0), tiktok("TikTok", -12.0), youtube("YouTube", -14.0), facebook("Facebook", -14.0),
    podcast("Podcast", -16.0), tv("TV", -23.0), none("Balance only", null);
    /** Highest peak allowed (dBFS). */
    val ceiling: Double get() = -1.0
}

@KeepGeneratedSerializer @Serializable(with = AutoMixSettingsKeep::class)
data class AutoMixSettings(
    val target: LoudnessTarget = LoudnessTarget.instagram,
    val levelDialogue: Boolean = true,
    val duckMusic: Boolean = true,
    /** How far music / ambience go down under speech (dB). */
    val duckDB: Double = 10.0,
    val balanceEffects: Boolean = true,
    override val extra: Extra? = null,
) : Keeps

@KeepGeneratedSerializer @Serializable(with = TimeSpanKeep::class) data class TimeSpan(val start: Double, val end: Double, override val extra: Extra? = null) : Keeps

/** A sound item turned down under speech (timeline seconds). */
@KeepGeneratedSerializer @Serializable(with = AutoMixDuckKeep::class)
data class AutoMixDuck(@Serializable(with = UUIDSerializer::class) val audioID: UUID, val spans: List<TimeSpan>, val depthDB: Double, override val extra: Extra? = null) : Keeps

/** One sound Auto Mix found: a clip's own sound or a sound item. */
@KeepGeneratedSerializer @Serializable(with = AutoMixSourceKeep::class)
data class AutoMixSource(
    @Serializable(with = UUIDSerializer::class) val id: UUID,
    val isClip: Boolean,
    val name: String,
    val guessed: MixCategory,
    val category: MixCategory,
    val lufs: Double? = null,
    val speechLUFS: Double? = null,
    val peakLUFS: Double? = null,
    val span: TimeSpan,
    val speech: List<TimeSpan> = emptyList(),
    /** The volume it had before Auto Mix (Remove puts it back). */
    val before: Double,
    override val extra: Extra? = null,
) : Keeps

/** What the project keeps after Auto Mix ran. */
@KeepGeneratedSerializer @Serializable(with = AutoMixStateKeep::class)
data class AutoMixState(val settings: AutoMixSettings = AutoMixSettings(), val sources: List<AutoMixSource> = emptyList(),
                        val ducks: List<AutoMixDuck> = emptyList(), override val extra: Extra? = null) : Keeps {
    fun duck(audio: UUID): AutoMixDuck? = ducks.firstOrNull { it.audioID == audio }
}

object AutoMixPlan {
    const val dialogue = -16.0
    const val musicUnder = -20.0
    const val musicAlone = -16.0
    const val effects = -20.0
    const val ambience = -26.0
    const val dialoguePeak = dialogue + 6
    const val effectsPeak = dialogue - 2
    const val musicPeakUnder = dialogue - 1
    const val musicPeakAlone = dialogue + 6
    const val ambiencePeak = ambience + 4
    const val effectsMaxBoost = 3.0

    /** Volume per source (0..1): the loudest wish is 100 %, everything else relative to it (iOS volumes). */
    fun volumes(sources: List<AutoMixSource>, s: AutoMixSettings): Map<UUID, Double> {
        val hasDialogue = sources.any { it.category == MixCategory.dialogue && it.lufs != null }
        val gain = LinkedHashMap<UUID, Double>()
        for (src in sources) {
            val measured = (if (src.category == MixCategory.dialogue) (src.speechLUFS ?: src.lufs) else src.lufs) ?: continue
            var g: Double
            var cap: Double? = null
            when (src.category) {
                MixCategory.dialogue -> {
                    g = if (s.levelDialogue) dialogue - measured else 20 * log10(maxOf(src.before, 0.001))
                    cap = if (s.levelDialogue) dialoguePeak else null
                }
                MixCategory.music -> {
                    g = (if (hasDialogue) musicUnder else musicAlone) - measured
                    cap = if (hasDialogue) musicPeakUnder else musicPeakAlone
                }
                MixCategory.effects -> {
                    if (s.balanceEffects) {
                        g = minOf(src.peakLUFS?.let { effectsPeak - it } ?: (effects - measured), effectsMaxBoost)
                        cap = effectsPeak
                    } else g = 20 * log10(maxOf(src.before, 0.001))
                }
                MixCategory.ambience -> { g = ambience - measured; cap = ambiencePeak }
            }
            if (cap != null && src.peakLUFS != null) g = minOf(g, cap - src.peakLUFS)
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

    fun merge(spans: List<TimeSpan>, gap: Double): List<TimeSpan> {
        val out = mutableListOf<TimeSpan>()
        for (sp in spans.sortedBy { it.start }) {
            val last = out.lastOrNull()
            if (last != null && sp.start - last.end < gap) out[out.size - 1] = last.copy(end = maxOf(last.end, sp.end)) else out.add(sp)
        }
        return out
    }
}

/** How much a sound item is turned down at a moment by its ducks (iOS VolumeEnvelope.duck): 1 = not at all. */
object VolumeEnvelope {
    const val attack = 0.25
    const val release = 0.6

    fun duck(t: Double, ducks: List<TimeSpan>, depthDB: Double): Double {
        if (ducks.isEmpty()) return 1.0
        val low = 10.0.pow(-abs(depthDB) / 20)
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
}

/** Integrated loudness with the K-weighting filter and the -70 LUFS / -10 LU gates (ITU-R BS.1770-4), at any sample
 *  rate (the filter is designed for it; iOS resamples to 48 kHz and uses the 48 kHz numbers). */
class LoudnessMeter(channels: Int, val sampleRate: Int) {
    private class Biquad(val b0: Double, val b1: Double, val b2: Double, val a1: Double, val a2: Double) {
        var z1 = 0.0; var z2 = 0.0
        fun run(x: Double): Double { val y = b0 * x + z1; z1 = b1 * x - a1 * y + z2; z2 = b2 * x - a2 * y; return y }
    }
    val channels = maxOf(1, channels)
    private val shelf: List<Biquad>
    private val high: List<Biquad>
    private var sum = 0.0
    private var count = 0
    private val step = maxOf(1, sampleRate / 10)
    /** Mean square of each 100 ms step (channels summed). */
    val steps = ArrayList<Double>()

    init {
        val fs = sampleRate.toDouble()
        // high shelf (the head), libebur128's design
        val f0 = 1681.974450955533; val g = 3.999843853973347; val q = 0.7071752369554196
        val k = tan(PI * f0 / fs); val vh = 10.0.pow(g / 20); val vb = vh.pow(0.4996667741545416)
        val a0 = 1 + k / q + k * k
        shelf = List(this.channels) { Biquad((vh + vb * k / q + k * k) / a0, 2 * (k * k - vh) / a0, (vh - vb * k / q + k * k) / a0,
                                             2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0) }
        // the RLB high-pass
        val f1 = 38.13547087602444; val q1 = 0.5003270373238773
        val k1 = tan(PI * f1 / fs); val b0 = 1 + k1 / q1 + k1 * k1
        high = List(this.channels) { Biquad(1.0, -2.0, 1.0, 2 * (k1 * k1 - 1) / b0, (1 - k1 / q1 + k1 * k1) / b0) }
    }

    /** Interleaved samples (-1..1). */
    fun add(samples: FloatArray, n: Int = samples.size) {
        val frames = n / channels
        for (f in 0 until frames) {
            var e = 0.0
            for (c in 0 until channels) { val y = high[c].run(shelf[c].run(samples[f * channels + c].toDouble())); e += y * y }
            sum += e; count++
            if (count == step) { steps.add(sum / step); sum = 0.0; count = 0 }
        }
    }

    private fun lufs(ms: Double) = -0.691 + 10 * log10(maxOf(ms, 1e-12))

    /** The loudest 400 ms (momentary loudness, LUFS). null when silent. */
    fun momentaryMax(): Double? {
        if (steps.isEmpty()) return null
        val w = minOf(4, steps.size)
        var top = 0.0
        for (i in 0..(steps.size - w)) top = maxOf(top, (i until i + w).sumOf { steps[it] } / w)
        return lufs(top).takeIf { it > -70 }
    }

    /** LUFS of the 400 ms blocks whose middle passes `include` (seconds from the first sample). null under -70. */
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

    /** Where it talks (seconds from the first sample): 400 ms blocks within 15 LU of its own loudness and over
     *  -50 LUFS, joined. Android's stand-in for Apple's speech classifier on a dialogue sound. */
    fun active(): List<TimeSpan> {
        val whole = integrated() ?: return emptyList()
        val spans = ArrayList<TimeSpan>()
        for (i in 0..(steps.size - 4)) {
            val l = lufs((steps[i] + steps[i + 1] + steps[i + 2] + steps[i + 3]) / 4)
            if (l > maxOf(-50.0, whole - 15)) spans.add(TimeSpan(i * 0.1, i * 0.1 + 0.4))
        }
        return AutoMixPlan.merge(spans, 0.3)
    }
}

/** Gain to the platform's loudness plus a look-ahead peak limiter (iOS MasterLimiter), interleaved float. */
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
    fun process(x: FloatArray, n: Int = x.size) {
        val frames = n / channels
        for (f in 0 until frames) {
            var peak = 0f
            for (c in 0 until channels) { val v = x[f * channels + c] * gain; x[f * channels + c] = v; peak = maxOf(peak, abs(v)) }
            val fresh = if (peak > ceiling) ceiling / peak else 1f
            var target = fresh
            for (v in need) if (v < target) target = v
            env += if (target < env) (target - env) * attackCoef else (target - env) * releaseCoef
            for (c in 0 until channels) {
                val i = pos * channels + c
                val old = ring[i]
                ring[i] = x[f * channels + c]
                x[f * channels + c] = (old * env).coerceIn(-ceiling, ceiling)
            }
            need[pos] = fresh
            pos = (pos + 1) % lookahead
        }
    }
}
