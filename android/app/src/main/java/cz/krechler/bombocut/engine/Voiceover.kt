// Ported from Bombocut/Engine/Voiceover.swift (iOS 1.4, AUD-02): the phone's mic recorded into an .m4a in the Media
// folder while the video plays (AAC 128 kbps mono, 48 kHz, `voiceover-<UUID>.m4a` like iOS).
// Sync: AudioRecord's timestamp tells when a frame was captured (System.nanoTime clock); the first written frame's
// capture time is compared with one reading of the player (position at a nanoTime), so the take knows the timeline
// time of its first sample. The mic starts a moment before the picture; that pre-roll becomes the sound's in point.
// Always the phone's own mic (iOS: built-in mic, whatever is connected).
package cz.krechler.bombocut.engine

import android.annotation.SuppressLint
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
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.VoiceoverTiming
import java.io.File
import java.nio.ByteOrder

class VoiceoverRecorder {
    /** `firstHeard`: System.nanoTime seconds at which the first written sample was heard by the mic. */
    class Take(val file: File, val duration: Double, val firstHeard: Double)

    class Failure(msg: String) : Exception(msg)

    val rate = 48_000
    val file: File
    /** Loudness of each buffer (0...1), on the recording thread. */
    var onLevel: ((Float) -> Unit)? = null
    /** The mic stopped by itself (taken by another app, a call). */
    var onBroken: (() -> Unit)? = null

    private var record: AudioRecord? = null
    private var thread: Thread? = null
    @Volatile private var running = false
    @Volatile private var armed = false
    private var codec: MediaCodec? = null
    private var muxer: MediaMuxer? = null
    private var track = -1
    private var muxing = false
    private var readFrames = 0L
    private var written = 0L
    private var firstFrame = -1L
    @Volatile private var firstHeard: Double? = null

    init {
        Paths.ensure()
        file = Paths.mediaFile("voiceover-" + java.util.UUID.randomUUID().toString().uppercase() + ".m4a")
    }

    /** Starts the mic (the RECORD_AUDIO permission must be granted). Nothing is written until `arm()`. */
    @SuppressLint("MissingPermission")
    fun start() {
        val min = AudioRecord.getMinBufferSize(rate, AudioFormat.CHANNEL_IN_MONO, AudioFormat.ENCODING_PCM_16BIT)
        if (min <= 0) throw Failure("no input")
        val r = AudioRecord.Builder()
            .setAudioSource(MediaRecorder.AudioSource.MIC)
            .setAudioFormat(AudioFormat.Builder().setSampleRate(rate).setChannelMask(AudioFormat.CHANNEL_IN_MONO)
                .setEncoding(AudioFormat.ENCODING_PCM_16BIT).build())
            .setBufferSizeInBytes(maxOf(min * 2, 8192))
            .build()
        if (r.state != AudioRecord.STATE_INITIALIZED) { r.release(); throw Failure("no input") }
        record = r
        val fmt = MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, 1).apply {
            setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
            setInteger(MediaFormat.KEY_BIT_RATE, 128_000)
            setInteger(MediaFormat.KEY_MAX_INPUT_SIZE, 16_384)
        }
        val c = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        c.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
        c.start()
        codec = c
        muxer = MediaMuxer(file.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        r.startRecording()
        if (r.recordingState != AudioRecord.RECORDSTATE_RECORDING) { cleanup(); throw Failure("mic busy") }
        running = true
        thread = Thread({ loop() }, "voiceover").also { it.start() }
    }

    /** From now on every buffer goes into the file. */
    fun arm() { armed = true }

    private fun loop() {
        val r = record ?: return
        val buf = ShortArray(1024)
        val ts = AudioTimestamp()
        while (running) {
            val n = r.read(buf, 0, buf.size)
            if (n < 0) { if (running) onBroken?.invoke(); break }
            if (n == 0) continue
            val startFrame = readFrames
            readFrames += n
            if (!armed) continue
            onLevel?.invoke(VoiceoverTiming.level(buf, n))
            if (firstFrame < 0) {
                firstFrame = startFrame
                // when that frame was captured: the record's timestamp, else (older phones) now minus this buffer
                firstHeard = if (r.getTimestamp(ts, AudioTimestamp.TIMEBASE_MONOTONIC) == AudioRecord.SUCCESS)
                    (ts.nanoTime + (startFrame - ts.framePosition) * 1_000_000_000L / rate) / 1e9
                else System.nanoTime() / 1e9 - n.toDouble() / rate
            }
            encode(buf, n, false)
        }
    }

    private fun encode(pcm: ShortArray, n: Int, end: Boolean) {
        val c = codec ?: return
        var offset = 0
        while (offset < n || end) {
            val i = c.dequeueInputBuffer(10_000)
            if (i >= 0) {
                val inBuf = c.getInputBuffer(i)!!.order(ByteOrder.nativeOrder())
                inBuf.clear()
                val k = minOf(n - offset, inBuf.remaining() / 2)
                for (j in 0 until k) inBuf.putShort(pcm[offset + j])
                val pts = written * 1_000_000L / rate
                written += k
                offset += k
                val last = end && offset >= n
                c.queueInputBuffer(i, 0, k * 2, pts, if (last) MediaCodec.BUFFER_FLAG_END_OF_STREAM else 0)
                if (last) { drain(true); return }
            }
            drain(false)
        }
    }

    private fun drain(toEnd: Boolean) {
        val c = codec ?: return
        val m = muxer ?: return
        val info = MediaCodec.BufferInfo()
        while (true) {
            val o = c.dequeueOutputBuffer(info, if (toEnd) 10_000 else 0)
            when {
                o == MediaCodec.INFO_TRY_AGAIN_LATER -> if (!toEnd) return
                o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED -> { track = m.addTrack(c.outputFormat); m.start(); muxing = true }
                o >= 0 -> {
                    val data = c.getOutputBuffer(o)!!
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                    if (info.size > 0 && muxing) { data.position(info.offset); data.limit(info.offset + info.size); m.writeSampleData(track, data, info) }
                    c.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                }
            }
        }
    }

    /** Stops the mic and closes the file. null when nothing was recorded. */
    fun finish(): Take? {
        running = false
        runCatching { record?.stop() }
        thread?.join(2000)
        val frames = written
        val heard = firstHeard
        if (frames > 0) runCatching { encode(ShortArray(0), 0, true) }
        runCatching { if (muxing) muxer?.stop() }
        cleanup()
        if (frames <= 0 || heard == null || !muxing) { file.delete(); return null }
        return Take(file, frames.toDouble() / rate, heard)
    }

    /** Stops and throws the recording away. */
    fun cancel() { finish(); file.delete() }

    private fun cleanup() {
        runCatching { record?.release() }; record = null
        runCatching { codec?.stop() }; runCatching { codec?.release() }; codec = null
        runCatching { muxer?.release() }; muxer = null
    }

    companion object {
        /** Headphones or a Bluetooth / USB output: the video's sound can play without leaking into the mic. */
        fun headphones(am: AudioManager): Boolean = am.getDevices(AudioManager.GET_DEVICES_OUTPUTS).any {
            it.type in setOf(AudioDeviceInfo.TYPE_WIRED_HEADPHONES, AudioDeviceInfo.TYPE_WIRED_HEADSET,
                             AudioDeviceInfo.TYPE_BLUETOOTH_A2DP, AudioDeviceInfo.TYPE_BLUETOOTH_SCO,
                             AudioDeviceInfo.TYPE_USB_HEADSET, AudioDeviceInfo.TYPE_BLE_HEADSET)
        }
    }
}
