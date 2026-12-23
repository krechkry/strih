// Android twin of iOS Analyzer.readFrames: upright, downscaled gray frames of a video between two source times,
// about `rate` per second. The decoder's own luma plane is the gray picture (no color conversion), shrunk by area
// averaging and turned upright by the file's rotation. For motion analysis (stabilization, tracking).
package cz.krechler.bombocut.engine

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import cz.krechler.bombocut.model.GrayImage
import kotlinx.coroutines.ensureActive
import java.io.File
import kotlin.coroutines.coroutineContext

object FrameReader {
    /** Calls `frame` with (source seconds, gray frame) from t0 to t1. */
    suspend fun read(file: File, t0: Double, t1: Double, maxSide: Int, rate: Double, frame: suspend (Double, GrayImage) -> Unit) =
        decode(file, t0, t1, rate, { img, rot -> gray(img, maxSide, rot) }, frame)

    /** Calls `frame` with (source seconds, upright color frame) from t0 to t1 (for the subject mask models). */
    suspend fun readRgb(file: File, t0: Double, t1: Double, maxSide: Int, rate: Double, frame: suspend (Double, RgbImage) -> Unit) =
        decode(file, t0, t1, rate, { img, rot -> rgb(img, maxSide, rot) }, frame)

    /** Both at once: the gray frame (`maxSide`) and a small color one (`colorSide`) of the same picture (tracking a subject). */
    suspend fun readBoth(file: File, t0: Double, t1: Double, maxSide: Int, colorSide: Int, rate: Double, frame: suspend (Double, GrayImage, RgbImage?) -> Unit) =
        decode(file, t0, t1, rate, { img, rot -> gray(img, maxSide, rot)?.let { it to rgb(img, colorSide, rot) } }) { t, (g, c) -> frame(t, g, c) }

    private class Enough : Exception()

    /** The frame at (or right after) source time `t`, or the last one before it at the very end (custom mask). */
    suspend fun firstRgb(file: File, t: Double, maxSide: Int): RgbImage? {
        var got: RgbImage? = null
        for ((a, b) in listOf(maxOf(0.0, t - 0.001) to t + 0.2, maxOf(0.0, t - 0.3) to t + 0.2)) {
            try {
                readRgb(file, a, b, maxSide, 1000.0) { _, img -> got = img; throw Enough() }
            } catch (e: Enough) { }
            got?.let { return it }
        }
        return null
    }

    private suspend fun <T> decode(file: File, t0: Double, t1: Double, rate: Double, convert: (android.media.Image, Int) -> T?,
                                   frame: suspend (Double, T) -> Unit) {
        val rotation = MediaMetadataRetriever().run {
            try { setDataSource(file.path); extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0 }
            finally { release() }
        }
        val ex = MediaExtractor()
        ex.setDataSource(file.path)
        val track = (0 until ex.trackCount).firstOrNull { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true }
            ?: run { ex.release(); throw IllegalStateException("No video in this clip.") }
        ex.selectTrack(track)
        val fmt = ex.getTrackFormat(track)
        val codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
        fmt.setInteger(MediaFormat.KEY_COLOR_FORMAT, android.media.MediaCodecInfo.CodecCapabilities.COLOR_FormatYUV420Flexible)
        codec.configure(fmt, null, null, 0)
        codec.start()
        try {
            ex.seekTo((t0 * 1_000_000).toLong(), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var next = t0
            while (true) {
                coroutineContext.ensureActive()
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(5_000)
                    if (i >= 0) {
                        val buf = codec.getInputBuffer(i)!!
                        val n = ex.readSampleData(buf, 0)
                        if (n < 0 || ex.sampleTime > (t1 + 0.2) * 1_000_000) {
                            codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 5_000)
                if (o < 0) continue
                val end = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                val t = info.presentationTimeUs / 1_000_000.0
                if (info.size > 0 && t + 1e-4 >= next && t <= t1 + 1e-4) {
                    val img = codec.getOutputImage(o)
                    val g = img?.let { convert(it, rotation) }
                    img?.close()
                    codec.releaseOutputBuffer(o, false)
                    if (g != null) { next = t + 1 / rate; frame(t, g) }
                } else codec.releaseOutputBuffer(o, false)
                if (end || t > t1 + 1e-4) break
            }
        } finally {
            codec.stop(); codec.release(); ex.release()
        }
    }

    /** The luma plane of a decoded frame, area-averaged down to `maxSide` and turned upright. */
    private fun gray(img: android.media.Image, maxSide: Int, rotation: Int): GrayImage? {
        val plane = img.planes.firstOrNull() ?: return null
        val crop = img.cropRect
        val sw = crop.width(); val sh = crop.height()
        if (sw <= 16 || sh <= 16) return null
        val buf = plane.buffer
        val rs = plane.rowStride; val ps = plane.pixelStride
        val s = minOf(1.0, maxSide.toDouble() / maxOf(sw, sh))
        val w = maxOf(1, Math.round(sw * s).toInt()); val h = maxOf(1, Math.round(sh * s).toInt())
        val out = FloatArray(w * h)
        val row = ByteArray(rs)
        val sum = FloatArray(w); val cnt = IntArray(w)
        var oy = 0
        var acc = FloatArray(w); var accN = IntArray(w)
        for (y in 0 until sh) {
            buf.position((crop.top + y) * rs)
            buf.get(row, 0, minOf(rs, buf.remaining()))
            java.util.Arrays.fill(sum, 0f); java.util.Arrays.fill(cnt, 0)
            for (x in 0 until sw) {
                val ox = minOf(w - 1, (x * w) / sw)
                sum[ox] += (row[(crop.left + x) * ps].toInt() and 0xFF).toFloat()
                cnt[ox]++
            }
            for (x in 0 until w) { acc[x] += sum[x]; accN[x] += cnt[x] }
            val target = minOf(h - 1, ((y + 1) * h) / sh)
            if (target != oy || y == sh - 1) {
                for (x in 0 until w) out[oy * w + x] = if (accN[x] > 0) acc[x] / accN[x] else 0f
                acc = FloatArray(w); accN = IntArray(w)
                oy = target
            }
        }
        return rotate(GrayImage(w, h, out), rotation)
    }

    /**
     * A decoded frame in color, sampled down to `maxSide` (nearest of each block's center, plenty for a soft mask)
     * and turned upright. YUV to RGB with BT.709 (video range), the usual for phone footage.
     */
    private fun rgb(img: android.media.Image, maxSide: Int, rotation: Int): RgbImage? {
        val planes = img.planes
        if (planes.size < 3) return null
        val crop = img.cropRect
        val sw = crop.width(); val sh = crop.height()
        if (sw <= 16 || sh <= 16) return null
        val s = minOf(1.0, maxSide.toDouble() / maxOf(sw, sh))
        val w = maxOf(1, Math.round(sw * s).toInt()); val h = maxOf(1, Math.round(sh * s).toInt())
        val yb = planes[0].buffer; val ub = planes[1].buffer; val vb = planes[2].buffer
        val yrs = planes[0].rowStride; val yps = planes[0].pixelStride
        val urs = planes[1].rowStride; val ups = planes[1].pixelStride
        val vrs = planes[2].rowStride; val vps = planes[2].pixelStride
        val px = IntArray(w * h)
        for (y in 0 until h) {
            val sy = crop.top + minOf(sh - 1, ((y + 0.5) * sh / h).toInt())
            for (x in 0 until w) {
                val sx = crop.left + minOf(sw - 1, ((x + 0.5) * sw / w).toInt())
                val yy = (yb.get(sy * yrs + sx * yps).toInt() and 0xFF) - 16
                val u = (ub.get((sy / 2) * urs + (sx / 2) * ups).toInt() and 0xFF) - 128
                val v = (vb.get((sy / 2) * vrs + (sx / 2) * vps).toInt() and 0xFF) - 128
                val c = 1.164f * yy
                val r = (c + 1.793f * v).toInt().coerceIn(0, 255)
                val g = (c - 0.213f * u - 0.533f * v).toInt().coerceIn(0, 255)
                val b = (c + 2.112f * u).toInt().coerceIn(0, 255)
                px[y * w + x] = (r shl 16) or (g shl 8) or b
            }
        }
        return RgbImage(w, h, px).rotated(rotation)
    }

    /** Turns a frame clockwise by 90, 180 or 270 degrees (the file's display rotation). */
    fun rotate(g: GrayImage, degrees: Int): GrayImage {
        val r = ((degrees % 360) + 360) % 360
        if (r == 0) return g
        val w = g.w; val h = g.h
        return when (r) {
            90 -> GrayImage(h, w, FloatArray(w * h) { i -> val x = i % h; val y = i / h; g.px[(h - 1 - x) * w + y] })
            180 -> GrayImage(w, h, FloatArray(w * h) { i -> g.px[w * h - 1 - i] })
            else -> GrayImage(h, w, FloatArray(w * h) { i -> val x = i % h; val y = i / h; g.px[x * w + (w - 1 - y)] })
        }
    }
}

/** A small color picture, packed 0xRRGGBB per pixel, row by row from the top-left. */
class RgbImage(val w: Int, val h: Int, val px: IntArray) {
    /** Turned clockwise by 90, 180 or 270 degrees (the file's display rotation). */
    fun rotated(degrees: Int): RgbImage {
        val r = ((degrees % 360) + 360) % 360
        return when (r) {
            90 -> RgbImage(h, w, IntArray(w * h) { i -> val x = i % h; val y = i / h; px[(h - 1 - x) * w + y] })
            180 -> RgbImage(w, h, IntArray(w * h) { i -> px[w * h - 1 - i] })
            270 -> RgbImage(h, w, IntArray(w * h) { i -> val x = i % h; val y = i / h; px[x * w + (w - 1 - y)] })
            else -> this
        }
    }
}
