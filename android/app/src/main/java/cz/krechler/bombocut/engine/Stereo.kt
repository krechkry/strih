// Every sound goes into the mix in two channels, like on iOS (AVFoundation mixes in stereo, the export writes two channels).
// Media3 takes the channels of the first sound for the whole mix: a first clip filmed with a mono mic turned the music of
// the whole video into mono, in the preview and in the export.
package cz.krechler.bombocut.engine

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.BaseAudioProcessor
import java.nio.ByteBuffer

class Stereo : BaseAudioProcessor() {
    override fun onConfigure(inputAudioFormat: AudioProcessor.AudioFormat): AudioProcessor.AudioFormat {
        if (inputAudioFormat.channelCount == 2) return AudioProcessor.AudioFormat.NOT_SET   // passes through
        if (inputAudioFormat.encoding != C.ENCODING_PCM_16BIT && inputAudioFormat.encoding != C.ENCODING_PCM_FLOAT)
            throw AudioProcessor.UnhandledAudioFormatException(inputAudioFormat)
        return AudioProcessor.AudioFormat(inputAudioFormat.sampleRate, 2, inputAudioFormat.encoding)
    }

    override fun queueInput(inputBuffer: ByteBuffer) {
        val n = inputAudioFormat.channelCount
        val float = inputAudioFormat.encoding == C.ENCODING_PCM_FLOAT
        val frames = inputBuffer.remaining() / (n * if (float) 4 else 2)
        if (frames == 0) return
        val out = replaceOutputBuffer(frames * if (float) 8 else 4)
        val left = side(n, 0); val right = side(n, 1)
        repeat(frames) {
            var l = 0f; var r = 0f
            for (c in 0 until n) {
                val v = if (float) inputBuffer.float else inputBuffer.short.toFloat()
                l += v * left[c]; r += v * right[c]
            }
            if (float) { out.putFloat(l); out.putFloat(r) }
            else { out.putShort(Math.round(l).coerceIn(-32768, 32767).toShort()); out.putShort(Math.round(r).coerceIn(-32768, 32767).toShort()) }
        }
        out.flip()
    }

    companion object {
        /** How much of each of `n` channels goes to the left (0) or right (1) one. One channel plays from both at full
         *  level; surround (left, right, middle, bass, then left and right ones) folds down as usual, never louder than it was. */
        fun side(n: Int, s: Int): FloatArray {
            if (n == 1) return floatArrayOf(1f)
            val w = FloatArray(n)
            w[s] = 1f
            if (n == 3 || n >= 5) w[2] = 0.7071f
            // the ones behind and at the sides: 5 has no bass channel, from 6 on the bass (3) is left out
            var c = if (n == 3) 3 else if (n == 4) 2 else if (n == 5) 3 else 4
            while (c < n) { if ((c - if (n == 4 || n >= 6) 0 else 1) % 2 == s) w[c] = 0.7071f; c++ }
            val sum = w.sum()
            return FloatArray(n) { w[it] / sum }
        }
    }
}
