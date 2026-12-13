// Ported from Bombocut/Engine/Autotune.swift and AutotuneLayers.swift (iOS 29 to 29c): the voice's pitch (YIN),
// snapped to the notes of the key at once (0 ms), shifted by TD-PSOLA, then Vocoder and Robo on top. The key comes
// from the project's music (chroma) or from the voice, matched against the Krumhansl-Kessler profiles. Same math as
// iOS; vDSP is plain Kotlin loops here and a small radix-2 FFT (Fft below).
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.AutotuneFX
import cz.krechler.bombocut.model.MusicKey
import java.io.File
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.ln
import kotlin.math.log2
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.math.tanh

object Autotune {
    /** Goes into the cleaned sound's cache key: change it when the sound it makes changes (iOS 3). */
    const val version = "3"
    const val slowestRetuneMs = 400.0

    /** The pitch of a voice: one value every `hop` samples, 0 where there is no clear pitch. */
    class PitchTrack(val hop: Int, val f0: DoubleArray)

    // MARK: Whole sound

    /** Tunes a stereo sound (both sides follow the pitch of their mix), then adds Vocoder and Robo. Same length out. */
    fun process(l: FloatArray, r: FloatArray, rate: Double, fx: AutotuneFX): Pair<FloatArray, FloatArray> {
        val n = min(l.size, r.size)
        if (n <= (rate * 0.05).toInt()) return l to r
        val same = l === r || l.contentEquals(r)
        val mono = FloatArray(n) { (l[it] + r[it]) * 0.5f }
        val track = pitch(mono, rate)
        val key = fx.used ?: KeyDetect.key(fromPitch = track) ?: MusicKey(0, false)
        val ratios = corrections(track, key, 1.0, 1.0)
        val notes = PitchTrack(track.hop, DoubleArray(track.f0.size) { track.f0[it] * ratios[it] })
        val plan = synthesisPlan(mono, rate, track, ratios)
        var outL = render(l, plan)
        var outR = if (same) outL else render(r, plan)
        val voc = fx.vocoder.coerceIn(0.0, 1.0); val robo = fx.robo.coerceIn(0.0, 1.0)
        if (voc > 0.001) {
            val m = FloatArray(n) { (outL[it] + outR[it]) * 0.5f }
            val layer = Vocoder.layer(m, rate, notes)
            // the voice steps back as the synth comes in, so 100 % is mostly synth with the words still clear
            val dry = (1 - 0.75 * voc).toFloat(); val wet = voc.toFloat()
            val nl = FloatArray(outL.size) { if (it < n) outL[it] * dry + layer[it] * wet else outL[it] }
            outR = if (outR === outL) nl else FloatArray(outR.size) { if (it < n) outR[it] * dry + layer[it] * wet else outR[it] }
            outL = nl
        }
        if (robo > 0.001) {
            val s = outL === outR
            outL = Robo.apply(outL, rate, robo)
            outR = if (s) outL else Robo.apply(outR, rate, robo)
        }
        if (voc > 0.001 || robo > 0.001) {
            limit(outL); if (outR !== outL) limit(outR)
        }
        return outL to outR
    }

    /** Tunes a mono sound. Same length out. */
    fun process(x: FloatArray, rate: Double, fx: AutotuneFX): FloatArray = process(x, x, rate, fx).first

    /** Soft limit at the top so the extra layers can never clip. */
    fun limit(x: FloatArray) {
        for (i in x.indices) {
            val v = x[i]
            if (abs(v) > 0.8f) x[i] = (if (v > 0) 1f else -1f) * (0.8f + 0.2f * tanh((abs(v) - 0.8f) / 0.2f))
        }
    }

    // MARK: Pitch (YIN)

    /** The pitch track of a mono sound (YIN on a 16 kHz copy, every 5 ms, 65 to 1100 Hz). */
    fun pitch(x: FloatArray, rate: Double): PitchTrack {
        val factor = max(1, (rate / 16_000).roundToInt())
        val low = downsample(x, factor)
        val r = rate / factor
        val hop = max(1, (r * 0.005).toInt())
        val w = (r * 0.032).toInt()
        val tauMin = max(2, (r / 1100).toInt())
        val tauMax = (r / 65).toInt()
        val span = w + tauMax + 1
        val frames = low.size / hop + 1
        if (low.size <= span) return PitchTrack(hop * factor, DoubleArray(frames))

        // zero padding so every frame (centered on its time) has its whole span
        val pad = w / 2
        val buf = FloatArray(pad + low.size + span)
        low.copyInto(buf, pad)
        val sq = DoubleArray(buf.size + 1)
        for (i in buf.indices) sq[i + 1] = sq[i] + buf[i].toDouble() * buf[i]
        var peakRMS = 0.0
        for (f in 0 until frames) { val s = f * hop; peakRMS = max(peakRMS, sqrt((sq[s + w] - sq[s]) / w)) }
        val floorRMS = max(peakRMS * 0.03, 1e-4)

        val f0 = DoubleArray(frames)
        val d = DoubleArray(tauMax + 2)
        for (f in 0 until frames) {
            val s = f * hop
            val e0 = sq[s + w] - sq[s]
            if (sqrt(e0 / w) <= floorRMS) continue
            for (tau in 1..tauMax) {
                var dot = 0f
                var a = s; var b = s + tau; val end = s + w
                while (a < end) { dot += buf[a] * buf[b]; a++; b++ }
                val et = sq[s + tau + w] - sq[s + tau]
                d[tau] = max(0.0, e0 + et - 2 * dot.toDouble())
            }
            var run = 0.0
            d[0] = 1.0
            for (tau in 1..tauMax) {
                run += d[tau]
                d[tau] = if (run > 0) d[tau] * tau / run else 1.0
            }
            var best = -1
            var tau = tauMin
            while (tau <= tauMax) {
                if (d[tau] < 0.15) {
                    while (tau + 1 <= tauMax && d[tau + 1] < d[tau]) tau++
                    best = tau
                    break
                }
                tau++
            }
            if (best < 0) {
                var m = tauMin
                for (t in tauMin..tauMax) if (d[t] < d[m]) m = t
                if (d[m] >= 0.3) continue
                best = m
            }
            var t = best.toDouble()
            if (best > 1 && best < tauMax) {
                val a = d[best - 1]; val b0 = d[best]; val c = d[best + 1]
                val den = a - 2 * b0 + c
                if (abs(den) > 1e-12) t += max(-0.5, min(0.5, 0.5 * (a - c) / den))
            }
            f0[f] = r / t
        }
        return PitchTrack(hop * factor, clean(f0))
    }

    /** Median over neighbors (octave slips and one-frame blips out), short pitched bits (under 25 ms) dropped. */
    fun clean(f0: DoubleArray): DoubleArray {
        val out = f0.copyOf()
        val n = f0.size
        val near = DoubleArray(7)
        for (i in 0 until n) {
            if (f0[i] <= 0) continue
            var k = 0
            for (j in max(0, i - 3)..min(n - 1, i + 3)) if (f0[j] > 0) near[k++] = f0[j]
            near.sort(0, k)
            val med = near[k / 2]
            val ratio = f0[i] / med
            if (ratio > 1.8 && ratio < 2.2) out[i] = f0[i] / 2
            else if (ratio > 0.45 && ratio < 0.55) out[i] = f0[i] * 2
        }
        var i = 0
        while (i < n) {
            if (out[i] <= 0) { i++; continue }
            var j = i
            while (j < n && out[j] > 0) j++
            if (j - i < 5) for (k in i until j) out[k] = 0.0
            i = j
        }
        return out
    }

    /** Lowpass and keep every `factor`-th sample (iOS vDSP_desamp with a Hamming windowed sinc). */
    fun downsample(x: FloatArray, factor: Int): FloatArray {
        if (factor <= 1 || x.size <= 64) return x
        val taps = 8 * factor + 1
        val fc = 0.45 / factor
        val h = FloatArray(taps)
        val mid = (taps - 1) / 2.0
        var sum = 0f
        for (i in 0 until taps) {
            val t = i - mid
            val sinc = if (t == 0.0) 2 * fc else sin(2 * PI * fc * t) / (PI * t)
            val win = 0.54 - 0.46 * cos(2 * PI * i / (taps - 1))
            h[i] = (sinc * win).toFloat()
            sum += h[i]
        }
        for (i in 0 until taps) h[i] /= sum
        val count = x.size / factor
        val out = FloatArray(count)
        for (k in 0 until count) {
            val s = k * factor
            var acc = 0f
            val lim = min(taps, x.size - s)
            for (p in 0 until lim) acc += x[s + p] * h[p]
            out[k] = acc
        }
        return out
    }

    // MARK: Correction

    /** The note a pitch snaps to (MIDI number), switching about halfway between notes, a little sticky. */
    fun snap(midi: Double, notes: List<Int>, last: Double?): Double {
        if (last != null && abs(midi - last) < 0.55 && notes.contains(((last.toInt() % 12) + 12) % 12)) return last
        val base = floor(midi)
        var best = base; var dist = Double.POSITIVE_INFINITY
        for (k in -2..3) {
            val c = base + k
            val pc = ((c.toInt() % 12) + 12) % 12
            if (pc !in notes) continue
            if (abs(c - midi) < dist) { dist = abs(c - midi); best = c }
        }
        return best
    }

    /** The pitch ratio for each frame of the track (1 where there is no pitch). */
    fun corrections(track: PitchTrack, key: MusicKey, strength: Double, speed: Double): DoubleArray {
        val notes = key.notes
        val s = strength.coerceIn(0.0, 1.0)
        val tauMs = (1 - speed.coerceIn(0.0, 1.0)) * slowestRetuneMs
        val alpha = if (tauMs < 0.5) 1.0 else 1 - exp(-5.0 / tauMs)
        val out = DoubleArray(track.f0.size) { 1.0 }
        var corr = 0.0
        var last: Double? = null
        for (i in track.f0.indices) {
            val f = track.f0[i]
            if (f <= 0) { last = null; corr = 0.0; continue }
            val m = 69 + 12 * log2(f / 440)
            val target = snap(m, notes, last)
            last = target
            val want = (target - m) * s
            corr += alpha * (want - corr)
            out[i] = 2.0.pow(max(-2.0, min(2.0, corr)) / 12)
        }
        return out
    }

    // MARK: Pitch shifting (TD-PSOLA)

    /** One grain: taken around `from` in the source, laid down around `at`, `half` samples each side. */
    class Grain(val from: Int, val at: Int, val half: Int)

    fun synthesisPlan(x: FloatArray, rate: Double, track: PitchTrack, ratios: DoubleArray): List<Grain> {
        val n = x.size
        if (n == 0 || track.f0.isEmpty()) return emptyList()
        val unpitched = max(16, (rate * 0.005).toInt())
        fun frame(i: Int) = min(track.f0.size - 1, max(0, (i.toDouble() / track.hop).roundToInt()))
        fun period(i: Int): Int? { val f = track.f0[frame(i)]; return if (f > 0) max(16, (rate / f).roundToInt()) else null }
        val smoothHalf = max(1, (rate / 3000).toInt())
        fun peak(a: Int, b: Int): Int {
            val from = max(0, a); val to = min(n, b)
            if (from >= to) return from
            var sum = 0f
            for (k in max(0, from - smoothHalf) until min(n, from + smoothHalf + 1)) sum += x[k]
            var best = from; var v = sum
            var i = from + 1
            while (i < to) {
                if (i + smoothHalf < n) sum += x[i + smoothHalf]
                if (i - smoothHalf - 1 >= 0) sum -= x[i - smoothHalf - 1]
                if (sum > v) { v = sum; best = i }
                i++
            }
            return best
        }

        val markPos = ArrayList<Int>(); val markHalf = ArrayList<Int>()
        var pos = 0
        var lastPitched = false
        while (pos < n) {
            val t = period(pos)
            if (t == null) { lastPitched = false; pos += unpitched; continue }
            val m = if (lastPitched && markPos.isNotEmpty()) {
                val prev = markPos.last()
                val guess = prev + t
                max(prev + t / 2, peak(guess - t / 4, guess + t / 4 + 1))
            } else peak(pos, pos + t)
            if (m >= n) break
            markPos.add(m); markHalf.add(t)
            lastPitched = true
            pos = max(m + 1, m + t / 2)
        }

        val plan = ArrayList<Grain>(n / 200 + 1)
        var ts = 0.0
        var k = 0
        while (ts.toInt() < n) {
            val t = ts.toInt()
            while (k + 1 < markPos.size && abs(markPos[k + 1] - t) <= abs(markPos[k] - t)) k++
            if (period(t) != null && k < markPos.size && abs(markPos[k] - t) <= markHalf[k]) {
                val half = markHalf[k]
                val ratio = ratios[frame(t)]
                plan.add(Grain(markPos[k], t, half))
                ts += half / max(0.5, min(2.0, ratio))
            } else {
                plan.add(Grain(t, t, unpitched))
                ts += unpitched
            }
        }
        return plan
    }

    /** Lays the grains down (Hann windows), divided by how much window landed on each sample, so the level stays. */
    fun render(x: FloatArray, plan: List<Grain>): FloatArray {
        val n = x.size
        if (plan.isEmpty()) return x
        val out = FloatArray(n)
        val wsum = FloatArray(n)
        val windows = HashMap<Int, FloatArray>()
        for (g in plan) {
            val len = 2 * g.half
            val w = windows.getOrPut(g.half) { FloatArray(len) { (0.5 - 0.5 * cos(2 * PI * it / len)).toFloat() } }
            // only the part of the grain inside both the source and the output
            val j0 = max(0, max(g.half - g.at, g.half - g.from))
            val j1 = min(len, min(n - g.at + g.half, n - g.from + g.half))
            var j = j0
            while (j < j1) {
                val s = g.at - g.half + j
                out[s] += w[j] * x[g.from - g.half + j]
                wsum[s] += w[j]
                j++
            }
        }
        for (i in 0 until n) out[i] = if (wsum[i] > 1e-4f) out[i] / wsum[i] else x[i]
        return out
    }
}

/** Radix-2 FFT in place (complex), sizes a power of two. */
internal object Fft {
    private val twiddles = HashMap<Int, Pair<DoubleArray, DoubleArray>>()

    private fun tw(n: Int) = synchronized(twiddles) {
        twiddles.getOrPut(n) { DoubleArray(n / 2) { cos(-2 * PI * it / n) } to DoubleArray(n / 2) { sin(-2 * PI * it / n) } }
    }

    /** Forward (inverse = false) or unscaled inverse. */
    fun run(re: DoubleArray, im: DoubleArray, inverse: Boolean = false) {
        val n = re.size
        var j = 0
        for (i in 1 until n) {
            var bit = n shr 1
            while (j and bit != 0) { j = j xor bit; bit = bit shr 1 }
            j = j xor bit
            if (i < j) { var t = re[i]; re[i] = re[j]; re[j] = t; t = im[i]; im[i] = im[j]; im[j] = t }
        }
        val (cw, sw) = tw(n)
        val sign = if (inverse) -1.0 else 1.0
        var len = 2
        while (len <= n) {
            val step = n / len
            val h = len / 2
            var i = 0
            while (i < n) {
                for (k in 0 until h) {
                    val cr = cw[k * step]; val ci = sign * sw[k * step]
                    val a = i + k; val b = a + h
                    val vr = re[b] * cr - im[b] * ci
                    val vi = re[b] * ci + im[b] * cr
                    re[b] = re[a] - vr; im[b] = im[a] - vi
                    re[a] += vr; im[a] += vi
                }
                i += len
            }
            len = len shl 1
        }
    }
}

/**
 * Vocoder layer (iOS AutotuneLayers.swift): a synth plays the notes the tuned voice sings and the voice shapes it, band
 * by band. Where the voice has no pitch the synth is noise, so the words stay clear.
 */
object Vocoder {
    const val bands = 28

    fun layer(voice: FloatArray, rate: Double, notes: Autotune.PitchTrack): FloatArray {
        val n = voice.size
        if (n == 0 || notes.f0.isEmpty() || notes.hop <= 0) return FloatArray(n)
        return shape(carrier(n, rate, notes), voice, rate)
    }

    /** Two slightly detuned saws on the notes (PolyBLEP), noise where there is no pitch, a short crossfade between. */
    fun carrier(n: Int, rate: Double, notes: Autotune.PitchTrack): FloatArray {
        val out = FloatArray(n)
        var ph1 = 0.0; var ph2 = 0.37
        var freq = 0.0
        var tone = 0.0
        var seed = 0x2545F491
        val fade = 1 - exp(-1 / (rate * 0.008))
        val last = notes.f0.size - 1
        fun blep(t: Double, dt: Double): Double = when {
            t < dt -> { val x = t / dt; x + x - x * x - 1 }
            t > 1 - dt -> { val x = (t - 1) / dt; x * x + x + x + 1 }
            else -> 0.0
        }
        for (i in 0 until n) {
            val f = notes.f0[min(last, i / notes.hop)]
            val voiced = f > 0
            if (voiced) freq = f
            tone += ((if (voiced) 1.0 else 0.0) - tone) * fade
            val fr = if (freq > 0) freq else 110.0
            val dt1 = min(0.45, fr / rate); val dt2 = min(0.45, fr * 1.0041 / rate)
            val saw = 0.5 * ((2 * ph1 - 1 - blep(ph1, dt1)) + (2 * ph2 - 1 - blep(ph2, dt2)))
            ph1 += dt1; if (ph1 >= 1) ph1 -= 1
            ph2 += dt2; if (ph2 >= 1) ph2 -= 1
            seed = seed * 1_664_525 + 1_013_904_223
            val noise = seed.toDouble() / Int.MAX_VALUE
            out[i] = (tone * saw + (1 - tone) * noise * 0.5).toFloat()
        }
        return out
    }

    /** Gives `carrier` the spectral shape of `voice` (STFT, Hann windows, 75 % overlap). */
    fun shape(carrier: FloatArray, voice: FloatArray, rate: Double): FloatArray {
        val n = min(carrier.size, voice.size)
        if (n <= 0) return FloatArray(0)
        val size = if (rate > 30_000) 1024 else 512
        val hop = size / 4
        val half = size / 2
        val win = DoubleArray(size) { 0.5 - 0.5 * cos(2 * PI * it / size) }
        val lo = 100.0; val hi = min(rate / 2 * 0.95, 10_000.0)
        val bandOf = IntArray(half) { k ->
            val f = k * rate / size
            if (f <= lo) 0 else min(bands - 1, (bands * ln(f / lo) / ln(hi / lo)).toInt())
        }
        val out = FloatArray(n + 2 * size)
        val vr = DoubleArray(size); val vi = DoubleArray(size); val cr = DoubleArray(size); val ci = DoubleArray(size)
        val env = DoubleArray(bands); val ev = DoubleArray(bands); val ec = DoubleArray(bands); val gain = DoubleArray(bands)

        fun forward(src: FloatArray, s: Int, re: DoubleArray, im: DoubleArray) {
            val a = s - size
            for (j in 0 until size) {
                val p = a + j
                re[j] = if (p in 0 until n) src[p] * win[j] else 0.0
                im[j] = 0.0
            }
            Fft.run(re, im)
        }

        var s = 0
        while (s + size <= n + 2 * size) {
            forward(voice, s, vr, vi)
            forward(carrier, s, cr, ci)
            for (b in 0 until bands) { ev[b] = 0.0; ec[b] = 0.0 }
            var total = 0.0
            for (k in 1 until half) {
                val b = bandOf[k]
                ev[b] += vr[k] * vr[k] + vi[k] * vi[k]
                val c = cr[k] * cr[k] + ci[k] * ci[k]
                ec[b] += c
                total += c
            }
            val floor = max(1e-12, total * 1e-4 / bands)
            for (b in 0 until bands) {
                // quick to rise, about 10 ms to fall
                env[b] = max(ev[b], env[b] * 0.6)
                gain[b] = sqrt(env[b] / (ec[b] + floor))
            }
            // DC and Nyquist out, the rest scaled on both mirrored halves
            cr[0] = 0.0; ci[0] = 0.0; cr[half] = 0.0; ci[half] = 0.0
            for (k in 1 until half) {
                val g = gain[bandOf[k]] / size
                cr[k] *= g; ci[k] *= g
                cr[size - k] *= g; ci[size - k] *= g
            }
            Fft.run(cr, ci, inverse = true)
            for (j in 0 until size) out[s + j] += (cr[j] * win[j]).toFloat()
            s += hop
        }
        return FloatArray(n) { out[it + size] / 1.5f }
    }
}

/** Robo (iOS AutotuneLayers.swift): ring modulator 50 Hz, a tin can comb (3.5 ms), digital grit (11 kHz). Same level. */
object Robo {
    const val ringHz = 50.0
    const val canMs = 3.5

    fun apply(x: FloatArray, rate: Double, amount: Double): FloatArray {
        val n = x.size
        val a = amount.coerceIn(0.0, 1.0)
        if (n == 0 || a <= 0.001) return x
        val y = FloatArray(n)
        val depth = 0.85 * a
        val w = 2 * PI * ringHz / rate
        val d = max(1, (rate * canMs / 1000).toInt())
        val g = (0.65 * a).toFloat(); val wet = (0.6 * a).toFloat(); val combNorm = 1 - g
        val can = FloatArray(d)
        val hold = max(1, (rate / 11_025).roundToInt())
        val grit = if (hold > 1) (0.5 * a).toFloat() else 0f
        var held = 0f
        for (i in 0 until n) {
            val ring = x[i] * (1 - depth + depth * sin(w * i)).toFloat()
            val z = ring + g * can[i % d]
            can[i % d] = z
            val v = (1 - wet) * ring + wet * z * combNorm
            if (i % hold == 0) held = v
            y[i] = (1 - grit) * v + grit * held
        }
        var ex = 0.0; var ey = 0.0
        for (i in 0 until n) { ex += x[i].toDouble() * x[i]; ey += y[i].toDouble() * y[i] }
        if (ey > 1e-12) { val k = sqrt(ex / ey).toFloat(); for (i in 0 until n) y[i] *= k }
        return y
    }
}

/** Finds the key: of a voice from its pitch, of music from its chroma, against the Krumhansl-Kessler profiles. */
object KeyDetect {
    val majorProfile = doubleArrayOf(6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88)
    val minorProfile = doubleArrayOf(6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17)

    fun key(fromChroma: DoubleArray): MusicKey? {
        val c = fromChroma
        if (c.size != 12 || c.sum() <= 1e-9) return null
        fun corr(a: DoubleArray, b: DoubleArray): Double {
            val ma = a.sum() / 12; val mb = b.sum() / 12
            var s = 0.0; var na = 0.0; var nb = 0.0
            for (i in 0 until 12) { s += (a[i] - ma) * (b[i] - mb); na += (a[i] - ma) * (a[i] - ma); nb += (b[i] - mb) * (b[i] - mb) }
            return if (na > 0 && nb > 0) s / sqrt(na * nb) else -1.0
        }
        var best: MusicKey? = null; var bv = Double.NEGATIVE_INFINITY
        for (minor in listOf(false, true)) {
            val prof = if (minor) minorProfile else majorProfile
            for (t in 0 until 12) {
                val p = DoubleArray(12) { prof[((it - t) % 12 + 12) % 12] }
                val v = corr(c, p)
                if (best == null || v > bv) { best = MusicKey(t, minor); bv = v }
            }
        }
        return best
    }

    fun chroma(fromPitch: Autotune.PitchTrack): DoubleArray {
        val c = DoubleArray(12)
        for (f in fromPitch.f0) if (f > 0) {
            val m = 69 + 12 * log2(f / 440)
            c[((m.roundToInt() % 12) + 12) % 12] += 1.0
        }
        return c
    }

    /** Under half a second of pitched voice: not enough to tell. */
    fun key(fromPitch: Autotune.PitchTrack): MusicKey? {
        val c = chroma(fromPitch)
        return if (c.sum() >= 100) key(fromChroma = c) else null
    }

    /** Note weights of music (mono): spectrum frames folded onto the 12 notes, 80 Hz to 4 kHz, each frame counts the same. */
    fun chroma(ofMusic: FloatArray, rate: Double): DoubleArray {
        val x = ofMusic
        val size = 4096
        val c = DoubleArray(12)
        if (x.size < size) return c
        val window = DoubleArray(size) { 0.5 - 0.5 * cos(2 * PI * it / size) }
        val binNote = IntArray(size / 2) { b ->
            val f = b * rate / size
            if (b == 0 || f < 80 || f > 4000) -1 else (((69 + 12 * log2(f / 440)).roundToInt() % 12) + 12) % 12
        }
        val re = DoubleArray(size); val im = DoubleArray(size)
        var start = 0
        while (start + size <= x.size) {
            for (j in 0 until size) { re[j] = x[start + j] * window[j]; im[j] = 0.0 }
            Fft.run(re, im)
            val fc = DoubleArray(12)
            for (b in 1 until size / 2) if (binNote[b] >= 0) fc[binNote[b]] += sqrt(re[b] * re[b] + im[b] * im[b])
            val total = fc.sum()
            if (total > 1e-6) for (i in 0 until 12) c[i] += fc[i] / total
            start += size / 2
        }
        return c
    }

    fun key(ofMusic: FloatArray, rate: Double): MusicKey? = key(fromChroma = chroma(ofMusic, rate))

    /** A stretch of a file's sound as mono near 16 kHz (at most `maxSeconds`): the samples and their rate. */
    suspend fun read(file: File, from: Double, seconds: Double, maxSeconds: Double = 150.0): Pair<FloatArray, Double> {
        val want = max(0.1, min(seconds, maxSeconds))
        var buf = FloatArray(0); var n = 0
        var rate = 0
        try {
            SpeechCleanup.decode(file) { frames, channels, sampleRate, at, _ ->
                if (rate == 0) { rate = sampleRate; buf = FloatArray((want * sampleRate).toInt() + 1) }
                val count = frames.size / channels
                for (i in 0 until count) {
                    val t = at + i.toDouble() / sampleRate
                    if (t < from) continue
                    if (n >= buf.size) throw Done
                    var s = 0f
                    for (ch in 0 until channels) s += frames[i * channels + ch]
                    buf[n++] = s / channels
                }
            }
        } catch (_: DoneSignal) {
        } catch (e: kotlinx.coroutines.CancellationException) { throw e
        } catch (_: Throwable) { }
        if (rate == 0) return FloatArray(0) to 16_000.0
        val factor = max(1, (rate / 16_000.0).roundToInt())
        return Autotune.downsample(buf.copyOf(n), factor) to rate.toDouble() / factor
    }

    private class DoneSignal : RuntimeException() { override fun fillInStackTrace(): Throwable = this }
    private val Done = DoneSignal()

    suspend fun keyOfMusicFile(file: File, from: Double, seconds: Double): MusicKey? =
        read(file, from, seconds).let { (x, r) -> key(ofMusic = x, rate = r) }

    suspend fun keyOfVoiceFile(file: File, from: Double, seconds: Double): MusicKey? =
        read(file, from, seconds).let { (x, r) -> key(fromPitch = Autotune.pitch(x, r)) }
}
