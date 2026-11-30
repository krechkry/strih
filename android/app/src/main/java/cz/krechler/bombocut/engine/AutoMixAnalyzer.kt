// Ported from Bombocut/Engine/AutoMixAnalyzer.swift (iOS 1.4, AUD-05): Auto Mix's ears. Decodes the used part of
// every sound, measures its loudness (LoudnessMeter) and asks a sound classifier where it hears speech and music.
// Rework: iOS uses Apple's SoundAnalysis; Android has CED tiny (Xiaomi, Apache 2.0, AudioSet's 527 sounds, 6 MB,
// bundled) through sherpa-onnx, on the same ~1 s windows with half overlap. The export's master stage is a Media3
// AudioProcessor (MasterProcessor) after the whole mix; the mix is measured first with an audio-only pass.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import androidx.media3.common.C
import androidx.media3.common.MimeTypes
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import androidx.media3.transformer.Composition
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import com.k2fsa.sherpa.onnx.AudioTagging
import com.k2fsa.sherpa.onnx.AudioTaggingConfig
import com.k2fsa.sherpa.onnx.AudioTaggingModelConfig
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.AutoMixPlan
import cz.krechler.bombocut.model.AutoMixSource
import cz.krechler.bombocut.model.LoudnessMeter
import cz.krechler.bombocut.model.MasterLimiter
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.TimeSpan
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.isActive
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.coroutines.resume

object AutoMixAnalyzer {
    data class Input(
        val id: UUID, val isClip: Boolean, val name: String, val file: File,
        val sourceStart: Double, val sourceEnd: Double, val timelineStart: Double, val timelineEnd: Double,
        val voiceover: Boolean, val volume: Double,
    )

    /** Every sound in the project that plays: the clips' own sound and the sound items (muted and off ones left alone). */
    fun inputs(p: Project): List<Input> {
        val out = mutableListOf<Input>()
        val starts = p.clipStarts
        p.clips.forEachIndexed { i, c ->
            if (c.volume <= 0.001 || c.isOff || c.still || c.outPoint - c.inPoint <= 0.05) return@forEachIndexed
            val f = SpeechCleanup.readyFile(c) ?: Paths.mediaFile(c.mediaFile)
            out.add(Input(c.id, true, locf("Clip %lld", i + 1), f, c.inPoint, c.outPoint, starts[i], starts[i] + c.duration, false, c.volume))
        }
        val end = p.duration
        for (a in p.audio) {
            if (a.volume <= 0.001 || a.isOff || a.start >= end) continue
            val len = minOf(a.duration, end - a.start)
            if (len <= 0.05) continue
            val f = SpeechCleanup.readyFile(a) ?: Paths.mediaFile(a.file)
            out.add(Input(a.id, false, a.name, f, a.inPoint, a.inPoint + len * a.speed, a.start, a.start + len,
                          a.file.startsWith("voiceover-"), a.volume))
        }
        return out
    }

    /** One source after the other (the classifier and the decoder are heavy enough on their own). */
    suspend fun analyze(inputs: List<Input>, progress: (Int) -> Unit): List<AutoMixSource> = withContext(Dispatchers.Default) {
        val out = mutableListOf<AutoMixSource>()
        try {
            for ((n, inp) in inputs.withIndex()) {
                if (!isActive) break
                measure(inp) { isActive }?.let { out.add(it) }
                withContext(Dispatchers.Main) { progress(n + 1) }
            }
        } finally {
            Tagger.unload()
        }
        out
    }

    fun measure(inp: Input, alive: () -> Boolean = { true }): AutoMixSource? {
        val heard = try { listen(inp.file, inp.sourceStart, inp.sourceEnd, alive) } catch (e: Exception) {
            android.util.Log.w("Bombocut", "auto mix could not hear ${inp.name}", e); null
        } ?: return null
        val srcLen = maxOf(0.001, inp.sourceEnd - inp.sourceStart)
        val scale = (inp.timelineEnd - inp.timelineStart) / srcLen
        val speech = AutoMixPlan.merge(heard.speech, 0.4)
        val speechTL = speech.map { TimeSpan(inp.timelineStart + it.start * scale, inp.timelineStart + it.end * scale) }
        val guess = AutoMixPlan.guess(heard.speechShare, heard.musicShare, inp.timelineEnd - inp.timelineStart, inp.voiceover)
        val speechLUFS = if (speech.isEmpty()) null else heard.meter.integrated { t -> speech.any { t >= it.start && t <= it.end } }
        return AutoMixSource(inp.id, inp.isClip, inp.name, guess, guess, heard.meter.integrated(), speechLUFS,
                             heard.meter.momentaryMax(), TimeSpan(inp.timelineStart, inp.timelineEnd), speechTL, inp.volume)
    }

    private class Heard(val meter: LoudnessMeter, val speech: List<TimeSpan>, val speechShare: Double, val musicShare: Double)

    /** Decodes `from...to`: the meter gets every frame, the classifier ~1 s mono windows every half second. */
    private fun listen(file: File, from: Double, to: Double, alive: () -> Boolean): Heard? {
        var meter: LoudnessMeter? = null
        var rate = 48_000
        var win = FloatArray(0)
        var filled = 0
        var sinceHop = 0
        var frames = 0L
        val windows = mutableListOf<Tagger.Window>()
        try {
            PcmDecoder.stream(file, {}, alive, { sr -> rate = sr; meter = LoudnessMeter(2, sr); win = FloatArray(sr) }, from, to) { l, r ->
                meter?.add(l, r)
                // a ring of the last second (mono); every half second it is heard as one window
                if (win.isEmpty()) return@stream
                win[(frames % win.size).toInt()] = (l + r) * 0.5f
                if (filled < win.size) filled++
                frames++
                if (++sinceHop >= rate / 2 && filled == win.size) {
                    sinceHop = 0
                    val end = frames.toDouble() / rate
                    // the ring in time order (oldest first)
                    val at = (frames % win.size).toInt()
                    val ordered = FloatArray(win.size) { win[(at + it) % win.size] }
                    Tagger.hear(ordered, rate)?.let { windows.add(it.copy(start = end - 1.0, end = end)) }
                }
            }
        } catch (e: PcmDecoder.NoSound) {
            return null
        }
        // shorter than a second: heard once, all of it
        if (windows.isEmpty() && filled > rate / 4) Tagger.hear(win.copyOf(filled), rate)?.let { windows.add(it.copy(start = 0.0, end = filled.toDouble() / rate)) }
        val m = meter ?: return null
        if (frames == 0L && filled == 0) return null
        val total = maxOf(1, windows.size)
        val speech = windows.filter { it.speech }.map { TimeSpan(it.start, it.end) }
        return Heard(m, speech,
                     if (windows.isEmpty()) 0.0 else windows.count { it.speech }.toDouble() / total,
                     if (windows.isEmpty()) 0.0 else windows.count { it.music }.toDouble() / total)
    }

    /**
     * Loudness of the finished mix as the export will play it (the timeline's sound, audio only, measured while
     * Transformer writes a throwaway file), for the master stage. null when it can't be read.
     */
    suspend fun mixLoudness(context: Context, project: Project): Double? {
        val probe = MeterProcessor()
        val comp = CompositionBuilder.buildAudio(project, listOf(probe)) ?: return null
        val out = File(context.cacheDir, "automix-${System.currentTimeMillis()}.m4a")
        val ok = withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { cont ->
                val t = Transformer.Builder(context)
                    .setAudioMimeType(MimeTypes.AUDIO_AAC)
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, exportResult: ExportResult) { if (cont.isActive) cont.resume(true) }
                        override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                            android.util.Log.w("Bombocut", "auto mix: could not measure the mix", exportException)
                            if (cont.isActive) cont.resume(false)
                        }
                    })
                    .build()
                t.start(comp, out.path)
                cont.invokeOnCancellation { t.cancel() }
            }
        }
        out.delete()
        return if (ok) probe.meter?.integrated() else null
    }
}

/**
 * The sound classifier: CED tiny on ~1 s of mono sound. Tuned on real recordings (bench/automix-android, 31 of 31
 * right: LibriVox speech, 6 music tracks, speech over music 6 and 12 dB under the voice, rain / wind / sea / train /
 * engine / fire / helicopter / street, single effects): speech when one of AudioSet's speech classes (Speech, man,
 * woman, child, Conversation, Narration) is over 0.22 (iOS: SoundAnalysis "speech" > 0.35; CED scores speech lower
 * when music plays under it); music when Music or Singing is over 0.5 (as iOS) and the window isn't speech: CED
 * hears the music under a voice in nearly every window, and talking over music has to come out as dialogue.
 */
object Tagger {
    const val modelAsset = "tagging/model.int8.onnx"
    const val labelsAsset = "tagging/labels.csv"
    private val speechClasses = setOf(0, 1, 2, 3, 4, 5)
    private val musicClasses = setOf(137, 27)
    private var model: AudioTagging? = null

    data class Window(val start: Double, val end: Double, val speech: Boolean, val music: Boolean)

    @Synchronized private fun load(): AudioTagging? {
        model?.let { return it }
        val assets = SpeechCleanup.assets ?: return null
        val m = AudioTaggingModelConfig().also { it.ced = modelAsset; it.numThreads = 1 }
        val cfg = AudioTaggingConfig().also { it.model = m; it.labels = labelsAsset; it.topK = 527 }
        return runCatching { AudioTagging(assets, cfg) }.onFailure { android.util.Log.w("Bombocut", "sound classifier didn't load", it) }
            .getOrNull()?.also { model = it }
    }

    @Synchronized fun unload() { model?.release(); model = null }

    @Synchronized fun hear(mono: FloatArray, rate: Int): Window? {
        val t = load() ?: return null
        val s = t.createStream()
        return try {
            s.acceptWaveform(mono, rate)
            val events = t.compute(s, 527)
            var speech = 0f; var music = 0f
            for (e in events) {
                if (e.index in speechClasses) speech = maxOf(speech, e.prob)
                if (e.index in musicClasses) music = maxOf(music, e.prob)
            }
            Window(0.0, 0.0, speech > 0.22f, music > 0.5f && speech <= 0.22f)
        } finally {
            s.release()
        }
    }
}

/** Passes the sound through and measures its loudness (the mix before the master stage). */
class MeterProcessor : BaseAudioProcessor() {
    @Volatile var meter: LoudnessMeter? = null
    private var channels = 2
    private var float = false

    override fun onConfigure(input: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (input.encoding != C.ENCODING_PCM_16BIT && input.encoding != C.ENCODING_PCM_FLOAT) throw AudioProcessor.UnhandledAudioFormatException(input)
        channels = input.channelCount
        float = input.encoding == C.ENCODING_PCM_FLOAT
        meter = LoudnessMeter(minOf(2, channels), input.sampleRate)
        return input
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val n = inputBuffer.remaining()
        if (n == 0) return
        val m = meter
        val order = inputBuffer.duplicate().order(ByteOrder.nativeOrder())
        if (m != null) {
            if (float) {
                val f = order.asFloatBuffer(); val frames = f.remaining() / channels
                for (k in 0 until frames) m.add(f.get(k * channels), if (channels > 1) f.get(k * channels + 1) else f.get(k * channels))
            } else {
                val s = order.asShortBuffer(); val frames = s.remaining() / channels
                for (k in 0 until frames) m.add(s.get(k * channels) / 32768f, if (channels > 1) s.get(k * channels + 1) / 32768f else s.get(k * channels) / 32768f)
            }
        }
        val out = replaceOutputBuffer(n)
        out.put(inputBuffer)
        out.flip()
    }
}

/** The master stage at export: gain to the platform plus the look-ahead limiter, over the whole mix. */
class MasterProcessor(private val gainDB: Double, private val ceilingDB: Double) : BaseAudioProcessor() {
    private var limiter: MasterLimiter? = null
    private var channels = 2
    private var float = false
    private var buf = FloatArray(0)

    override fun onConfigure(input: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (input.encoding != C.ENCODING_PCM_16BIT && input.encoding != C.ENCODING_PCM_FLOAT) throw AudioProcessor.UnhandledAudioFormatException(input)
        channels = input.channelCount
        float = input.encoding == C.ENCODING_PCM_FLOAT
        limiter = MasterLimiter(gainDB, ceilingDB, channels, input.sampleRate.toDouble())
        return input
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val bytes = inputBuffer.remaining()
        if (bytes == 0) return
        val lim = limiter ?: run { replaceOutputBuffer(bytes).put(inputBuffer).flip(); return }
        val src = inputBuffer.order(ByteOrder.nativeOrder())
        val n = bytes / (if (float) 4 else 2)
        if (buf.size < n) buf = FloatArray(n)
        if (float) { val f = src.asFloatBuffer(); f.get(buf, 0, n) } else { val s = src.asShortBuffer(); for (i in 0 until n) buf[i] = s.get(i) / 32768f }
        inputBuffer.position(inputBuffer.position() + bytes)
        lim.process(buf, 0, n)
        val out = replaceOutputBuffer(bytes).order(ByteOrder.nativeOrder())
        if (float) for (i in 0 until n) out.putFloat(buf[i])
        else for (i in 0 until n) out.putShort((buf[i] * 32767f).coerceIn(-32768f, 32767f).toInt().toShort())
        out.flip()
    }
}
