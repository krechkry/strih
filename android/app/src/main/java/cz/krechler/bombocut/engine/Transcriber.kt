// Ported from Bombocut/Engine/Speech.swift (iOS a28b16c), Transcriber + SpeechEngine. Same workflow as iOS: the
// model once, then offline: the timeline's sound (mixed like the export), the speech model, word pieces with their
// times grouped into words (`words` is 1:1), then CaptionCutter (already ported) makes the lines.
// Reworked: the sound is exported by Media3 Transformer as 16 kHz mono (iOS: AVAssetExportSession m4a), the model
// runs through sherpa-onnx (iOS: FluidAudio), and long audio is cut at quiet spots into pieces of about 20 s (sherpa's
// offline recognizer listens to one piece at once). Not yet: SpellCheck (iOS UITextChecker), typed names.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.ChannelMixingAudioProcessor
import androidx.media3.common.audio.ChannelMixingMatrix
import androidx.media3.transformer.Composition
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import com.k2fsa.sherpa.onnx.OfflineModelConfig
import com.k2fsa.sherpa.onnx.OfflineRecognizer
import com.k2fsa.sherpa.onnx.OfflineRecognizerConfig
import com.k2fsa.sherpa.onnx.OfflineTransducerModelConfig
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SpellCheck
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlin.coroutines.coroutineContext
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import java.io.IOException
import java.nio.ByteOrder
import kotlin.coroutines.resume
import kotlin.coroutines.resumeWithException
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

object Transcriber {
    /** What a caption run is doing (iOS Transcriber.Phase). */
    sealed class Phase {
        data class Downloading(val fraction: Double) : Phase()
        data object PreparingAudio : Phase()
        data object LoadingModel : Phase()
        data class Listening(val fraction: Double) : Phase()
    }

    /** One word piece from the model, timeline seconds (FluidAudio's TokenTiming). */
    data class TokenTiming(val token: String, val startTime: Double, val endTime: Double, val confidence: Double = 1.0)

    const val RATE = 16_000

    /**
     * Words heard on the project's timeline. `range`: just this stretch (word times stay timeline seconds).
     * `phase` is called on the calling (main) thread's dispatcher.
     */
    suspend fun run(context: Context, project: Project, range: ClosedFloatingPointRange<Double>? = null,
                    language: String = "", names: String = "", phase: (Phase) -> Unit): List<CaptionWord> {
        if (!SpeechModel.isReady) {
            // the app's one download (the Storage screen shows the same); paused, this keeps waiting
            SpeechDownload.await { st ->
                when (st) {
                    is SpeechDownload.State.Downloading -> phase(Phase.Downloading(st.fraction))
                    is SpeechDownload.State.Paused -> phase(Phase.Downloading(st.fraction))
                    else -> {}
                }
            }
        }
        phase(Phase.PreparingAudio)
        // a stretch of the timeline (one clip, one line): only that is read, with silence around it, so a clip of half a
        // second is still long enough for the model and a word right at the start isn't cut short (iOS 1.4.1)
        val pad = if (range == null) 0.0 else RANGE_PAD
        val heard = try {
            kotlinx.coroutines.withTimeout(readLimitMs(range?.let { it.endInclusive - it.start } ?: project.duration)) {
                // a plain timeline: the clips' own sound straight from their files (no Media3 mix, no AAC on the way,
                // which cost words: "ušetří" heard as "už je tří"); anything else through Media3 like the export
                withContext(Dispatchers.IO) { directPcm(project, range) } ?: run {
                    val file = exportAudio(context, project, range)
                    try { withContext(Dispatchers.IO) { readPcm(file) } } finally { file.delete() }
                }
            }
        } catch (e: kotlinx.coroutines.TimeoutCancellationException) {
            throw IOException(cz.krechler.bombocut.app.loc("Reading the audio took too long. Try again."))
        }
        val samples = padded(heard, (pad * RATE).toInt())
        val hi = samples.size
        phase(Phase.LoadingModel)
        Engine.begin()
        val tokens = try {
        val recognizer = withContext(Dispatchers.IO) { Engine.recognizer() }
        val main = android.os.Handler(android.os.Looper.getMainLooper())
        val heardTokens = withContext(Dispatchers.Default) {
            val pieces = pieces(samples, 0, hi)
            val out = ArrayList<TokenTiming>()
            pieces.forEachIndexed { k, (a, b) ->
                coroutineContext.ensureActive()   // Cancel stops between the pieces
                val f = (k + 0.1) / pieces.size
                main.post { phase(Phase.Listening(f)) }
                val job = coroutineContext
                out += listenAll(recognizer, samples, a, b, language) { job.ensureActive() }
            }
            out
        }
        phase(Phase.Listening(1.0))
        heardTokens
        } finally { Engine.end() }
        var words = words(tokens, duration = hi.toDouble() / RATE)
        if (range != null) {
            val shift = range.start - pad
            // nothing is heard outside the stretch: a word stamped a little early or late is pulled inside it
            words = cz.krechler.bombocut.model.CaptionFit.words(words.map { it.copy(start = it.start + shift, end = it.end + shift) }, listOf(range))
        }
        return tidy(context, words, language, names)
    }

    /** Silence before and after a stretch of the timeline read on its own (seconds). */
    const val RANGE_PAD = 1.0

    /** Past this the reading is stuck: it stops with a message (iOS readLimit). */
    fun readLimitMs(seconds: Double): Long = ((30 + maxOf(0.0, seconds) * 0.5) * 1000).toLong()

    /** `x` with `n` samples of silence before and after. */
    fun padded(x: FloatArray, n: Int): FloatArray = if (n <= 0) x else FloatArray(x.size + 2 * n).also { x.copyInto(it, n) }

    /**
     * After the model, like iOS: the names you typed win over sound-alikes, then for Czech the Polish / Slovak
     * spellings go Czech. (iOS's third step, unsure words to the dictionary, needs the model's confidence: see SpellCheck.)
     */
    suspend fun tidy(context: Context, heard: List<CaptionWord>, language: String, names: String): List<CaptionWord> {
        val typed = SpellCheck.splitNames(names)
        var words = SpellCheck.applyNames(heard, typed)
        if (language == "cs") {
            val known = withContext(Dispatchers.IO) { CzechWords.load(context) }
            words = SpellCheck.czech(words, typed.map { it.lowercase() }.toSet()) { it in known }
        }
        return words
    }

    /**
     * The project as the speech model should hear it (iOS Transcriber.heard). `only`: listening to these clips; the
     * other clips are silent, and so is the sound lane, except sounds under a picked clip that has no sound of its
     * own: that is the clip's voice taken out onto the lane (Sound from video) or a voiceover on top of it.
     * (iOS also leaves out robo songs here; Android has none yet.)
     */
    fun heard(project: Project, only: Set<java.util.UUID>? = null): Project {
        if (only == null) return project
        val starts = project.clipStarts
        val silent = ArrayList<ClosedFloatingPointRange<Double>>()
        val clips = project.clips.mapIndexed { i, c ->
            if (c.id !in only) c.copy(volume = 0.0)
            else { if (c.isOff || c.volume <= 0.001) silent += starts[i]..(starts[i] + c.duration); c }
        }
        val audio = project.audio.filter { a ->
            !a.isOff && silent.any { minOf(it.endInclusive, a.end) - maxOf(it.start, a.start) > 0.05 }
        }
        return project.copy(clips = clips, audio = audio)
    }

    /** Anything to hear at all: a clip with its sound up, or a sound on the lane (the cleaned speech checked apart). */
    fun audible(p: Project, hasSound: (String) -> Boolean = { true }): Boolean =
        p.clips.any { !it.isOff && it.volume > 0.001 && !it.still && hasSound(it.mediaFile) } || p.audio.any { !it.isOff && it.volume > 0.001 }

    /** The timeline's sound as a mono .m4a in the cache (Transformer, the same mix as the export). */
    private suspend fun exportAudio(context: Context, project: Project, range: ClosedFloatingPointRange<Double>?): File {
        // nothing to hear (a muted clip, its sound left out): say so instead of listening to silence
        // a clip whose file has no sound track (a picture, a silent or reversed video) counts as muted
        if (!audible(project, CompositionBuilder::hasAudio) && project.clips.none { !it.isOff && SpeechCleanup.ready(it) != null })
            throw IOException(cz.krechler.bombocut.app.loc("There is no sound to listen to: the clips here are muted."))
        val mono = ChannelMixingAudioProcessor().apply {
            // every channel an equal share (Media3's own defaults only go up to stereo)
            for (ch in 1..8) putChannelMixingMatrix(ChannelMixingMatrix(ch, 1, FloatArray(ch) { 1f / ch }))
        }
        // the sound's own sample rate and a high AAC bitrate: AAC at 16 kHz and the default bitrate changed words
        // (Krystof's clip: "aby si mohl" came out "aby se mohla"); readPcm brings it to 16 kHz afterwards. iOS reads
        // the mix losslessly at 16 kHz.
        val comp = CompositionBuilder.buildAudio(project, listOf(mono), range) ?: throw IOException("Nothing to listen to.")
        val out = File(context.cacheDir, "captions-${System.currentTimeMillis()}.m4a")
        return withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { cont ->
                val t = Transformer.Builder(context)
                    .setAudioMimeType(MimeTypes.AUDIO_AAC)
                    .setEncoderFactory(androidx.media3.transformer.DefaultEncoderFactory.Builder(context)
                        .setRequestedAudioEncoderSettings(androidx.media3.transformer.AudioEncoderSettings.Builder().setBitrate(192_000).build())
                        .build())
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                            if (cont.isActive) cont.resume(out)
                        }
                        override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                            if (cont.isActive) cont.resumeWithException(IOException("Could not read the audio.", exportException))
                        }
                    })
                    .build()
                t.start(comp, out.path)
                // the transformer only listens on its own (main) thread
                cont.invokeOnCancellation {
                    val stop = Runnable { runCatching { t.cancel() }; out.delete() }
                    if (android.os.Looper.myLooper() == android.os.Looper.getMainLooper()) stop.run()
                    else android.os.Handler(android.os.Looper.getMainLooper()).post(stop)
                }
            }
        }
    }

    /** The timeline is plain enough to be read straight from the files: every clip and sound that is heard plays at
     *  its own speed, forwards, not in a Stack, without cleaned speech. */
    fun direct(project: Project): Boolean {
        val clipsOk = project.clips.all { c ->
            c.isOff || heardVolume(project, c) <= 0.001 || c.still ||
                (c.stack == null && c.reversed == null && !c.hasCurve && kotlin.math.abs(c.speed - 1.0) < 1e-6 &&
                 kotlin.math.abs(c.outerSpeed - 1.0) < 1e-6 && SpeechCleanup.ready(c) == null &&
                 c.retime.segs.all { kotlin.math.abs(it.srcLen - it.outLen) < 1e-6 })
        }
        val audioOk = project.audio.all { a ->
            a.isOff || a.volume <= 0.001 || (kotlin.math.abs(a.speed - 1.0) < 1e-6 && a.reverse == null && a.speech == null && SpeechCleanup.ready(a) == null)
        }
        return clipsOk && audioOk
    }

    /** The timeline's sound mixed straight from the files, mono at 16 kHz (null when it isn't [direct]). `range`: only that
     *  stretch. A file without sound adds nothing. */
    suspend fun directPcm(project: Project, range: ClosedFloatingPointRange<Double>?): FloatArray? = try {
        directMix(project, range)
    } catch (e: kotlinx.coroutines.CancellationException) { throw e
    } catch (e: Exception) { null }   // a file the decoder can't read: the export path tries instead

    /** A clip's level as the export plays it: its own volume times its Stack's (a muted Stack is muted). */
    private fun heardVolume(project: Project, c: cz.krechler.bombocut.model.Clip): Double =
        c.volume * (project.stack(c.id)?.volume ?: 1.0)

    private suspend fun directMix(project: Project, range: ClosedFloatingPointRange<Double>?): FloatArray? {
        if (!direct(project)) return null
        // nothing to hear: the same message as the export path, not "No speech found"
        if (!audible(project, CompositionBuilder::hasAudio))
            throw IOException(cz.krechler.bombocut.app.loc("There is no sound to listen to: the clips here are muted."))
        val from = range?.start ?: 0.0
        val to = range?.endInclusive ?: project.duration
        val out = FloatArray(maxOf(1, ((to - from) * RATE).toInt()))
        suspend fun add(file: java.io.File, srcFrom: Double, at: Double, length: Double, gain: Double) {
            // only the part inside [from, to)
            val a = maxOf(at, from); val b = minOf(at + length, to)
            if (b - a < 0.02) return
            val pcm = decodeSegment(file, srcFrom + (a - at), srcFrom + (b - at)) ?: return
            val o = ((a - from) * RATE).toInt()
            val g = minOf(gain, 1.0).toFloat()   // louder than the file adds nothing for listening
            for (i in pcm.indices) { val k = o + i; if (k in out.indices) out[k] += pcm[i] * g }
        }
        val starts = project.clipStarts
        project.clips.forEachIndexed { i, c ->
            coroutineContext.ensureActive()
            val v = heardVolume(project, c)
            if (c.isOff || v <= 0.001 || c.still) return@forEachIndexed
            // a transition is a cut in its middle, like the export's sound-only mix (two voices never overlap)
            val (h, t) = CompositionBuilder.audioTrims(project, i) ?: return@forEachIndexed
            if (c.duration - h - t < 0.02) return@forEachIndexed
            add(cz.krechler.bombocut.model.Paths.mediaFile(c.mediaFile), c.inPoint + h, starts[i] + h, c.duration - h - t, v)
        }
        for (a in project.audio) {
            coroutineContext.ensureActive()
            if (a.isOff || a.volume <= 0.001) continue
            add(cz.krechler.bombocut.model.Paths.mediaFile(a.file), a.inPoint, a.start, a.duration, a.volume)
        }
        for (i in out.indices) out[i] = out[i].coerceIn(-1f, 1f)
        return out
    }

    /** One file's sound from source second `a` to `b`, mono at 16 kHz (null: no sound track). */
    private suspend fun decodeSegment(file: java.io.File, a: Double, b: Double): FloatArray? {
        if (!file.exists()) return null
        val ex = MediaExtractor()
        try {
            ex.setDataSource(file.path)
            val track = (0 until ex.trackCount).firstOrNull {
                ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return null
            ex.selectTrack(track)
            val fmt = ex.getTrackFormat(track)
            ex.seekTo((a * 1_000_000).toLong(), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
            try {
                codec.configure(fmt, null, null, 0)
                codec.start()
                var sr = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                var ch = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                var enc = android.media.AudioFormat.ENCODING_PCM_16BIT
                var down: Downsampler? = null
                var started = false
                val mono = FloatArray(8192)
                val info = MediaCodec.BufferInfo()
                val aUs = (a * 1_000_000).toLong(); val bUs = (b * 1_000_000).toLong()
                var inputDone = false; var outputDone = false
                while (!outputDone) {
                    coroutineContext.ensureActive()
                    if (!inputDone) {
                        val i = codec.dequeueInputBuffer(10_000)
                        if (i >= 0) {
                            val got = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                            if (got < 0 || ex.sampleTime > bUs + 100_000) { codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inputDone = true }
                            else { codec.queueInputBuffer(i, 0, got, ex.sampleTime, 0); ex.advance() }
                        }
                    }
                    val o = codec.dequeueOutputBuffer(info, 10_000)
                    if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        codec.outputFormat.let {
                            sr = it.getInteger(MediaFormat.KEY_SAMPLE_RATE); ch = it.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                            if (it.containsKey(MediaFormat.KEY_PCM_ENCODING)) enc = it.getInteger(MediaFormat.KEY_PCM_ENCODING)
                        }
                        // 16-bit or float only; anything else goes through the export path
                        if (enc != android.media.AudioFormat.ENCODING_PCM_16BIT && enc != android.media.AudioFormat.ENCODING_PCM_FLOAT)
                            throw IOException("PCM encoding $enc")
                    } else if (o >= 0) {
                        val raw = codec.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder())
                        val isFloat = enc == android.media.AudioFormat.ENCODING_PCM_FLOAT
                        val shorts = if (isFloat) null else raw.asShortBuffer()
                        val floats = if (isFloat) raw.asFloatBuffer() else null
                        fun sample(i: Int): Float = floats?.get(i) ?: (shorts!!.get(i) / 32768f)
                        val frames = info.size / (if (isFloat) 4 else 2) / ch
                        // the samples inside [a, b] only (a decoder starts at the sync point before a)
                        val t0 = info.presentationTimeUs
                        val first = if (t0 >= aUs) 0 else minOf(frames, ((aUs - t0) * sr / 1_000_000).toInt())
                        val last = if (t0 >= bUs) 0 else minOf(frames, ((bUs - t0) * sr / 1_000_000).toInt().coerceAtLeast(0))
                        if (last > first) {
                            val d = down?.takeIf { it.from == sr } ?: Downsampler(sr, RATE).also { nd -> down?.let { nd.takeOver(it) }; down = nd }
                            // a sound that starts after `a` (a late audio track): silence up to it, so its words keep their time
                            if (!started && t0 > aUs) {
                                var gap = ((t0 - aUs) * sr / 1_000_000).toInt()
                                java.util.Arrays.fill(mono, 0f)
                                while (gap > 0) { val k = minOf(gap, mono.size); d.push(mono, k); gap -= k }
                            }
                            started = true
                            var f = first
                            while (f < last) {
                                val k0 = minOf(mono.size, last - f)
                                for (j in 0 until k0) {
                                    var m = 0f
                                    for (k in 0 until ch) m += sample((f + j) * ch + k)
                                    mono[j] = m / ch
                                }
                                d.push(mono, k0); f += k0
                            }
                        }
                        codec.releaseOutputBuffer(o, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0 || t0 > bUs) outputDone = true
                    }
                }
                codec.stop()
                return down?.finish()
            } finally { codec.release() }
        } finally { ex.release() }
    }

    /** Decodes the exported sound to floats, mono at 16 kHz (mixed down and resampled again if a codec changed it). */
    private suspend fun readPcm(file: File): FloatArray {
        val ex = MediaExtractor()
        try {
            ex.setDataSource(file.path)
            val track = (0 until ex.trackCount).firstOrNull {
                ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return FloatArray(0)
            ex.selectTrack(track)
            val fmt = ex.getTrackFormat(track)
            val codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
            try {
            codec.configure(fmt, null, null, 0)
            codec.start()
            var sr = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var ch = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            // brought to 16 kHz while decoding (a 10 minute timeline at 48 kHz would otherwise sit in memory 3x over)
            var down: Downsampler? = null
            val mono = FloatArray(8192)
            val info = MediaCodec.BufferInfo()
            var inputDone = false; var outputDone = false
            while (!outputDone) {
                coroutineContext.ensureActive()
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val got = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                        if (got < 0) { codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inputDone = true }
                        else { codec.queueInputBuffer(i, 0, got, ex.sampleTime, 0); ex.advance() }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    codec.outputFormat.let { sr = it.getInteger(MediaFormat.KEY_SAMPLE_RATE); ch = it.getInteger(MediaFormat.KEY_CHANNEL_COUNT) }
                } else if (o >= 0) {
                    val buf = codec.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder()).asShortBuffer()
                    val frames = info.size / 2 / ch
                    val d = down?.takeIf { it.from == sr } ?: Downsampler(sr, RATE).also { nd -> down?.let { nd.takeOver(it) }; down = nd }
                    var f = 0
                    while (f < frames) {
                        val k0 = minOf(mono.size, frames - f)
                        for (j in 0 until k0) {
                            var m = 0f
                            for (k in 0 until ch) m += buf.get((f + j) * ch + k) / 32768f
                            mono[j] = m / ch
                        }
                        d.push(mono, k0)
                        f += k0
                    }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                }
            }
            codec.stop()
            return down?.finish() ?: FloatArray(0)
            } finally { codec.release() }
        } finally { ex.release() }
    }

    /**
     * Brings decoded sound to `to` Hz as it comes, in small parts: a windowed-sinc low-pass (cut just under half of
     * `to`, so nothing above it folds into the speech band) read at each output sample. Pure, unit tested.
     */
    class Downsampler(val from: Int, val to: Int) {
        private val step = from.toDouble() / to
        private val taps: FloatArray = if (from <= to) floatArrayOf(1f) else run {
            val n = (8 * step).toInt() or 1
            val fc = 0.45 / step     // cycles per input sample
            val h = n / 2
            val t = FloatArray(n) { i ->
                val x = (i - h).toDouble()
                val sinc = if (x == 0.0) 2 * fc else kotlin.math.sin(2 * Math.PI * fc * x) / (Math.PI * x)
                val w = 0.42 - 0.5 * kotlin.math.cos(2 * Math.PI * i / (n - 1)) + 0.08 * kotlin.math.cos(4 * Math.PI * i / (n - 1))
                (sinc * w).toFloat()
            }
            val sum = t.sum(); for (i in t.indices) t[i] /= sum
            t
        }
        private val half = taps.size / 2
        private var pending = FloatArray(1 shl 14)
        private var count = 0           // samples in `pending`
        private var base = 0L           // input index of pending[0]
        private var next = 0.0          // input position of the next output sample
        private var out = FloatArray(1 shl 18)
        private var made = 0

        fun push(x: FloatArray, n: Int) {
            if (count + n > pending.size) pending = pending.copyOf(maxOf(pending.size * 2, count + n))
            System.arraycopy(x, 0, pending, count, n)
            count += n
            emit(final = false)
        }

        private fun emit(final: Boolean) {
            while (true) {
                val c = Math.round(next)
                if (!final && c + half >= base + count) break
                if (final && c >= base + count) break
                var acc = 0f
                for (j in taps.indices) {
                    val idx = c - half + j - base
                    if (idx >= 0 && idx < count) acc += taps[j] * pending[idx.toInt()]
                }
                if (made == out.size) out = out.copyOf(maxOf(out.size * 2, 4096))
                out[made++] = acc
                next += step
            }
            // keep only what the next outputs still read
            val keep = (Math.round(next) - half - base).coerceIn(0, count.toLong()).toInt()
            if (keep > 0) { System.arraycopy(pending, keep, pending, 0, count - keep); count -= keep; base += keep }
        }

        /** The sound had another rate up to here (a decoder changed it): carries on with what is made so far. */
        fun takeOver(o: Downsampler) { out = o.finish(); made = out.size }

        fun finish(): FloatArray { emit(final = true); return out.copyOf(made) }
    }

    /** Linear resampling (tests and odd cases; the decoded sound goes through Downsampler). */
    fun resample(x: FloatArray, from: Int, to: Int): FloatArray {
        if (from == to || x.isEmpty()) return x
        val n = (x.size.toLong() * to / from).toInt()
        return FloatArray(n) { i ->
            val p = i.toDouble() * from / to
            val a = p.toInt().coerceAtMost(x.size - 1)
            val b = min(a + 1, x.size - 1)
            val f = (p - a).toFloat()
            x[a] * (1 - f) + x[b] * f
        }
    }

    /**
     * Cuts [lo, hi) into pieces of about 20 s (at most 28 s) at the quietest 0.3 s between 14 and 28 s, so no word is
     * cut in half. Longer pieces were tried (55 s, 2026-12-16): the model's memory went from 1.2 to 1.8 GB on a 49 s
     * clip, too much for 4 GB phones (iOS 47c14e78), and the words in the app were the same. Pure: tested.
     */
    fun pieces(x: FloatArray, lo: Int, hi: Int, target: Double = 20.0, minS: Double = 14.0, maxS: Double = 28.0): List<Pair<Int, Int>> {
        val out = ArrayList<Pair<Int, Int>>()
        val minLen = (minS * RATE).toInt(); val maxLen = (maxS * RATE).toInt()
        val hop = RATE / 100                           // 10 ms
        val win = 30                                    // 0.3 s of hops
        var a = lo
        while (hi - a > maxLen) {
            val from = a + minLen; val to = min(hi, a + maxLen)
            val hops = (to - from) / hop
            val energy = DoubleArray(hops) { h ->
                var s = 0.0; val o = from + h * hop
                for (i in o until min(o + hop, hi)) s += x[i] * x[i]
                s
            }
            var best = -1; var bestE = Double.MAX_VALUE
            var sum = 0.0
            for (h in 0 until hops) {
                sum += energy[h]
                if (h >= win) sum -= energy[h - win]
                if (h >= win - 1) {
                    // prefer quiet spots near the target length a little (ties go to about 20 s)
                    val mid = from + (h - win / 2) * hop
                    val bias = 1 + 0.15 * kotlin.math.abs((mid - a).toDouble() / RATE - target) / target
                    val e = sum * bias
                    if (e < bestE) { bestE = e; best = mid }
                }
            }
            val cut = if (best > a) best else a + (target * RATE).toInt()
            out.add(a to cut)
            a = cut
        }
        if (hi - a > RATE / 10) out.add(a to hi)
        return out
    }

    /**
     * A piece through the model, then once more for any stretch of speech it left out. Parakeet hears a whole piece
     * at once and sometimes drops a sentence in another language next to a longer one (an English sentence between
     * Czech ones came out as nothing, on iOS too). Such a stretch, loud but without a single word, is listened to
     * on its own, where it comes out in its own language. Silence and steady noise are never loud enough to count.
     */
    private fun listenAll(r: OfflineRecognizer, x: FloatArray, a: Int, b: Int, language: String, check: () -> Unit): List<TokenTiming> {
        // the caption language's alphabet on the piece as heard; a stretch listened to again is another language,
        // so it keeps its own alphabet (an English sentence in Ukrainian captions stays in Latin letters)
        val toks = ArrayList(inScript(listen(r, x, a, b), language))
        val heard = toks.filter { it.token.trim('▁', ' ').isNotEmpty() }.map { it.startTime }
        for ((s, e) in missed(x, a, b, heard)) {
            check()   // Cancel stops between them too
            val pad = (0.15 * RATE).toInt()
            // Latin captions: the other language is Latin too (no Cyrillic slipping back in through here)
            val again = listen(r, x, max(a, s - pad), min(b, e + pad))
            val more = (if (script(language) == Script.LATIN) inScript(again, language) else again)
                .filter { m -> heard.none { abs(it - m.startTime) < 0.1 } }
            toks += more
        }
        toks.sortBy { it.startTime }
        return toks
    }

    /**
     * Stretches of [lo, hi) with speech in them: 10 ms steps louder than both 8 % of the loud end (95th percentile)
     * and three times the quiet end (10th percentile), pauses under 0.25 s bridged, at least 0.8 s long. Pure.
     */
    fun speechRegions(x: FloatArray, lo: Int, hi: Int): List<Pair<Int, Int>> {
        val hop = RATE / 100
        val n = (hi - lo) / hop
        if (n <= 0) return emptyList()
        val e = DoubleArray(n) { i ->
            var sum = 0.0; val o = lo + i * hop
            for (j in o until o + hop) sum += x[j].toDouble() * x[j]
            kotlin.math.sqrt(sum / hop + 1e-12)
        }
        val sorted = e.sortedArray()
        fun pct(p: Double) = sorted[((sorted.size - 1) * p).toInt()]
        val thr = maxOf(pct(0.95) * 0.08, pct(0.10) * 3, 1e-3)
        val out = ArrayList<Pair<Int, Int>>()
        var i = 0
        while (i < n) {
            if (e[i] < thr) { i++; continue }
            var j = i; var last = i
            while (j < n && (e[j] >= thr || (j - last) * 0.01 < 0.25)) { if (e[j] >= thr) last = j; j++ }
            if ((last + 1 - i) * 0.01 >= 0.8) out.add((lo + i * hop) to (lo + (last + 1) * hop))
            i = j
        }
        return out
    }

    /** Speech stretches of [lo, hi) with no word starting in them (`heard`: word piece starts, seconds); neighbours under 0.6 s apart join. */
    fun missed(x: FloatArray, lo: Int, hi: Int, heard: List<Double>): List<Pair<Int, Int>> {
        val out = ArrayList<Pair<Int, Int>>()
        for ((a, b) in speechRegions(x, lo, hi)) {
            val sa = a.toDouble() / RATE - 0.1; val sb = b.toDouble() / RATE + 0.1
            if (heard.any { it in sa..sb }) continue
            if (out.isNotEmpty() && a - out.last().second < (0.6 * RATE).toInt()) out[out.size - 1] = out.last().first to b
            else out.add(a to b)
        }
        return out
    }

    /** One piece through the model: its word pieces, timeline seconds. */
    private fun listen(r: OfflineRecognizer, x: FloatArray, a: Int, b: Int): List<TokenTiming> {
        val s = r.createStream()
        try {
            s.acceptWaveform(x.copyOfRange(a, b), RATE)
            r.decode(s)
            val res = r.getResult(s)
            val off = a.toDouble() / RATE
            val n = min(res.tokens.size, res.timestamps.size)
            return (0 until n).map { i ->
                val st = res.timestamps[i].toDouble()
                // TDT gives each piece's length; otherwise it lasts until the next one starts
                val d = res.durations.getOrNull(i)?.toDouble()?.takeIf { it > 0 }
                    ?: ((res.timestamps.getOrNull(i + 1)?.toDouble() ?: (st + 0.2)) - st)
                TokenTiming(res.tokens[i], off + st, off + st + max(d, 0.02))
            }
        } finally { s.release() }
    }

    /** The alphabet a caption language is written in (FluidAudio Language.script, which iOS passes the language to). */
    enum class Script { LATIN, CYRILLIC, GREEK }

    fun script(language: String): Script? = when (language) {
        "ru", "uk", "be", "bg", "sr" -> Script.CYRILLIC
        "el" -> Script.GREEK
        "" -> null
        else -> if (cz.krechler.bombocut.model.CaptionLanguage.item(language) != null || language == "bs") Script.LATIN else null
    }

    /** Every letter of a word piece fits the alphabet (FluidAudio TokenLanguageFilter.matches, 1:1). */
    fun matches(token: String, script: Script): Boolean {
        val t = token.replace("▁", "")
        if (t.isEmpty()) return true
        fun asciiLetter(v: Int) = (v in 0x41..0x5A) || (v in 0x61..0x7A)
        return t.codePoints().allMatch { v ->
            when (script) {
                Script.LATIN -> v in 0x20..0x7F || v in 0xA0..0xFF || v in 0x100..0x17F || v in 0x180..0x24F ||
                    v in 0x300..0x36F || v in 0x1E00..0x1EFF
                Script.CYRILLIC -> v in 0x400..0x4FF || (v in 0x20..0x7F && !asciiLetter(v))
                Script.GREEK -> v in 0x370..0x3FF || v in 0x1F00..0x1FFF || v in 0x300..0x36F || (v in 0x20..0x7F && !asciiLetter(v))
            }
        }
    }

    /**
     * Word pieces in another alphabet than the caption language are left out (no Cyrillic in Czech, no Latin in
     * Ukrainian). iOS gives FluidAudio the language and its decoder swaps such a piece for the best one in the right
     * alphabet at every step; sherpa-onnx has no such hook, so here they are dropped after decoding. A word that
     * loses its first piece hands the space on to the next piece, so words don't glue together.
     */
    fun inScript(tokens: List<TokenTiming>, language: String): List<TokenTiming> {
        val sc = script(language) ?: return tokens
        val out = ArrayList<TokenTiming>(tokens.size)
        var carrySpace = false
        for (t in tokens) {
            if (matches(t.token, sc)) {
                out += if (carrySpace && !t.token.startsWith("▁") && !t.token.startsWith(" ")) t.copy(token = "▁" + t.token) else t
                carrySpace = false
            } else if (t.token.startsWith("▁") || t.token.startsWith(" ")) carrySpace = true
        }
        return out
    }

    /**
     * Word pieces -> words (Swift Transcriber.words, 1:1). A piece starting with a space (or SentencePiece's "▁")
     * begins a new word; punctuation pieces stick to the word before. Times come straight from the model.
     */
    fun words(tokens: List<TokenTiming>, duration: Double): List<CaptionWord> {
        val out = ArrayList<CaptionWord>()
        val conf = ArrayList<Double>()
        val limit = if (duration > 0) duration else Double.MAX_VALUE
        // a space can come as a piece of its own (the model does it before numbers and after commas): the next
        // piece starts a word (iOS 5f83783d; without it "videa, řeřicha" came out as "videa,řeřicha")
        var spaced = false
        for (t in tokens) {
            var piece = t.token.replace("▁", " ")
            var startsWord = piece.startsWith(" ") || out.isEmpty() || spaced
            piece = piece.trim(' ')
            if (piece.isEmpty()) { spaced = spaced || t.token.isNotEmpty(); continue }
            spaced = false
            // a number right after a word is its own word ("necelých 10", never "necelých10"); "MP3" stays whole
            if (!startsWord && piece.first().isDigit()) {
                val prev = out.lastOrNull()?.text
                if (prev != null && prev.length >= 3 && prev.last().isLowerCase()) startsWord = true
            }
            val s = min(max(t.startTime, 0.0), limit); val e = min(max(t.endTime, t.startTime), limit)
            val punct = piece.all { ".,!?…;:\"'«»„“”()-–".contains(it) }
            if (startsWord && !(punct && out.isNotEmpty())) {
                out.add(CaptionWord(piece, s, max(e, s + 0.04), t.confidence))
                conf.add(t.confidence)
            } else if (out.isNotEmpty()) {
                val i = out.size - 1
                conf[i] = min(conf[i], t.confidence)
                out[i] = out[i].copy(text = out[i].text + piece, end = if (!punct) max(out[i].end, e) else out[i].end, confidence = conf[i])
            }
        }
        // never overlapping, never past the end
        for (i in 0 until out.size - 1) if (out[i].end > out[i + 1].start) out[i] = out[i].copy(end = max(out[i].start + 0.02, out[i + 1].start))
        return out
    }

    /** Keeps the model loaded between caption runs (iOS SpeechEngine). */
    object Engine {
        @Volatile private var loaded: OfflineRecognizer? = null

        @Synchronized fun recognizer(): OfflineRecognizer {
            loaded?.let { return it }
            if (!SpeechModel.isReady) throw IOException("The speech model isn't downloaded yet.")
            val cfg = OfflineRecognizerConfig(
                modelConfig = OfflineModelConfig(
                    transducer = OfflineTransducerModelConfig(
                        encoder = SpeechModel.file("encoder.int8.onnx").path,
                        decoder = SpeechModel.file("decoder.int8.onnx").path,
                        joiner = SpeechModel.file("joiner.int8.onnx").path,
                    ),
                    tokens = SpeechModel.file("tokens.txt").path,
                    modelType = "nemo_transducer",
                    numThreads = max(1, min(4, Runtime.getRuntime().availableProcessors() - 1)),
                ),
                // beam search: the int8 model on Android makes more mistakes than iOS's Core ML one with greedy
                // decoding; four paths win most of them back (řeřicha, čepici, Prague) at little cost
                decodingMethod = "modified_beam_search",
                maxActivePaths = 4,
            )
            cfg.featConfig.featureDim = 128
            return OfflineRecognizer(null, cfg).also { loaded = it }
        }

        @Synchronized fun unload() { loaded?.release(); loaded = null }

        /** Runs using the model right now (the memory guard leaves it alone while one does). */
        val busy = java.util.concurrent.atomic.AtomicInteger(0)

        /** The phone runs short of memory: the model goes (about 650 MB), unless captions are being made; it loads
         *  again next time (iOS SpeechMemory: a message, not a closed app, on 4 GB iPhones). */
        @Synchronized fun unloadIfIdle(): Boolean { if (busy.get() > 0 || loaded == null) return false; unload(); return true }

        private val runs = java.util.concurrent.atomic.AtomicInteger(0)
        fun begin() { runs.incrementAndGet(); busy.incrementAndGet() }

        /** A run is over. A minute without another one and the model goes: it holds about 1 GB, and with a mask being made
         *  or a 4K clip playing next to it the app came to 2 GB, the most Google Play allows on a 4 GB phone. */
        fun end() {
            busy.decrementAndGet()
            val run = runs.get()
            kotlin.concurrent.thread(isDaemon = true, name = "speech-idle") { Thread.sleep(IDLE_MS); if (run == runs.get()) unloadIfIdle() }
        }
        private const val IDLE_MS = 60_000L
    }
}
