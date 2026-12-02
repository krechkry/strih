// Auto Mix's master stage at export (iOS AutoMixAnalyzer.master + MasterLimiter): the whole mix brought to the
// platform's loudness with a look-ahead peak limiter. iOS measures the real mix first; Android works the mix's
// loudness out from what Auto Mix heard (each sound at its new volume, weighted by how long it plays), close enough
// for a starting point and never over the ceiling thanks to the limiter.
package cz.krechler.bombocut.engine

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import cz.krechler.bombocut.model.MasterLimiter
import cz.krechler.bombocut.model.MixCategory
import cz.krechler.bombocut.model.Project
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.log10
import kotlin.math.pow

class MasterStage(private val gainDB: Double, private val ceilingDB: Double) : BaseAudioProcessor() {
    private var limiter: MasterLimiter? = null
    private var buf = FloatArray(0)

    companion object {
        /** The master stage for an export, null when the project has no Auto Mix or "Balance only". */
        fun of(p: Project): MasterStage? {
            val st = p.autoMix ?: return null
            val target = st.settings.target.lufs ?: return null
            val mix = estimatedLufs(p) ?: return null
            return MasterStage(target - mix, st.settings.target.ceiling)
        }

        /** The mix's loudness from its sounds at their volumes, weighted by how long each plays. */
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
