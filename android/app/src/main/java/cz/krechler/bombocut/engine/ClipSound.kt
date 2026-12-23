// Ported from Bombocut/Model/Audio.swift (AudioExtract.extractRetimed): the sound of a clip with a speed curve, retimed
// along the curve (pitch kept unless the clip turns that off), so it lines up with the clip as it plays. A sound item can
// only play at one speed. Written as a WAV, like a reversed sound: an .m4a from Android starts with the encoder's silence.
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
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.coroutines.resume

object ClipSound {
    /** The clip as its sound is taken out: at full volume, no fades, no Speech (the sound item carries those on). */
    fun plain(c: Clip): Clip = c.copy(volume = 1.0, fadeIn = 0.0, fadeOut = 0.0, speech = null, disabled = null, cut = null)

    /** The new file's name in Media and its length (seconds), null when the sound can't be read. */
    suspend fun retimed(context: Context, c: Clip): Pair<String, Double>? {
        withContext(Dispatchers.IO) { Paths.ensure() }
        val name = UUID.randomUUID().toString().uppercase() + ".wav"
        val file = Paths.mediaFile(name)
        val tap = WavTap(file)
        val comp = withContext(Dispatchers.IO) { CompositionBuilder.buildAudio(Project(name = "", clips = listOf(plain(c))), listOf(tap)) } ?: return null
        val scrap = File(context.cacheDir, "sound-${System.currentTimeMillis()}.m4a")
        var ok = false
        try {
            ok = withContext(Dispatchers.Main) {
                suspendCancellableCoroutine { cont ->
                    val t = Transformer.Builder(context).setAudioMimeType(MimeTypes.AUDIO_AAC)
                        .addListener(object : Transformer.Listener {
                            override fun onCompleted(composition: Composition, exportResult: ExportResult) { if (cont.isActive) cont.resume(true) }
                            override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                                android.util.Log.w("Bombocut", "sound from video failed", exportException)
                                if (cont.isActive) cont.resume(false)
                            }
                        }).build()
                    t.start(comp, scrap.path)
                    cont.invokeOnCancellation { android.os.Handler(android.os.Looper.getMainLooper()).post { runCatching { t.cancel() } } }
                }
            }
            val length = tap.finish()
            ok = ok && length > 0.05
            return if (ok) name to length else null
        } finally {
            scrap.delete()
            if (!ok) { tap.finish(); file.delete() }
        }
    }
}

/** Writes the sound going through as a WAV (16-bit stereo). */
private class WavTap(file: File) : BaseAudioProcessor() {
    private val wav = SpeechCleanup.WavWriter(file)
    private var rate = 0
    private var frames = 0L
    private var l = FloatArray(0)
    private var r = FloatArray(0)

    /** Closes the file; its length in seconds. */
    fun finish(): Double { wav.finish(); return if (rate > 0) frames.toDouble() / rate else 0.0 }

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT)
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        if (rate == 0) { rate = inputAudioFormat.sampleRate; wav.start(rate) }
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val size = inputBuffer.remaining()
        if (size == 0) return
        val float = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val ch = inputAudioFormat.channelCount
        val n = size / (if (float) 4 else 2) / ch
        if (l.size < n) { l = FloatArray(n); r = FloatArray(n) }
        val src = inputBuffer.order(ByteOrder.nativeOrder())
        val out = replaceOutputBuffer(size).order(ByteOrder.nativeOrder())
        for (i in 0 until n) for (k in 0 until ch) {
            val v = if (float) src.float.also { out.putFloat(it) } else src.short.also { out.putShort(it) } / 32768f
            if (k == 0) { l[i] = v; r[i] = v } else if (k == 1) r[i] = v
        }
        wav.write(l, r, n); frames += n
        out.flip()
    }
}
