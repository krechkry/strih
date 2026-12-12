// Ported from Bombocut/Engine/SpeechCleanup.swift (iOS 1.4): the cleaned sound of a clip or a sound item, made once
// per (file, settings) and kept in the cache, played by the composition instead of the file's own sound. Same timing
// as the source, from 0. Rework: iOS runs DeepFilterNet3 on the Neural Engine; Android runs GTCRN (a 0.5 MB offline
// noise removal model, bundled in the app) through sherpa-onnx, which the captions already use. Enhance voice (Sidon)
// and Apple's Audio Mix are not on Android.
package cz.krechler.bombocut.engine

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SpeechFX
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.security.MessageDigest
import kotlin.coroutines.coroutineContext

/** One sound to clean: a media file and the settings for it. */
data class SpeechSource(val file: String, val fx: SpeechFX)

/** What Android renders of the settings: Remove noise and Autotune (Enhance voice and Audio Mix are iPhone only). */
val SpeechFX.rendersOnAndroid: Boolean get() = denoise > 0.001 || autotune != null

val Clip.speechSource: SpeechSource?
    get() = speech?.takeIf { it.rendersOnAndroid && !still && reversed == null }?.let { SpeechSource(mediaFile, it) }

val AudioItem.speechSource: SpeechSource?
    get() = speech?.takeIf { it.rendersOnAndroid }?.let { SpeechSource(file, it) }

object SpeechCleanup {
    /** Where the cleaned files live (set by the app on start; tests use a temporary folder). */
    var folder: File? = null
    /** The app's assets (the bundled GTCRN model). */
    private var context: Context? = null

    fun init(c: Context) {
        context = c.applicationContext
        folder = File(c.cacheDir, "speech").also { it.mkdirs() }
    }

    /** Work in progress by key, 0...1 (the Speech panel shows it). */
    val progress = mutableStateMapOf<String, Double>()
    /** Goes up each time a cleaned sound is ready: the preview rebuilds with it. */
    var made by mutableIntStateOf(0)
        private set
    private val failed = mutableSetOf<String>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val lock = Mutex()

    /** Identifies a cleaned sound: the file, the strength (two decimals, like iOS) and Autotune's key, Vocoder and Robo. */
    fun key(src: SpeechSource?): String? {
        src ?: return null
        var s = "${src.file}|${cz.krechler.bombocut.app.fmt("%.2f", src.fx.denoise)}|gtcrn|v1"
        src.fx.autotune?.let { at ->
            // Auto before it found a key: found from the voice while it is made ("v"); always 0 ms and full (iOS 29c)
            val k = at.used?.let { "${it.tonic}${if (it.minor) "m" else "M"}" } ?: "v"
            s += "|at|$k|voc${cz.krechler.bombocut.app.fmt("%.2f", at.vocoder)}|robo${cz.krechler.bombocut.app.fmt("%.2f", at.robo)}|${Autotune.version}"
        }
        val h = MessageDigest.getInstance("SHA-256").digest(s.toByteArray())
        return h.joinToString("") { "%02x".format(it) }.take(24)
    }

    fun file(key: String): File? = folder?.let { File(it, "$key.wav") }

    fun ready(src: SpeechSource?): File? = key(src)?.let { file(it) }?.takeIf { it.exists() && it.length() > 44 }
    fun ready(c: Clip): File? = ready(c.speechSource)
    fun ready(a: AudioItem): File? = ready(a.speechSource)

    fun working(src: SpeechSource?): Double? = key(src)?.let { progress[it] }
    fun failed(src: SpeechSource?): Boolean = key(src)?.let { it in failed } == true

    /** Everything in the project that still has to be made. */
    fun missing(p: Project): List<SpeechSource> =
        (p.clips.flatMap { listOf(it) + (it.stack ?: emptyList()) }.map { it.speechSource } + p.audio.map { it.speechSource })
            .filterNotNull().distinct().filter { ready(it) == null && key(it) !in failed }

    private val jobs = HashMap<String, kotlinx.coroutines.Job>()

    /**
     * Starts making what this project is missing (one at a time, in the background). What it doesn't want any more (Autotune
     * off, a slider moved on) stops and makes room, and a sound wanted again starts again: a stopped one never stays
     * "being made" with nobody making it (iOS 1.4.1). Safe to call every second.
     */
    fun process(p: Project) {
        val want = missing(p)
        val keys = want.mapNotNull { key(it) }.toSet()
        for (k in jobs.keys.filter { it !in keys }) { jobs.remove(k)?.cancel(); progress.remove(k) }
        for (src in want) {
            val k = key(src) ?: continue
            if (jobs[k]?.isActive == true) continue
            progress[k] = 0.0
            lateinit var me: kotlinx.coroutines.Job
            me = scope.launch(start = kotlinx.coroutines.CoroutineStart.LAZY) {
                try {
                    val ok = lock.withLock { ready(src) != null || make(src, k) }
                    if (ok) made++ else failed.add(k)
                } finally {
                    // (a run stopped long ago never takes away the one after it)
                    if (jobs[k] === me) { jobs.remove(k); progress.remove(k) }
                }
            }
            jobs[k] = me
            me.start()
        }
    }

    /** Export: makes everything the project needs and waits for it. */
    suspend fun prepare(p: Project) {
        for (src in missing(p)) {
            val k = key(src) ?: continue
            val ok = lock.withLock { ready(src) != null || make(src, k) }
            progress.remove(k)
            if (ok) made++ else failed.add(k)
        }
    }

    private suspend fun make(src: SpeechSource, k: String): Boolean {
        val out = file(k) ?: return false
        val ctx = context ?: return false
        return try {
            withContext(Dispatchers.Default) {
                val tmp = File(out.path + ".part")
                val report: (Double) -> Unit = { f -> scope.launch { if (progress.containsKey(k)) progress[k] = f } }
                if (src.fx.denoise > 0.001) Denoiser(ctx).use { d ->
                    render(Paths.mediaFile(src.file), src.fx.denoise, tmp, d::run, src.fx.autotune, report)
                } else render(Paths.mediaFile(src.file), 0.0, tmp, null, src.fx.autotune, report)
                tmp.renameTo(out)
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Throwable) {
            android.util.Log.w("Bombocut", "speech cleanup failed", e)
            false
        }
    }

    /** GTCRN through sherpa-onnx: mono samples at any rate in, the cleaned voice (16 kHz) out. */
    private class Denoiser(context: Context) : AutoCloseable {
        private val d = com.k2fsa.sherpa.onnx.OfflineSpeechDenoiser(context.assets,
            com.k2fsa.sherpa.onnx.OfflineSpeechDenoiserConfig(com.k2fsa.sherpa.onnx.OfflineSpeechDenoiserModelConfig().apply {
                gtcrn = com.k2fsa.sherpa.onnx.OfflineSpeechDenoiserGtcrnModelConfig("speech/gtcrn_simple.onnx")
                numThreads = 2
            }))
        fun run(mono: FloatArray, rate: Int): Pair<FloatArray, Int> = d.run(mono, rate).let { it.samples to it.sampleRate }
        override fun close() = d.release()
    }

    // MARK: Rendering

    /** Seconds cleaned at once (the model starts fresh each piece), and the run-in heard before each piece. */
    const val PIECE = 30.0
    const val CONTEXT = 1.0

    /**
     * Decodes the file's sound, cleans it piece by piece and writes a 16-bit stereo WAV at the source's rate with the
     * source's timing: `strength` of the cleaned voice and the rest of the original on both sides (iOS mixIn). With
     * `autotune` the whole sound is kept and tuned last (iOS: after the cleaning, on the whole sound), then written.
     */
    suspend fun render(input: File, strength: Double, out: File, clean: ((FloatArray, Int) -> Pair<FloatArray, Int>)?,
                       autotune: cz.krechler.bombocut.model.AutotuneFX? = null, progress: (Double) -> Unit) {
        val wav = WavWriter(out)
        // Autotune: everything after the leading silence, tuned at the end
        var allL = FloatArray(0); var allR = FloatArray(0); var all = 0
        val scale = if (autotune != null) 0.85 else 1.0
        try {
            var rate = 0
            var l = FloatArray(0); var r = FloatArray(0); var n = 0
            var ctx = FloatArray(0)
            fun flush() {
                if (n == 0) return
                val mixed = if (clean != null && strength > 0.001) cleanPiece(l.copyOf(n), r.copyOf(n), ctx, rate, strength, clean)
                            else l.copyOf(n) to r.copyOf(n)
                if (autotune != null) {
                    if (all + n > allL.size) {
                        val cap = maxOf(all + n, allL.size * 2)
                        allL = allL.copyOf(cap); allR = allR.copyOf(cap)
                    }
                    mixed.first.copyInto(allL, all, 0, n); mixed.second.copyInto(allR, all, 0, n)
                    all += n
                } else wav.write(mixed.first, mixed.second, n)
                val c = minOf(n, (CONTEXT * rate).toInt())
                ctx = FloatArray(c) { i -> (l[n - c + i] + r[n - c + i]) / 2 }
                n = 0
            }
            decode(input) { frames, channels, sampleRate, at, total ->
                if (rate == 0) {
                    rate = sampleRate; wav.start(rate)
                    val piece = (PIECE * rate).toInt()
                    l = FloatArray(piece); r = FloatArray(piece)
                    // the sound starts later than the file: silence first, so index 0 is source time 0
                    val pad = (at * rate).toLong()
                    if (pad > 0) wav.silence(pad)
                }
                var i = 0
                val count = frames.size / channels
                while (i < count) {
                    l[n] = frames[i * channels]
                    r[n] = if (channels > 1) frames[i * channels + 1] else l[n]
                    n++; i++
                    if (n == l.size) flush()
                }
                if (total > 0) progress(minOf(0.99, at / total * scale))
            }
            coroutineContext.ensureActive()
            flush()
            if (rate == 0) throw IllegalStateException("This video has no sound.")
            if (autotune != null) {
                progress(0.9)
                val (tl, tr) = Autotune.process(allL.copyOf(all), allR.copyOf(all), rate.toDouble(), autotune)
                allL = FloatArray(0); allR = FloatArray(0)
                coroutineContext.ensureActive()
                wav.write(tl, tr, all)
            }
            wav.finish()
            progress(1.0)
        } catch (e: Throwable) {
            wav.abandon(); throw e
        }
    }

    /** One piece: the cleaned voice (heard after its run-in), back at the source rate, mixed in by `strength`. */
    fun cleanPiece(l: FloatArray, r: FloatArray, ctx: FloatArray, rate: Int, strength: Double,
                   clean: (FloatArray, Int) -> Pair<FloatArray, Int>): Pair<FloatArray, FloatArray> {
        val n = l.size
        val mono = FloatArray(ctx.size + n)
        ctx.copyInto(mono)
        for (i in 0 until n) mono[ctx.size + i] = (l[i] + r[i]) / 2
        val (voice, vr) = clean(mono, rate)
        val s = strength.coerceIn(0.0, 1.0).toFloat()
        val ol = FloatArray(n); val orr = FloatArray(n)
        for (i in 0 until n) {
            val v = resampled(voice, vr, rate, ctx.size + i)
            ol[i] = s * v + (1 - s) * l[i]
            orr[i] = s * v + (1 - s) * r[i]
        }
        return ol to orr
    }

    /** The sample of `x` (at `from` Hz) at index `i` of the `to` Hz timeline, linearly in between. */
    fun resampled(x: FloatArray, from: Int, to: Int, i: Int): Float {
        if (x.isEmpty()) return 0f
        val p = i.toDouble() * from / to
        val a = p.toInt()
        if (a >= x.size - 1) return x[x.size - 1].takeIf { a == x.size - 1 } ?: 0f
        val f = (p - a).toFloat()
        return x[a] * (1 - f) + x[a + 1] * f
    }

    /** The file's first sound track as float frames: (interleaved, channels, rate, seconds at, seconds total). */
    internal suspend fun decode(file: File, chunk: suspend (FloatArray, Int, Int, Double, Double) -> Unit) {
        val ex = MediaExtractor()
        ex.setDataSource(file.path)
        try {
            val track = (0 until ex.trackCount).firstOrNull { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                ?: throw IllegalStateException("This video has no sound.")
            ex.selectTrack(track)
            val fmt = ex.getTrackFormat(track)
            val total = if (fmt.containsKey(MediaFormat.KEY_DURATION)) fmt.getLong(MediaFormat.KEY_DURATION) / 1e6 else 0.0
            val codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(fmt, null, null, 0)
            codec.start()
            try {
                var channels = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                var rate = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                var float = false
                var first = true
                val info = MediaCodec.BufferInfo()
                var inputDone = false
                var outputDone = false
                while (!outputDone) {
                    coroutineContext.ensureActive()
                    if (!inputDone) {
                        val i = codec.dequeueInputBuffer(10_000)
                        if (i >= 0) {
                            val n = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                            if (n < 0) { codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inputDone = true }
                            else { codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0); ex.advance() }
                        }
                    }
                    val o = codec.dequeueOutputBuffer(info, 10_000)
                    if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val f = codec.outputFormat
                        channels = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        rate = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        float = f.containsKey(MediaFormat.KEY_PCM_ENCODING) && f.getInteger(MediaFormat.KEY_PCM_ENCODING) == android.media.AudioFormat.ENCODING_PCM_FLOAT
                    } else if (o >= 0) {
                        val buf = codec.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder())
                        buf.position(info.offset); buf.limit(info.offset + info.size)
                        val samples = if (float) FloatArray(info.size / 4).also { buf.asFloatBuffer().get(it) }
                                      else { val s = ShortArray(info.size / 2); buf.asShortBuffer().get(s); FloatArray(s.size) { s[it] / 32768f } }
                        codec.releaseOutputBuffer(o, false)
                        if (samples.isNotEmpty()) {
                            chunk(samples, channels, rate, if (first) maxOf(0.0, info.presentationTimeUs / 1e6) else info.presentationTimeUs / 1e6, total)
                            first = false
                        }
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                    }
                }
            } finally { codec.stop(); codec.release() }
        } finally { ex.release() }
    }

    /** A 16-bit stereo WAV written as it goes; the sizes go into the header at the end. */
    class WavWriter(private val file: File) {
        private var raf: RandomAccessFile? = null
        private var frames = 0L
        fun start(rate: Int) {
            file.parentFile?.mkdirs()
            raf = RandomAccessFile(file, "rw").also { it.setLength(0); it.write(header(rate, 0)) }
            this.rate = rate
        }
        private var rate = 48_000
        fun silence(count: Long) {
            val zero = ByteArray(4 * 4096)
            var left = count
            while (left > 0) { val k = minOf(left, 4096L).toInt(); raf!!.write(zero, 0, k * 4); left -= k; frames += k }
        }
        fun write(l: FloatArray, r: FloatArray, n: Int) {
            val b = ByteBuffer.allocate(n * 4).order(ByteOrder.LITTLE_ENDIAN)
            for (i in 0 until n) {
                b.putShort((l[i].coerceIn(-1f, 1f) * 32767).toInt().toShort())
                b.putShort((r[i].coerceIn(-1f, 1f) * 32767).toInt().toShort())
            }
            raf!!.write(b.array()); frames += n
        }
        fun finish() {
            val f = raf ?: return
            f.seek(0); f.write(header(rate, frames)); f.close(); raf = null
        }
        fun abandon() { runCatching { raf?.close() }; raf = null; file.delete() }

        companion object {
            fun header(rate: Int, frames: Long): ByteArray {
                val data = frames * 4
                return ByteBuffer.allocate(44).order(ByteOrder.LITTLE_ENDIAN).apply {
                    put("RIFF".toByteArray()); putInt((36 + data).toInt()); put("WAVE".toByteArray())
                    put("fmt ".toByteArray()); putInt(16); putShort(1); putShort(2); putInt(rate); putInt(rate * 4); putShort(4); putShort(16)
                    put("data".toByteArray()); putInt(data.toInt())
                }.array()
            }
        }
    }
}
