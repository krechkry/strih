// Ported from Bombocut/Engine/Reverser.swift (iOS b0b0c78): plays a clip backwards. Media3 can't run video in
// reverse, so the used part of the clip is written out once as a new file, frame order flipped. Frames come from
// MediaMetadataRetriever a few at a time from the end towards the start (upright already), and go through an
// H.264 encoder. The reversed copy is silent, like on iOS.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID
import kotlin.coroutines.coroutineContext

object Reverser {
    private const val chunk = 6

    /** Frames from `start` to `end` (source seconds) of the video, last first: which indexes, in that order. */
    fun order(frameCount: Int, fps: Double, start: Double, end: Double): List<Int> {
        val first = (start * fps).toInt().coerceIn(0, maxOf(0, frameCount - 1))
        val last = (Math.ceil(end * fps).toInt() - 1).coerceIn(first, maxOf(0, frameCount - 1))
        return (last downTo first).toList()
    }

    /** Writes [start, end) of `file` backwards into a new file in Media; null when it can't. `progress` 0..1. */
    suspend fun reverse(file: File, start: Double, end: Double, progress: (Double) -> Unit): File? = withContext(Dispatchers.Default) {
        val r = MediaMetadataRetriever()
        var out: File? = null
        var encoder: MediaCodec? = null
        var writer: MediaMuxer? = null
        try {
            r.setDataSource(file.path)
            val count = r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toIntOrNull() ?: return@withContext null
            val dur = (r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDoubleOrNull() ?: return@withContext null) / 1000
            if (count <= 0 || dur <= 0 || end - start <= 0.02) return@withContext null
            val fps = count / dur
            val frames = order(count, fps, start, end)
            val probe = r.getFrameAtIndex(frames.first()) ?: return@withContext null
            val w = probe.width / 2 * 2; val h = probe.height / 2 * 2
            probe.recycle()
            Paths.ensure()
            val dest = Paths.mediaFile("reversed-" + UUID.randomUUID().toString().uppercase() + ".mp4")
            out = dest
            val fmt = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
                setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
                setInteger(MediaFormat.KEY_BIT_RATE, maxOf(4_000_000, w * h * 6))
                setInteger(MediaFormat.KEY_FRAME_RATE, Math.round(fps).toInt().coerceAtLeast(1))
                setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
            }
            val codec = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
            encoder = codec
            codec.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
            codec.start()
            val muxer = MediaMuxer(dest.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
            writer = muxer
            var track = -1
            val info = MediaCodec.BufferInfo()
            val pixels = IntArray(w * h)
            fun drain(endOfStream: Boolean) {
                while (true) {
                    val o = codec.dequeueOutputBuffer(info, if (endOfStream) 10_000 else 0)
                    if (o == MediaCodec.INFO_TRY_AGAIN_LATER) { if (!endOfStream) return else continue }
                    if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) { track = muxer.addTrack(codec.outputFormat); muxer.start(); continue }
                    if (o < 0) continue
                    val buf = codec.getOutputBuffer(o)!!
                    if (info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0) info.size = 0
                    if (info.size > 0 && track >= 0) { buf.position(info.offset); buf.limit(info.offset + info.size); muxer.writeSampleData(track, buf, info) }
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) return
                }
            }
            var n = 0
            var k = 0
            while (k < frames.size) {
                coroutineContext.ensureActive()
                // a few frames forward from the lowest index of this stretch, then flipped
                val stretch = frames.subList(k, minOf(frames.size, k + chunk))
                val got = r.getFramesAtIndex(stretch.last(), stretch.size)
                for (bmp in got.asReversed()) {
                    val frame = if (bmp.width != w || bmp.height != h) Bitmap.createScaledBitmap(bmp, w, h, true) else bmp
                    frame.getPixels(pixels, 0, w, 0, 0, w, h)
                    if (frame !== bmp) frame.recycle()
                    bmp.recycle()
                    var i: Int
                    while (true) { i = codec.dequeueInputBuffer(10_000); if (i >= 0) break; drain(false) }
                    val img = codec.getInputImage(i)!!
                    writeYuv(pixels, w, h, img)
                    codec.queueInputBuffer(i, 0, w * h * 3 / 2, (n * 1_000_000.0 / fps).toLong(), 0)
                    n++
                    drain(false)
                }
                k += stretch.size
                progress(k.toDouble() / frames.size)
            }
            var i: Int
            while (true) { i = codec.dequeueInputBuffer(10_000); if (i >= 0) break; drain(false) }
            codec.queueInputBuffer(i, 0, 0, (n * 1_000_000.0 / fps).toLong(), MediaCodec.BUFFER_FLAG_END_OF_STREAM)
            drain(true)
            codec.stop(); codec.release(); encoder = null
            if (track >= 0) muxer.stop()
            muxer.release(); writer = null
            if (n == 0) { dest.delete(); return@withContext null }
            dest
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "reverse failed", e)
            out?.delete()
            null
        } finally {
            // (stopped halfway: the phone has only a few encoders)
            runCatching { encoder?.release() }
            runCatching { writer?.release() }
            r.release()
        }
    }

    /** ARGB pixels into the encoder's YUV 4:2:0 image (any plane layout), BT.601 limited range. */
    private fun writeYuv(px: IntArray, w: Int, h: Int, img: android.media.Image) {
        val (yP, uP, vP) = img.planes.let { Triple(it[0], it[1], it[2]) }
        val yb = yP.buffer; val ub = uP.buffer; val vb = vP.buffer
        for (y in 0 until h) {
            val row = y * yP.rowStride
            for (x in 0 until w) {
                val c = px[y * w + x]
                val r = (c shr 16) and 0xff; val g = (c shr 8) and 0xff; val b = c and 0xff
                yb.put(row + x * yP.pixelStride, (((66 * r + 129 * g + 25 * b + 128) shr 8) + 16).toByte())
            }
        }
        for (y in 0 until h / 2) for (x in 0 until w / 2) {
            val c = px[(y * 2) * w + x * 2]
            val r = (c shr 16) and 0xff; val g = (c shr 8) and 0xff; val b = c and 0xff
            ub.put(y * uP.rowStride + x * uP.pixelStride, (((-38 * r - 74 * g + 112 * b + 128) shr 8) + 128).toByte())
            vb.put(y * vP.rowStride + x * vP.pixelStride, (((112 * r - 94 * g - 18 * b + 128) shr 8) + 128).toByte())
        }
    }
}
