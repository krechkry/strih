// Ported from Bombocut/Engine/SpeechCleanup.swift (iOS 1.3.2): the plain math of the cleaned sound, kept apart from
// the decoders so it can be tested. mixIn, softEnds, the WAV file (48 kHz stereo 16 bit), the cache key text, and
// AudioItem.speechSource; resample is Android's own (iOS lets AVAssetReader convert to 48 kHz).
package cz.krechler.bombocut.model

import cz.krechler.bombocut.app.fmt
import java.io.File
import java.io.OutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin

/** One sound to clean: a media file and the settings for it (a clip's video, or a sound item's file). */
data class SpeechSource(val file: String, val fx: SpeechFX, val reversed: Boolean = false)

/**
 * What Android renders of the speech settings: only Remove noise. Enhance voice (Sidon, a 585 MB Core ML model)
 * and Apple's Audio Mix are iPhone-only: kept in the project, so the iPhone still plays them, but silent here.
 */
val SpeechFX.renders: Boolean get() = denoise > 0.001

val Clip.speechSource: SpeechSource? get() = speech?.takeIf { it.renders }?.let { SpeechSource(mediaFile, it) }

/** The sound as the speech tools see it: always the forward file (the result is turned round for a reversed one). */
val AudioItem.speechSource: SpeechSource? get() =
    speech?.takeIf { it.renders }?.let { SpeechSource(reverse?.file ?: file, it, reversed = reverse != null) }

object SpeechMath {
    const val sampleRate = 48_000

    /**
     * The text the cache key is made of (iOS SpeechCleanup.key, with Restore voice always 0 here). "a1" instead of
     * iOS's "v4": the Android noise remover is another model, so its files never pass for the iPhone's.
     */
    fun keyText(src: SpeechSource): String {
        val fx = src.fx
        var s = "${src.file}|${fmt("%.2f", fx.denoise)}|-|${fmt("%.2f", fx.mixIntensity)}|0.00|-|a1"
        if (src.reversed) s += "|rev"
        return s
    }

    fun key(src: SpeechSource?): String? {
        src ?: return null
        val h = java.security.MessageDigest.getInstance("SHA-256").digest(keyText(src).toByteArray())
        return h.joinToString("") { "%02x".format(it) }.take(24)
    }

    /** `s` of `voice` and `1 - s` of what is there, on both sides. */
    fun mixIn(voice: FloatArray, strength: Double, l: FloatArray, r: FloatArray) {
        val s = strength.coerceIn(0.0, 1.0).toFloat()
        val n = minOf(voice.size, l.size)
        for (i in 0 until n) {
            l[i] = s * voice[i] + (1 - s) * l[i]
            r[i] = s * voice[i] + (1 - s) * r[i]
        }
    }

    fun mean(a: FloatArray, b: FloatArray): FloatArray = FloatArray(a.size) { (a[it] + (if (it < b.size) b[it] else 0f)) * 0.5f }

    /**
     * Soft ends: 5 ms in at the start, and 25 ms out where the sound really ends (the cleaned sound can come out
     * shorter than the source and is padded with silence: without this it dropped to nothing in one sample, a pop).
     */
    fun softEnds(x: FloatArray, rate: Int = sampleRate) {
        if (x.isEmpty()) return
        val fadeIn = minOf(x.size, (rate * 0.005).toInt())
        val fadeOut = (rate * 0.025).toInt()
        for (i in 0 until fadeIn) x[i] *= i.toFloat() / maxOf(fadeIn, 1)
        var end = x.size
        while (end > 0 && abs(x[end - 1]) < 1e-5f) end--
        if (end == 0) return
        val from = maxOf(0, end - fadeOut)
        val n = end - from
        for (i in from until end) x[i] *= (end - i).toFloat() / maxOf(n, 1)
    }

    /** A 44-byte RIFF header for 16-bit PCM. */
    fun wavHeader(frames: Int, channels: Int = 2, rate: Int = sampleRate): ByteArray {
        val data = frames * channels * 2
        return ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
            put("RIFF".toByteArray()); putInt(36 + data); put("WAVE".toByteArray())
            put("fmt ".toByteArray()); putInt(16); putShort(1); putShort(channels.toShort())
            putInt(rate); putInt(rate * channels * 2); putShort((channels * 2).toShort()); putShort(16)
            put("data".toByteArray()); putInt(data)
        }.array()
    }

    /** Writes 48 kHz stereo 16-bit WAV (with the soft ends), through a temporary file so a half file never shows up. */
    fun writeWav(l0: FloatArray, r0: FloatArray, out: File) {
        val l = l0.copyOf(); val r = r0.copyOf()
        softEnds(l); softEnds(r)
        val tmp = File(out.parentFile, java.util.UUID.randomUUID().toString() + ".wav")
        tmp.outputStream().buffered(1 shl 16).use { o -> writeWav(l, r, o) }
        out.delete()
        if (!tmp.renameTo(out)) { tmp.copyTo(out, overwrite = true); tmp.delete() }
    }

    fun writeWav(l: FloatArray, r: FloatArray, o: OutputStream) {
        val n = minOf(l.size, r.size)
        o.write(wavHeader(n))
        val buf = ByteBuffer.allocate(4096 * 4).order(ByteOrder.LITTLE_ENDIAN)
        var i = 0
        while (i < n) {
            buf.clear()
            val k = minOf(4096, n - i)
            for (j in 0 until k) { buf.putShort(pcm16(l[i + j])); buf.putShort(pcm16(r[i + j])) }
            o.write(buf.array(), 0, k * 4)
            i += k
        }
    }

    fun pcm16(v: Float): Short = (v.coerceIn(-1f, 1f) * 32767f).let { Math.round(it) }.toShort()

    /**
     * Resamples by a windowed sinc (Hann, 16 zero crossings each side), lowpassed below the lower of the two
     * Nyquists: good enough to be heard as the original. Same rate: the input itself.
     */
    fun resample(x: FloatArray, from: Int, to: Int): FloatArray {
        if (from == to || x.isEmpty()) return x
        val ratio = to.toDouble() / from
        val n = Math.round(x.size * ratio).toInt()
        val cutoff = minOf(1.0, ratio)            // of the input's Nyquist
        val zeros = 16
        val half = zeros / cutoff                  // taps each side, in input samples
        // the kernel once, 256 points per zero crossing (looked up with linear interpolation: no trig per tap)
        val per = 256
        val table = DoubleArray(zeros * per + 2) { j ->
            val u = j.toDouble() / per             // in zero crossings
            if (u >= zeros) 0.0 else {
                val win = 0.5 + 0.5 * cos(PI * u / zeros)
                val arg = PI * u
                win * (if (u < 1e-9) 1.0 else sin(arg) / arg)
            }
        }
        val out = FloatArray(n)
        for (i in 0 until n) {
            val t = i / ratio
            val a = maxOf(0, floor(t - half).toInt() + 1)
            val b = minOf(x.size - 1, floor(t + half).toInt())
            var s = 0.0; var w = 0.0
            for (k in a..b) {
                val p = abs(k - t) * cutoff * per
                val j = p.toInt()
                if (j >= zeros * per) continue
                val c = table[j] + (table[j + 1] - table[j]) * (p - j)
                s += c * x[k]; w += c
            }
            // normalized by the kernel's sum, so a steady level stays exactly the same
            out[i] = if (abs(w) > 1e-9) (s / w).toFloat() else 0f
        }
        return out
    }

    /**
     * The pieces a long sound is cleaned in (start, end in samples): `chunk` long, each starting `overlap` before the
     * last one ends, so every seam can be crossfaded.
     */
    fun chunks(total: Int, chunk: Int, overlap: Int): List<Pair<Int, Int>> {
        if (total <= chunk) return listOf(0 to total)
        val out = mutableListOf<Pair<Int, Int>>()
        var s = 0
        while (true) {
            val e = minOf(total, s + chunk)
            out.add(s to e)
            if (e >= total) break
            s = e - overlap
        }
        return out
    }

    /** Puts `piece` (cleaned samples `from` ...) into `into`, crossfading linearly over the first `overlap` samples. */
    fun blendIn(into: FloatArray, piece: FloatArray, from: Int, overlap: Int) {
        for (j in piece.indices) {
            val i = from + j
            if (i >= into.size) break
            into[i] = if (from > 0 && j < overlap) {
                val u = (j + 0.5f) / overlap
                into[i] * (1 - u) + piece[j] * u
            } else piece[j]
        }
    }

    /** Moves the samples so index 0 is source time 0 (the decoder's first sample came at `ptsSeconds`). */
    fun padStart(ptsSeconds: Double, rate: Int = sampleRate): Int = if (ptsSeconds.isFinite() && ptsSeconds > 0) (ptsSeconds * rate).toInt() else 0
}
