// Ported from Bombocut/Helper/HelperSandbox.swift (HelperPractice): the clips and the beat of Bombo's practice project.
package cz.krechler.bombocut.helper

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.LinearGradient
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Shader
import android.graphics.Typeface
import android.media.Image
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMuxer
import cz.krechler.bombocut.app.AppLanguage
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Media
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.withContext
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

/** Bombo's practice material: a few short clips and a beat, made on the phone the first time (no real footage,
 *  nothing downloaded), kept in the media folder under their own names (`ProjectStore.cleanupMedia` leaves them). */
object HelperPractice {
    const val prefix = "bombo-practice-"
    /** Bumped when the clips change, so old ones are made again (the same number as on iOS). */
    const val version = 3
    private const val clipLength = 4.0
    private const val fps = 24
    const val songLength = 12.0
    private const val w = 720
    private const val h = 1280

    private val clipColors = listOf(
        Color.rgb(33, 92, 158) to Color.rgb(13, 41, 82),
        Color.rgb(140, 56, 158) to Color.rgb(61, 18, 77),
        Color.rgb(217, 110, 41) to Color.rgb(107, 38, 13),
    )

    fun clipName(n: Int) = "${prefix}v$version-clip${n + 1}.mp4"
    val songName get() = "${prefix}v$version-beat.wav"
    /** The first clip with Bombo speaking over it (in the app's language), for the captions guide. */
    fun talkName(lang: String) = "${prefix}v$version-clip1-talk-$lang.mp4"

    /** What Bombo says in the first clip, so making captions has something to write (Krystof 2026-12-16).
     *  Spoken by the phone's own voice, nothing recorded. */
    fun line(lang: String) = if (lang == "cs") "Ahoj, já jsem Bombo. Pojďme spolu udělat titulky!" else "Hi, I'm Bombo. Let's make some captions together!"

    private val one = Mutex()

    /** Makes what isn't there yet: the clips, the beat, the first clip with Bombo's voice. Started as the list of guides
     *  opens, so a guide doesn't wait for it. The names of the clips and the song. */
    suspend fun prepare(): Pair<List<String>, String?> = one.withLock {
        withContext(Dispatchers.Default) {
            Paths.ensure()
            // clips of an older version go (made again in the new look)
            val lang = AppLanguage.current
            val current = clipColors.indices.map(::clipName) + songName + clipColors.indices.map { talkName("en") } + talkName("cs")
            Paths.media.listFiles()?.forEach { if (it.name.startsWith(prefix) && it.name !in current) it.delete() }
            val clips = clipColors.indices.mapNotNull { n -> clipName(n).takeIf { made(it) { f -> clip(n, f) } } }.toMutableList()
            // Bombo speaks over the first clip; without an offline voice on this phone the clip stays silent
            if (clips.isNotEmpty() && made(talkName(lang)) { f -> talk(Paths.mediaFile(clips[0]), lang, f) }) clips[0] = talkName(lang)
            clips to songName.takeIf { made(it) { f -> f.writeBytes(wav(beat(), 44_100)); true } }
        }
    }

    /** The file is there, or `make` made it (first under another name: a half-made one never stays). */
    private suspend fun made(name: String, make: suspend (File) -> Boolean): Boolean {
        val f = Paths.mediaFile(name)
        if (f.length() > 0) return true
        val tmp = File(Paths.media, "$prefix.tmp")
        return try { make(tmp) && tmp.renameTo(f) } catch (e: Exception) {
            android.util.Log.w("Bombocut", "practice $name failed", e); false
        } finally { tmp.delete() }
    }

    /** The practice project: three clips and a beat under them, 9:16. Made fresh every time (only in memory). */
    suspend fun project(): Project {
        val (clips, song) = prepare()
        val made = withContext(Dispatchers.IO) { clips.mapNotNull { Media.videoClip(Paths.mediaFile(it))?.first?.copy(fill = true) } }
        return project(made, song)
    }

    /** The project out of these clips and this song. */
    fun project(clips: List<Clip>, song: String?): Project {
        val p = Project(name = loc("Bombo's practice"), canvas = cz.krechler.bombocut.model.Canvas(9.0, 16.0), clips = clips)
        if (song == null) return p
        val len = if (p.duration > 0) min(songLength, p.duration) else songLength
        return p.copy(audio = listOf(AudioItem(file = song, name = loc("Bombo beat"), sourceDuration = songLength, start = 0.0, duration = len)))
    }

    // MARK: The clips

    /** One practice clip: a colored background, the clip's number and a ball bouncing across, 4 s at 24 fps. */
    private fun clip(n: Int, out: File): Boolean {
        val frames = (clipLength * fps).toInt()
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
        val muxer = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        var track = -1
        try {
            codec.configure(MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
                setInteger(MediaFormat.KEY_BIT_RATE, 2_500_000)
                setInteger(MediaFormat.KEY_FRAME_RATE, fps)
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            }, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            val bmp = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            val px = IntArray(w * h)
            run(codec, muxer, { track = it }, { track }) { f ->
                if (f >= frames) null else {
                    drawFrame(canvas, f.toDouble() / fps, n)
                    bmp.getPixels(px, 0, w, 0, 0, w, h)
                    Feed(f * 1_000_000L / fps) { i -> yuv(px, codec.getInputImage(i)!!); w * h * 3 / 2 }
                }
            }
            bmp.recycle()
            return track >= 0
        } finally {
            runCatching { codec.stop() }; codec.release()
            if (track >= 0) runCatching { muxer.stop() }
            muxer.release()
        }
    }

    /** One input for a codec: its time and what fills buffer `i` (gives the size). */
    private class Feed(val us: Long, val fill: (Int) -> Int)

    /** Feeds a codec until `next` has nothing more, and writes what comes out as the muxer's only track. */
    private fun run(codec: MediaCodec, muxer: MediaMuxer, started: (Int) -> Unit, track: () -> Int, next: (Int) -> Feed?) =
        pump(codec, { fmt -> started(muxer.addTrack(fmt)); muxer.start() }, { buf, info -> muxer.writeSampleData(track(), buf, info) }, next)

    private fun pump(codec: MediaCodec, format: (MediaFormat) -> Unit, sample: (ByteBuffer, MediaCodec.BufferInfo) -> Unit, next: (Int) -> Feed?) {
        val info = MediaCodec.BufferInfo()
        var n = 0
        var last = 0L
        var fed = false
        while (true) {
            if (!fed) {
                val i = codec.dequeueInputBuffer(5_000)
                if (i >= 0) {
                    val f = next(n++)
                    if (f == null) { codec.queueInputBuffer(i, 0, 0, last, MediaCodec.BUFFER_FLAG_END_OF_STREAM); fed = true }
                    else { last = f.us; codec.queueInputBuffer(i, 0, f.fill(i), f.us, 0) }
                }
            }
            while (true) {
                val o = codec.dequeueOutputBuffer(info, if (fed) 10_000 else 0)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) { format(codec.outputFormat); continue }
                if (o < 0) break
                val buf = codec.getOutputBuffer(o)!!
                if (info.size > 0 && info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG == 0) {
                    buf.position(info.offset); buf.limit(info.offset + info.size)
                    sample(buf, info)
                }
                codec.releaseOutputBuffer(o, false)
                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
            }
        }
    }

    /** ARGB pixels into the encoder's YUV 4:2:0 picture (any plane layout), BT.601, a row at a time. */
    private fun yuv(px: IntArray, img: Image) {
        val (yP, uP, vP) = img.planes.let { Triple(it[0], it[1], it[2]) }
        val row = ByteArray(w)
        for (y in 0 until h) {
            val at = y * w
            for (x in 0 until w) {
                val c = px[at + x]
                row[x] = (((66 * (c shr 16 and 0xff) + 129 * (c shr 8 and 0xff) + 25 * (c and 0xff) + 128) shr 8) + 16).toByte()
            }
            if (yP.pixelStride == 1) { yP.buffer.position(y * yP.rowStride); yP.buffer.put(row) }
            else for (x in 0 until w) yP.buffer.put(y * yP.rowStride + x * yP.pixelStride, row[x])
        }
        val ub = uP.buffer; val vb = vP.buffer
        for (y in 0 until h / 2) for (x in 0 until w / 2) {
            val c = px[y * 2 * w + x * 2]
            val r = c shr 16 and 0xff; val g = c shr 8 and 0xff; val b = c and 0xff
            ub.put(y * uP.rowStride + x * uP.pixelStride, (((-38 * r - 74 * g + 112 * b + 128) shr 8) + 128).toByte())
            vb.put(y * vP.rowStride + x * vP.pixelStride, (((112 * r - 94 * g - 18 * b + 128) shr 8) + 128).toByte())
        }
    }

    private val paint = Paint(Paint.ANTI_ALIAS_FLAG)
    private val black = Typeface.create("sans-serif-black", Typeface.NORMAL)

    private fun drawFrame(c: Canvas, t: Double, n: Int) {
        val k = w / 360f
        val (top, bottom) = clipColors[n]
        paint.shader = LinearGradient(0f, 0f, 0f, h.toFloat(), top, bottom, Shader.TileMode.CLAMP)
        c.drawRect(0f, 0f, w.toFloat(), h.toFloat(), paint)
        paint.shader = null
        fun white(a: Double) { paint.color = Color.argb((a * 255).toInt(), 255, 255, 255) }
        // soft stripes sliding by, so the picture moves
        white(0.06)
        var y = -80 * k + (t * 40 * k).toFloat() % (80 * k)
        while (y < h) { c.drawRect(0f, y, w.toFloat(), y + 40 * k, paint); y += 80 * k }
        // the big number
        paint.typeface = black
        white(0.9)
        paint.textSize = 120 * k
        c.drawText("${n + 1}", 26 * k, 30 * k + 112 * k, paint)
        // a white ball bounces across (not Bombo: he's the one pointing at things)
        val r = 40 * k
        val x = r + 20 * k + (w - 2 * r - 40 * k) * (0.5 + 0.5 * sin(t * 1.3 + n + 1)).toFloat()
        val bounce = (abs(sin(t * 3.4)) * 150 * k).toFloat()
        val floor = h * 0.74f
        val squash = if (bounce < 12 * k) (12 * k - bounce) / (12 * k) * 0.2f else 0f
        paint.color = Color.argb(64, 0, 0, 0)
        val shadow = 0.6f + 0.4f * (1 - bounce / (150 * k))
        c.drawOval(RectF(x - r * shadow, floor - 5 * k, x + r * shadow, floor + 5 * k), paint)
        white(0.92)
        c.drawOval(RectF(x - r * (1 + squash), floor - 2 * r * (1 - squash) - bounce, x + r * (1 + squash), floor - bounce), paint)
        // a caption-like line so the picture reads as "a video"
        white(0.7)
        paint.textSize = 26 * k
        c.drawText("CLIP ${n + 1}", 28 * k, h - 80 * k + 25 * k, paint)
    }

    // MARK: Bombo's voice

    /** The first clip again, with Bombo's line spoken over it by the phone's built-in offline voice. */
    private suspend fun talk(clip: File, lang: String, out: File): Boolean {
        val spoken = File(Paths.media, "$prefix.speech")
        try {
            if (!HelperVoice.write(line(lang), lang, spoken)) return false
            val (rate, said) = pcm(spoken.readBytes()) ?: return false
            // a short breath before he speaks; a little shorter than the clip, so the sound never makes it longer
            val all = ShortArray(((clipLength - 0.2) * rate).toInt())
            val start = (0.3 * rate).toInt()
            said.copyInto(all, start, 0, min(said.size, all.size - start))
            return addSound(clip, all, rate, out)
        } finally { spoken.delete() }
    }

    /** The samples of a 16-bit WAV (its first channel) and their rate. */
    fun pcm(bytes: ByteArray): Pair<Int, ShortArray>? {
        val b = ByteBuffer.wrap(bytes).order(ByteOrder.LITTLE_ENDIAN)
        if (bytes.size < 44 || String(bytes, 0, 4) != "RIFF") return null
        var at = 12; var rate = 0; var channels = 1; var bits = 16
        while (at + 8 <= bytes.size) {
            val name = String(bytes, at, 4)
            val size = b.getInt(at + 4).let { if (it < 0) bytes.size - at - 8 else it }
            if (name == "fmt ") { channels = b.getShort(at + 10).toInt(); rate = b.getInt(at + 12); bits = b.getShort(at + 22).toInt() }
            if (name == "data") {
                if (rate <= 0 || bits != 16 || channels < 1) return null
                val n = min(size, bytes.size - at - 8) / (2 * channels)
                return rate to ShortArray(n) { b.getShort(at + 8 + it * 2 * channels) }
            }
            at += 8 + size + (size and 1)
        }
        return null
    }

    /** The clip's picture as it is, with this sound (AAC). */
    private fun addSound(clip: File, sound: ShortArray, rate: Int, out: File): Boolean {
        val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_AUDIO_AAC)
        val samples = ArrayList<Pair<ByteArray, MediaCodec.BufferInfo>>()
        var format: MediaFormat? = null
        try {
            codec.configure(MediaFormat.createAudioFormat(MediaFormat.MIMETYPE_AUDIO_AAC, rate, 1).apply {
                setInteger(MediaFormat.KEY_AAC_PROFILE, MediaCodecInfo.CodecProfileLevel.AACObjectLC)
                setInteger(MediaFormat.KEY_BIT_RATE, 64_000)
            }, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            var at = 0
            pump(codec, { format = it }, { buf, info ->
                val b = ByteArray(info.size); buf.get(b)
                samples += b to MediaCodec.BufferInfo().apply { set(0, b.size, info.presentationTimeUs, info.flags) }
            }) {
                if (at >= sound.size) null else Feed(at * 1_000_000L / rate) { i ->
                    val buf = codec.getInputBuffer(i)!!.order(ByteOrder.nativeOrder())
                    buf.clear()
                    val n = min(buf.remaining() / 2, sound.size - at)
                    buf.asShortBuffer().put(sound, at, n)
                    at += n
                    n * 2
                }
            }
        } finally { runCatching { codec.stop() }; codec.release() }
        val ex = MediaExtractor()
        val muxer = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
        try {
            ex.setDataSource(clip.path)
            ex.selectTrack(0)
            val video = muxer.addTrack(ex.getTrackFormat(0))
            val audio = muxer.addTrack(format ?: return false)
            muxer.start()
            val buf = ByteBuffer.allocateDirect(1 shl 20)
            val info = MediaCodec.BufferInfo()
            while (true) {
                val n = ex.readSampleData(buf, 0)
                if (n < 0) break
                info.set(0, n, ex.sampleTime, if (ex.sampleFlags and MediaExtractor.SAMPLE_FLAG_SYNC != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0)
                muxer.writeSampleData(video, buf, info)
                ex.advance()
            }
            for ((b, i) in samples) muxer.writeSampleData(audio, ByteBuffer.wrap(b), i)
            muxer.stop()
            return true
        } finally { ex.release(); muxer.release() }
    }

    // MARK: The beat

    /** A simple beat: a kick on every beat at 120 BPM, a hi-hat between, a little bass line. 12 s, mono. */
    fun beat(rate: Int = 44_100): ShortArray {
        val beat = 0.5
        val bass = doubleArrayOf(55.0, 55.0, 65.4, 49.0)
        var noise = 12345
        return ShortArray((songLength * rate).toInt()) { i ->
            val t = i.toDouble() / rate
            val inBeat = t % beat
            // kick: a falling sine with a fast decay
            var v = sin(2 * PI * (50 + 90 * exp(-inBeat * 30)) * inBeat) * exp(-inBeat * 9) * 0.8
            // hi-hat on the off beat
            noise = noise * 1_664_525 + 1_013_904_223
            v += noise.toDouble() / Int.MAX_VALUE * exp(-((t + beat / 2) % beat) * 60) * 0.18
            // bass, one note a bar
            v += sin(2 * PI * bass[(t / (beat * 4)).toInt() % bass.size] * t) * 0.16 * (0.6 + 0.4 * exp(-inBeat * 4))
            (max(-1.0, min(1.0, v * 0.8)) * 32767).toInt().toShort()
        }
    }

    /** Mono 16-bit samples as a WAV file. */
    fun wav(s: ShortArray, rate: Int): ByteArray = ByteBuffer.allocate(44 + s.size * 2).order(ByteOrder.LITTLE_ENDIAN).apply {
        put("RIFF".toByteArray()); putInt(36 + s.size * 2); put("WAVEfmt ".toByteArray())
        putInt(16); putShort(1); putShort(1); putInt(rate); putInt(rate * 2); putShort(2); putShort(16)
        put("data".toByteArray()); putInt(s.size * 2)
        for (v in s) putShort(v)
    }.array()
}
