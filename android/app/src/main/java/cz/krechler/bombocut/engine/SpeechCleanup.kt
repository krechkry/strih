// Ported from Bombocut/Engine/SpeechCleanup.swift (iOS 1.3.2): the cleaned-up sound of clips and sounds, a WAV per
// (file, settings) kept in the cache, that the composition plays instead of the file's own sound. Same timing as the
// source, from 0. The queue drops work nobody wants any more ("Voice cleanup: drop outdated jobs").
// Rework: Remove noise is DPDFNet (Ceva, Apache 2.0, from the DeepFilterNet family; 48 kHz, bundled, 10.6 MB) through
// sherpa-onnx, which the app already carries for captions, instead of DeepFilterNet3 on Core ML. Enhance voice
// (Sidon, a Core ML model) and Apple's Audio Mix don't exist on Android: their settings stay in the project.
package cz.krechler.bombocut.engine

import android.content.res.AssetManager
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import com.k2fsa.sherpa.onnx.OfflineSpeechDenoiser
import com.k2fsa.sherpa.onnx.OfflineSpeechDenoiserConfig
import com.k2fsa.sherpa.onnx.OfflineSpeechDenoiserDpdfNetModelConfig
import com.k2fsa.sherpa.onnx.OfflineSpeechDenoiserModelConfig
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SpeechFX
import cz.krechler.bombocut.model.SpeechMath
import cz.krechler.bombocut.model.SpeechSource
import cz.krechler.bombocut.model.speechSource
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.resume

object SpeechCleanup {
    /** Work in progress, by cache key: 0...1 (Compose reads it). */
    var progress by mutableStateOf<Map<String, Double>>(emptyMap())
        private set
    /** Keys that failed (not retried until the settings change). */
    var failed by mutableStateOf<Set<String>>(emptySet())
        private set
    /** Goes up every time a cleaned sound is finished (the preview builds again with it). */
    var made by mutableIntStateOf(0)
        private set

    /** The keys the open project plays now (the editor sets it): queued or running work for others is dropped. */
    var wanted: (() -> Set<String>)? = null

    @Volatile var folder: File? = null
    @Volatile var assets: AssetManager? = null

    private val queue = ArrayDeque<SpeechSource>()
    private var running = false
    private val done = mutableListOf<() -> Unit>()
    private var current: Job? = null
    private var currentKey: String? = null
    private val scope = MainScope()

    fun init(context: android.content.Context) {
        folder = File(context.cacheDir, "speech").also { it.mkdirs() }
        assets = context.applicationContext.assets
    }

    // MARK: Cache

    fun key(c: Clip): String? = SpeechMath.key(c.speechSource)
    fun key(a: AudioItem): String? = SpeechMath.key(a.speechSource)

    fun file(key: String): File? = folder?.let { File(it, "$key.wav") }

    fun readyFile(src: SpeechSource?): File? = SpeechMath.key(src)?.let { file(it) }?.takeIf { it.exists() && it.length() > 44 }
    fun readyFile(c: Clip): File? = readyFile(c.speechSource)
    fun readyFile(a: AudioItem): File? = readyFile(a.speechSource)

    fun needsWork(src: SpeechSource?): Boolean {
        val k = SpeechMath.key(src) ?: return false
        return readyFile(src) == null && k !in failed
    }

    fun isWorking(c: Clip): Double? = key(c)?.let { progress[it] }
    fun isWorking(a: AudioItem): Double? = key(a)?.let { progress[it] }

    /** Everything in the project that still has to be made: clips and sound items. */
    fun missing(p: Project): List<SpeechSource> =
        (p.clips.map { it.speechSource } + p.audio.map { it.speechSource }).filterNotNull().filter { needsWork(it) }

    /** Cleaned sounds every clip and sound in the project plays now (by cache key). */
    fun keys(p: Project): Set<String> =
        (p.clips.map { it.speechSource } + p.audio.map { it.speechSource }).mapNotNull { SpeechMath.key(it) }.toSet()

    // MARK: Work (on the main thread; the rendering itself runs off it)

    private fun prune() {
        val w = wanted?.invoke() ?: return
        val drop = queue.filter { c -> SpeechMath.key(c)?.let { it !in w } == true }
        if (drop.isNotEmpty()) {
            queue.removeAll(drop.toSet())
            progress = progress - drop.mapNotNull { SpeechMath.key(it) }.toSet()
        }
        val k = currentKey
        if (k != null && k !in w) current?.cancel()
    }

    /** Makes what is missing for these sounds (one at a time), then calls `then`. */
    fun process(sources: List<SpeechSource>, then: () -> Unit = {}) {
        prune()
        for (c in sources) {
            if (!needsWork(c)) continue
            val k = SpeechMath.key(c) ?: continue
            if (k in progress || queue.any { SpeechMath.key(it) == k }) continue
            queue.addLast(c)
            progress = progress + (k to 0.0)
        }
        done.add(then)
        if (!running) scope.launch { runQueue() }
    }

    private suspend fun runQueue() {
        running = true
        while (queue.isNotEmpty()) {
            val c = queue.removeFirst()
            val k = SpeechMath.key(c) ?: continue
            if (wanted?.invoke()?.contains(k) == false) { progress = progress - k; continue }
            val out = file(k) ?: continue
            val job = scope.launch(Dispatchers.Default) {
                render(Paths.mediaFile(c.file), c.fx, c.reversed, out) { p ->
                    scope.launch { if (k in progress) progress = progress + (k to p) }
                }
            }
            current = job
            currentKey = k
            job.join()
            // a cancelled job leaves no file: not a failure (it can be made again later)
            if (!job.isCancelled && !out.exists()) failed = failed + k
            current = null
            currentKey = null
            progress = progress - k
            made++
        }
        running = false
        // the model holds its weights in memory: let go of them until the next job
        Denoiser.unload()
        val calls = done.toList()
        done.clear()
        calls.forEach { it() }
    }

    /** Export: makes everything the project needs and waits for it. */
    suspend fun prepare(project: Project) {
        val todo = missing(project)
        if (todo.isEmpty()) return
        suspendCancellableCoroutine { cont -> process(todo) { if (cont.isActive) cont.resume(Unit) } }
    }

    // MARK: Rendering (off the main thread)

    /**
     * Decodes the sound, cleans it and writes a 48 kHz stereo WAV with the source's timing (`reversed`: turned round
     * at the end, matching AudioReverser's copy sample for sample). A failure leaves no file (logged).
     */
    private suspend fun render(file: File, fx: SpeechFX, reversed: Boolean, out: File, progress: (Double) -> Unit) {
        val ctx = kotlin.coroutines.coroutineContext
        try {
            progress(0.02)
            var (l, r) = PcmDecoder.decode(file, { progress(0.02 + 0.18 * it) }, { ctx.isActive })
            // never shorter than the file (its sound can end a little before its picture): the composition plays the
            // cleaned file in a row of its own, where a short item would pull the next ones early
            val whole = ((Reverser.length(file) ?: 0.0) * SpeechMath.sampleRate).toInt()
            if (!reversed && whole > l.size) { l = l.copyOf(whole); r = r.copyOf(whole) }
            progress(0.2)
            if (fx.denoise > 0.001) {
                val clean = Denoiser.enhance(SpeechMath.mean(l, r), { progress(0.2 + 0.7 * it) }, { ctx.isActive })
                SpeechMath.mixIn(clean, fx.denoise, l, r)
            }
            if (!ctx.isActive) return
            progress(0.95)
            if (reversed) { l.reverse(); r.reverse() }
            SpeechMath.writeWav(l, r, out)
            progress(1.0)
        } catch (e: CancellationException) {
            out.delete()
        } catch (e: Throwable) {
            android.util.Log.w("Bombocut", "speech cleanup failed for ${file.name}", e)
            out.delete()
        }
    }
}

/**
 * DPDFNet through sherpa-onnx, loaded once from the app's assets. Long sounds go in 20 s pieces that overlap by
 * half a second and are crossfaded (memory stays small, progress and Stop work between pieces).
 */
object Denoiser {
    const val asset = "denoise/dpdfnet2_48khz_hr.onnx"
    private var model: OfflineSpeechDenoiser? = null

    @Synchronized private fun load(): OfflineSpeechDenoiser {
        model?.let { return it }
        val m = OfflineSpeechDenoiserModelConfig().also { c ->
            c.dpdfnet = OfflineSpeechDenoiserDpdfNetModelConfig().also { it.model = asset }
            c.numThreads = maxOf(1, minOf(4, Runtime.getRuntime().availableProcessors() - 1))
        }
        val cfg = OfflineSpeechDenoiserConfig(m)
        return OfflineSpeechDenoiser(SpeechCleanup.assets, cfg).also { model = it }
    }

    @Synchronized fun unload() { model?.release(); model = null }

    /** Cleans 48 kHz mono speech; same length out. */
    @Synchronized fun enhance(mono: FloatArray, progress: (Double) -> Unit = {}, alive: () -> Boolean = { true }): FloatArray {
        val d = load()
        val rate = SpeechMath.sampleRate
        val overlap = rate / 2
        val pieces = SpeechMath.chunks(mono.size, rate * 20, overlap)
        val out = FloatArray(mono.size)
        pieces.forEachIndexed { k, (a, b) ->
            if (!alive()) throw CancellationException()
            val got = d.run(mono.copyOfRange(a, b), rate)
            var y = got.samples
            if (got.sampleRate != rate) y = SpeechMath.resample(y, got.sampleRate, rate)
            SpeechMath.blendIn(out, y, a, overlap)
            progress((k + 1).toDouble() / pieces.size)
        }
        return out
    }
}

/**
 * A sound played backwards (iOS AudioReverser): the whole file decoded like the speech tools read it, turned round
 * and written next to the original in the Media folder. Its file name and length.
 */
object AudioReverser {
    suspend fun reverse(file: String): Pair<String, Double> = withContext(Dispatchers.Default) {
        val (l, r) = PcmDecoder.decode(Paths.mediaFile(file))
        l.reverse(); r.reverse()
        Paths.ensure()
        val name = java.util.UUID.randomUUID().toString().uppercase() + ".wav"
        SpeechMath.writeWav(l, r, Paths.mediaFile(name))
        name to l.size.toDouble() / SpeechMath.sampleRate
    }
}
