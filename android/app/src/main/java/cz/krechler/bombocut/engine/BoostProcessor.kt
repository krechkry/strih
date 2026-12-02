// Ported from Bombocut/Engine/GainTap.swift (iOS 1bc4c77): makes the sound louder than 0 dB, in the preview and
// the export alike. Samples past full scale are cut off (clipping): turned up far enough the sound distorts, on
// purpose ("fried audio" is allowed).
package cz.krechler.bombocut.engine

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import java.nio.ByteBuffer

class BoostProcessor(val boost: Float) : BaseAudioProcessor() {
    companion object {
        /** iOS GainTap.split: the part of a gain past 1 (1 when there is none). */
        fun boostOf(gain: Double): Double = if (gain > 1.0001 && gain.isFinite()) gain else 1.0
        /** A boost for a gain past 0 dB, or null. */
        fun make(gain: Double): BoostProcessor? = boostOf(gain).takeIf { it > 1.0 }?.let { BoostProcessor(it.toFloat()) }
    }

    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT)
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        return inputAudioFormat
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val size = inputBuffer.remaining()
        if (size == 0) return
        val out = replaceOutputBuffer(size)
        if (inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT) {
            while (inputBuffer.remaining() >= 4) out.putFloat((inputBuffer.float * boost).coerceIn(-1f, 1f))
        } else {
            while (inputBuffer.remaining() >= 2) {
                val v = inputBuffer.short * boost
                out.putShort(v.coerceIn(Short.MIN_VALUE.toFloat(), Short.MAX_VALUE.toFloat()).toInt().toShort())
            }
        }
        out.flip()
    }
}
