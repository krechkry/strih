// Ported from Bombocut/Engine/Voiceover.swift (iOS AUD-02): the mic recorded into an .m4a in the Media folder while the
// video plays. Sync: the mic says when each frame was captured (AudioRecord.getTimestamp), the first written one is
// compared with the player's clock, so the take knows the exact timeline time of its first sample. The mic starts a
// moment before the picture; that pre-roll is skipped with the sound item's in point, not cut from the file.
package cz.krechler.bombocut.engine

import android.annotation.SuppressLint
import android.content.Context
import android.media.AudioDeviceInfo
import android.media.AudioFormat
import android.media.AudioManager
import android.media.AudioRecord
import android.media.AudioTimestamp
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMuxer
import android.media.MediaRecorder
import android.os.Handler
import android.os.Looper
import cz.krechler.bombocut.model.Paths
import java.io.File
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.log10
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

class VoiceRecorder(private val context: Context) {
    /** `firstHeard`: the clock (System.nanoTime, seconds) at which the mic heard the file's first sample. */
    class Take(val file: File, val duration: Double, val firstHeard: Double)

    val file: File = Paths.mediaFile(PREFIX + UUID.randomUUID().toString().uppercase() + ".m4a")
    /** Loudness of each buffer (0...1), on the main thread. */
    var onLevel: ((Float) -> Unit)? = null
    /** The mic stopped by itself: on the main thread. */
    var onBroken: (() -> Unit)? = null

    private var mic: AudioRecord? = null
    private var thread: Thread? = null
    @Volatile private var writing = false
    @Volatile private var running = false
    private var out: AacFile? = null
    private var firstHeard: Double? = null

    /** Starts the mic. Nothing is written until [arm]. Throws when there is no mic to use. */
    @SuppressLint("MissingPermission")   // asked for before the mode opens
    fun start() {
        Paths.ensure()
        val least = AudioRecord.getMinBufferSize(RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        val r = AudioRecord(MediaRecorder.AudioSource.MIC, RATE, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT, max(least, STEP * 2 * 8))
        if (r.state != AudioRecord.STATE_INITIALIZED) { r.release(); throw IllegalStateException("no mic") }
        // always the phone's own mic: headphones and Bluetooth only play the video, in full quality (iOS useBuiltInMic)
        (context.getSystemService(Context.AUDIO_SERVICE) as AudioManager).getDevices(AudioManager.GET_DEVICES_INPUTS)
            .firstOrNull { it.type == AudioDeviceInfo.TYPE_BUILTIN_MIC }?.let { r.setPreferredDevice(it) }
        r.startRecording()
        if (r.recordingState != AudioRecord.RECORDSTATE_RECORDING) { r.release(); throw IllegalStateException("the mic is taken") }
        mic = r; running = true
        thread = Thread({ listen(r) }, "voiceover").also { it.start() }
    }

    /** From now on every buffer goes into the file. */
    fun arm() { writing = true }

    private fun listen(r: AudioRecord) {
        val main = Handler(Looper.getMainLooper())
        val buf = ShortArray(STEP); val ts = AudioTimestamp()
        var read = 0L
        while (running) {
            val n = r.read(buf, 0, STEP)
            if (n <= 0) { if (running) main.post { onBroken?.invoke() }; break }
            val l = level(buf, n)
            main.post { onLevel?.invoke(l) }
            if (writing) {
                try {
                    val o = out ?: AacFile(file, RATE).also {
                        out = it
                        // when the mic heard this buffer's first sample (without a timestamp: just now, less the buffer)
                        firstHeard = if (r.getTimestamp(ts, AudioTimestamp.TIMEBASE_MONOTONIC) == AudioRecord.SUCCESS && ts.framePosition > 0)
                            heardAt(read, ts.framePosition, ts.nanoTime / 1e9) else System.nanoTime() / 1e9 - n.toDouble() / RATE
                    }
                    o.write(buf, n)
                } catch (e: Exception) {
                    android.util.Log.w("Bombocut", "voiceover: writing stopped", e)
                    main.post { onBroken?.invoke() }; break
                }
            }
            read += n
        }
        runCatching { out?.finish() }
    }

    /** Stops the mic and closes the file. Null when nothing was recorded. */
    fun finish(): Take? {
        running = false
        runCatching { mic?.stop() }
        thread?.join(3000); thread = null
        mic?.release(); mic = null
        val o = out; val heard = firstHeard
        if (o == null || heard == null || o.frames == 0L || !file.exists()) { file.delete(); return null }
        // the encoder's own lead-in is in the file, too: its first sample is that much older
        return Take(file, (o.frames + o.lead).toDouble() / RATE, heard - o.lead.toDouble() / RATE)
    }

    /** Stops and throws the recording away. */
    fun cancel() { finish(); file.delete() }

    companion object {
        const val PREFIX = "voiceover-"
        const val RATE = 48_000
        private const val STEP = 1024

        /** When frame `frame` was heard, from one reading of the mic's clock (`at` seconds at `position`). */
        fun heardAt(frame: Long, position: Long, at: Double): Double = at + (frame - position).toDouble() / RATE

        /** RMS as 0...1 on a dB scale (-50 dB = 0), for the live waveform. */
        fun level(s: ShortArray, n: Int): Float {
            if (n <= 0) return 0f
            var sum = 0.0
            for (i in 0 until n) { val v = s[i] / 32768.0; sum += v * v }
            val db = 20 * log10(max(sqrt(sum / n), 1e-6))
            return max(0.0, min(1.0, (db + 50) / 50)).toFloat()
        }

        /** Headphones or a Bluetooth / USB output: the video's sound can play without leaking into the mic. */
        fun headphones(context: Context): Boolean {
            val out = setOf(AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET, AudioDeviceInfo.TYPE_BLUETOOTH_A2DP,
                            AudioDeviceInfo.TYPE_BLUETOOTH_SCO, AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_USB_DEVICE, 26 /* BLE headset */, 27 /* BLE speaker */)
            return (context.getSystemService(Context.AUDIO_SERVICE) as AudioManager).getDevices(AudioManager.GET_DEVICES_OUTPUTS).any { it.type in out }
        }
    }
}

/** Mono 16-bit sound written as AAC into an .m4a as it comes. */
class AacFile(file: File, private val rate: Int) {
    private val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC).apply {
        configure(MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, 1).apply {
            setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384)
        }, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        start()
    }
    private val muxer = MediaMuxer(file.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
    private val info = MediaCodec.BufferInfo()
    private var track = -1
    var frames = 0L; private set
    /** Silent frames the encoder puts before the sound (measured on Android's own encoder: two packets). */
    val lead = 2048

    fun write(s: ShortArray, n: Int) {
        var at = 0
        while (at < n) {
            val i = codec.dequeueInputBuffer(10_000)
            if (i >= 0) {
                val b = codec.getInputBuffer(i)!!.order(ByteOrder.nativeOrder())
                val k = min(n - at, b.capacity() / 2)
                b.clear(); b.asShortBuffer().put(s, at, k)
                codec.queueInputBuffer(i, 0, k * 2, frames * 1_000_000 / rate, 0)
                at += k; frames += k
            }
            drain(false)
        }
    }

    private fun drain(all: Boolean) {
        while (true) {
            val o = codec.dequeueOutputBuffer(info, if (all) 10_000 else 0)
            if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                track = muxer.addTrack(codec.outputFormat); muxer.start()
            } else if (o >= 0) {
                if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0 && info.size > 0 && track >= 0)
                    muxer.writeSampleData(track, codec.getOutputBuffer(o)!!, info)
                codec.releaseOutputBuffer(o, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            } else if (!all) return
        }
    }

    fun finish() {
        try {
            var i = -1
            while (i < 0) { i = codec.dequeueInputBuffer(10_000); if (i < 0) drain(false) }
            codec.queueInputBuffer(i, 0, 0, frames * 1_000_000 / rate, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            drain(true)
            if (track >= 0) muxer.stop()
        } finally { runCatching { codec.stop() }; codec.release(); muxer.release() }
    }
}

/** Where a take goes on the timeline (pure math, tested; iOS VoiceoverTiming). */
object VoiceoverTiming {
    data class Spot(val start: Double, val inPoint: Double, val duration: Double)

    /** `firstTimeline`: the timeline time of the take's first sample. `from`: where the picture started playing. The
     *  pre-roll before `from` is skipped with the in point; nothing reaches past the video's end. */
    fun place(firstTimeline: Double, from: Double, takeLength: Double, projectDuration: Double): Spot? {
        val start = max(0.0, max(from, firstTimeline))
        val inPoint = max(0.0, start - firstTimeline)
        val duration = min(takeLength - inPoint, projectDuration - start)
        return if (duration < 0.3) null else Spot(start, inPoint, duration)
    }

    /** The player's clock at one moment: `item` timeline seconds at `clock` (System.nanoTime, seconds). */
    data class Anchor(val item: Double, val clock: Double, val rate: Double = 1.0)

    /** The timeline time at clock time `heard`, from one reading of the player's clock. */
    fun timeline(heard: Double, a: Anchor): Double = a.item + (heard - a.clock) * a.rate
}
