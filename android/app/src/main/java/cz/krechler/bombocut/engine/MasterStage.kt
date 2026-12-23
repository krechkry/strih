// Auto Mix's master stage at export (iOS AutoMixAnalyzer.mixLoudness / master + MasterLimiter): the finished mix is
// measured first (a sound-only run of the same composition), then turned to the platform's loudness with a look-ahead
// peak limiter while the video is written.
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
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.AutoMixState
import cz.krechler.bombocut.model.LoudnessMeter
import cz.krechler.bombocut.model.MasterLimiter
import cz.krechler.bombocut.model.MixCategory
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.coroutines.resume
import kotlin.math.log10
import kotlin.math.pow

class MasterStage(private val gainDB: Double, private val ceilingDB: Double) : BaseAudioProcessor() {
    private var limiter: MasterLimiter? = null
    private var buf = FloatArray(0)

    companion object {
        /** The last measured mix: the Auto Mix it belongs to and its loudness (LUFS). */
        @Volatile private var measured: Pair<AutoMixState, Double>? = null

        /** The master stage for an export, null when the project has no Auto Mix or "Balance only". */
        fun of(p: Project): MasterStage? {
            val st = p.autoMix ?: return null
            val target = st.settings.target
            val mix = measured?.takeIf { it.first === st }?.second ?: estimatedLufs(p) ?: return null
            // half a dB under the ceiling as a true peak margin (iOS)
            return MasterStage(gain(target.lufs ?: return null, mix), target.ceiling - 0.5)
        }

        fun gain(target: Double, mix: Double): Double = (target - mix).coerceIn(-20.0, 30.0)

        /** Measures the finished mix for the export of `p` (iOS mixLoudness): sound only, so it takes a few seconds even
         *  for long projects. `range`: only that part is exported. */
        suspend fun measure(context: Context, p: Project, range: ClosedFloatingPointRange<Double>? = null) {
            measured = null
            val st = p.autoMix ?: return
            if (st.settings.target.lufs == null) return
            val meter = MixMeter()
            val heard = withContext(Dispatchers.IO) { p.copy(audio = p.audio + layerSounds(p)) }
            val comp = withContext(Dispatchers.IO) { CompositionBuilder.buildAudio(heard, listOf(meter), range) } ?: return
            val out = File(context.cacheDir, "mix-${System.currentTimeMillis()}.m4a")
            val ok = withContext(Dispatchers.Main) {
                suspendCancellableCoroutine { cont ->
                    val t = Transformer.Builder(context).setAudioMimeType(MimeTypes.AUDIO_AAC)
                        .addListener(object : Transformer.Listener {
                            override fun onCompleted(composition: Composition, exportResult: ExportResult) { if (cont.isActive) cont.resume(true) }
                            override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) { if (cont.isActive) cont.resume(false) }
                        }).build()
                    t.start(comp, out.path)
                    cont.invokeOnCancellation { android.os.Handler(android.os.Looper.getMainLooper()).post { runCatching { t.cancel() }; out.delete() } }
                }
            }
            out.delete()
            if (ok) meter.integrated()?.let { measured = st to it; android.util.Log.i("Bombocut", "auto mix: the mix reads ${"%.1f".format(it)} LUFS") }
        }

        /** The video layers' own sound as sound items, so the sound-only run hears them too (a speed curve at its average). */
        fun layerSounds(p: Project, hasAudio: (String) -> Boolean = CompositionBuilder::hasAudio): List<AudioItem> =
            p.overlays.mapNotNull { o ->
                val v = o.kind as? OverlayKind.Video ?: return@mapNotNull null
                if (o.isOff || o.volume <= 0.001 || o.start >= p.duration - 0.01 || !hasAudio(v.file)) return@mapNotNull null
                val length = minOf(o.duration, p.duration - o.start)
                val speed = o.curveRetime?.let { rt -> (rt.source(rt.local(v.inPoint) + length) - v.inPoint) / maxOf(length, 0.01) } ?: o.speed
                AudioItem(file = v.file, name = "", sourceDuration = v.sourceDuration, inPoint = v.inPoint, start = o.start,
                          duration = length, speed = maxOf(speed, 0.05), volume = o.volume)
            }

        /** The mix's loudness from its sounds at their volumes, weighted by how long each plays (when it can't be measured). */
        fun estimatedLufs(p: Project): Double? {
            val st = p.autoMix ?: return null
            val total = maxOf(p.duration, 0.01)
            var energy = 0.0
            for (s in st.sources) {
                val l = (if (s.category == MixCategory.dialogue) s.speechLUFS ?: s.lufs else s.lufs) ?: continue
                val vol = (p.clips.firstOrNull { it.id == s.id }?.volume ?: p.audio.firstOrNull { it.id == s.id }?.volume) ?: continue
                if (vol <= 0.001) continue
                val share = ((s.span.end - s.span.start) / total).coerceIn(0.0, 1.0)
                energy += share * 10.0.pow((l + 20 * log10(vol)) / 10)
            }
            return if (energy > 0) 10 * log10(energy) else null
        }
    }

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT)
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        limiter = MasterLimiter(gainDB, ceilingDB, inputAudioFormat.channelCount, inputAudioFormat.sampleRate.toDouble())
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val size = inputBuffer.remaining()
        if (size == 0) return
        val float = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val n = if (float) size / 4 else size / 2
        if (buf.size < n) buf = FloatArray(n)
        val src = inputBuffer.order(ByteOrder.nativeOrder())
        for (i in 0 until n) buf[i] = if (float) src.float else src.short / 32768f
        limiter?.process(buf, n)
        val out = replaceOutputBuffer(size).order(ByteOrder.nativeOrder())
        for (i in 0 until n) {
            if (float) out.putFloat(buf[i]) else out.putShort((buf[i] * 32767f).toInt().coerceIn(-32768, 32767).toShort())
        }
        out.flip()
    }
}

/** Listens to the whole mix on its way through (nothing changes) and says how loud it is. */
class MixMeter : BaseAudioProcessor() {
    private var meter: LoudnessMeter? = null
    private var buf = FloatArray(0)

    fun integrated(): Double? = meter?.integrated()

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT)
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        if (meter == null) meter = LoudnessMeter(inputAudioFormat.channelCount, inputAudioFormat.sampleRate)
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val size = inputBuffer.remaining()
        if (size == 0) return
        val float = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val n = if (float) size / 4 else size / 2
        if (buf.size < n) buf = FloatArray(n)
        val src = inputBuffer.order(ByteOrder.nativeOrder())
        val out = replaceOutputBuffer(size).order(ByteOrder.nativeOrder())
        for (i in 0 until n) {
            if (float) { val v = src.float; buf[i] = v; out.putFloat(v) } else { val v = src.short; buf[i] = v / 32768f; out.putShort(v) }
        }
        // mono plays from both sides: BS.1770 counts both
        if (inputAudioFormat.channelCount == 1) for (i in 0 until n) buf[i] *= SQRT2
        meter?.add(buf, n)
        out.flip()
    }

    private companion object { const val SQRT2 = 1.4142135f }
}
