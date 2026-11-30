// Android's stand-in for SpeechCleanup.decode (iOS AVAssetReaderAudioMixOutput at 48 kHz stereo float): MediaCodec
// decodes the file's sound, padded at the start so index 0 is source time 0, resampled to 48 kHz (SpeechMath).
package cz.krechler.bombocut.engine

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.SpeechMath
import java.io.File
import java.nio.ByteOrder

/** A growing float array (no boxing: a minute of sound is millions of samples). */
class FloatBuf(capacity: Int = 1 shl 16) {
    var data = FloatArray(capacity); private set
    var size = 0; private set
    fun add(v: Float) { if (size == data.size) data = data.copyOf(data.size * 2); data[size++] = v }
    fun zeros(n: Int) { repeat(n) { add(0f) } }
    fun toArray(): FloatArray = data.copyOf(size)
}

object PcmDecoder {
    class NoSound : Exception(loc("This video has no sound."))

    /**
     * The file's sound as 48 kHz stereo (mono goes to both sides; more channels: the first two). Of several sound
     * tracks the first plain one (at most 2 channels) wins, like iOS AudioPick. `progress` 0...1, `alive` is asked
     * between buffers (false: stop with a CancellationException).
     */
    fun decode(file: File, progress: (Double) -> Unit = {}, alive: () -> Boolean = { true }): Pair<FloatArray, FloatArray> {
        val l = FloatBuf(); val r = FloatBuf()
        var sr = SpeechMath.sampleRate
        stream(file, progress, alive, { sr = it }) { a, b -> l.add(a); r.add(b) }
        if (l.size == 0) throw NoSound()
        return SpeechMath.resample(l.toArray(), sr, SpeechMath.sampleRate) to SpeechMath.resample(r.toArray(), sr, SpeechMath.sampleRate)
    }

    /**
     * The file's sound frame by frame (left, right) at its own rate, which `rate` gets before the first frame (the
     * silence before a late start included). Throws NoSound for a file without a sound track. With `from` / `to`
     * (seconds): only the frames in that part (no silence added before it).
     */
    fun stream(file: File, progress: (Double) -> Unit, alive: () -> Boolean, rate: (Int) -> Unit,
               from: Double = 0.0, to: Double = Double.MAX_VALUE, frame: (Float, Float) -> Unit) {
        val ex = MediaExtractor()
        try {
            ex.setDataSource(file.path)
            val audio = (0 until ex.trackCount).filter { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
            val track = audio.firstOrNull { runCatching { ex.getTrackFormat(it).getInteger(MediaFormat.KEY_CHANNEL_COUNT) <= 2 }.getOrDefault(false) }
                ?: audio.firstOrNull() ?: throw NoSound()
            ex.selectTrack(track)
            val fmt = ex.getTrackFormat(track)
            val durationUs = runCatching { fmt.getLong(MediaFormat.KEY_DURATION) }.getOrDefault(0L)
            val codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(fmt, null, null, 0)
            codec.start()
            val ranged = from > 0.0 || to < Double.MAX_VALUE
            if (from > 0.0) ex.seekTo((from * 1e6).toLong(), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            var sr = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var ch = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var float = false
            var first = true
            val info = MediaCodec.BufferInfo()
            var inDone = false; var outDone = false
            try {
                while (!outDone) {
                    if (!alive()) throw kotlinx.coroutines.CancellationException()
                    if (!inDone) {
                        val i = codec.dequeueInputBuffer(10_000)
                        if (i >= 0) {
                            val n = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                            if (n < 0) { codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inDone = true }
                            else {
                                if (durationUs > 0) progress((ex.sampleTime.toDouble() / durationUs).coerceIn(0.0, 1.0))
                                codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0); ex.advance()
                            }
                        }
                    }
                    val o = codec.dequeueOutputBuffer(info, 10_000)
                    if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                        val f = codec.outputFormat
                        sr = f.getInteger(MediaFormat.KEY_SAMPLE_RATE)
                        ch = f.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
                        float = f.containsKey(MediaFormat.KEY_PCM_ENCODING) && f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
                    } else if (o >= 0) {
                        if (info.size > 0) {
                            if (first) {
                                first = false
                                // the sound starts later than 0: silence before it, in the decoder's own rate
                                rate(sr)
                                if (!ranged) repeat(SpeechMath.padStart(info.presentationTimeUs / 1e6, sr)) { frame(0f, 0f) }
                            }
                            // the part asked for: frames from `from` until `to`
                            val t0 = info.presentationTimeUs / 1e6
                            val skip = if (ranged) ((from - t0) * sr).toInt().coerceAtLeast(0) else 0
                            val stopAt = if (ranged) ((to - t0) * sr).toLong().coerceAtMost(Int.MAX_VALUE.toLong()).toInt() else Int.MAX_VALUE
                            if (ranged && stopAt <= 0) outDone = true
                            val bb = codec.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder())
                            bb.position(info.offset); bb.limit(info.offset + info.size)
                            if (float) {
                                val fb = bb.asFloatBuffer()
                                val frames = fb.remaining() / ch
                                for (k in skip until minOf(frames, stopAt)) { val a = fb.get(k * ch); frame(a, if (ch > 1) fb.get(k * ch + 1) else a) }
                                if (stopAt <= frames) outDone = true
                            } else {
                                val sb = bb.asShortBuffer()
                                val frames = sb.remaining() / ch
                                for (k in skip until minOf(frames, stopAt)) {
                                    val a = sb.get(k * ch) / 32768f
                                    frame(a, if (ch > 1) sb.get(k * ch + 1) / 32768f else a)
                                }
                                if (stopAt <= frames) outDone = true
                            }
                        }
                        codec.releaseOutputBuffer(o, false)
                        if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outDone = true
                    }
                }
            } finally {
                runCatching { codec.stop() }; codec.release()
            }
        } finally {
            ex.release()
        }
    }
}
