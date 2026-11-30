// Android twin of Analyzer.readFrames (Bombocut/Engine/Analyzer.swift): the frames of a video between two source
// times, upright and small, about `rate` a second. iOS draws each frame into a grey bitmap; here the decoder's own
// luma plane is the grey picture (no color conversion), shrunk by a box average and turned by the video's rotation.
// Everything stays on the phone.
package cz.krechler.bombocut.engine

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import cz.krechler.bombocut.model.GrayImage
import cz.krechler.bombocut.model.turned
import kotlinx.coroutines.ensureActive
import java.io.File
import kotlin.coroutines.coroutineContext

object FrameReader {
    /** Calls `frame` with (source seconds, grey picture) for frames in [t0, t1], at most `rate` a second. */
    suspend fun read(file: File, t0: Double, t1: Double, maxSide: Int, rate: Double, frame: suspend (Double, GrayImage) -> Unit) {
        val rotation = try {
            val r = MediaMetadataRetriever()
            try { r.setDataSource(file.path); r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0 }
            finally { r.release() }
        } catch (e: Exception) { 0 }
        val ex = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            ex.setDataSource(file.path)
            val track = (0 until ex.trackCount).firstOrNull {
                ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true
            } ?: throw IllegalStateException("no video")
            ex.selectTrack(track)
            val format = ex.getTrackFormat(track)
            val c = MediaCodec.createDecoderByType(format.getString(MediaFormat.KEY_MIME)!!)
            codec = c
            c.configure(format, null, null, 0)
            c.start()
            ex.seekTo((t0 * 1e6).toLong(), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val info = MediaCodec.BufferInfo()
            var inputDone = false
            var last = -1e9
            val step = 1.0 / maxOf(rate, 1.0) - 1e-3
            var luma = ByteArray(0)
            while (true) {
                coroutineContext.ensureActive()
                if (!inputDone) {
                    val i = c.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val buf = c.getInputBuffer(i)!!
                        val n = ex.readSampleData(buf, 0)
                        if (n < 0 || ex.sampleTime > (t1 + 0.1) * 1e6) {
                            c.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM)
                            inputDone = true
                        } else {
                            c.queueInputBuffer(i, 0, n, ex.sampleTime, 0)
                            ex.advance()
                        }
                    }
                }
                val o = c.dequeueOutputBuffer(info, 10_000)
                if (o < 0) continue
                val t = info.presentationTimeUs / 1e6
                val end = info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0
                if (t >= t0 - 1e-3 && t <= t1 + 1e-3 && t - last >= step && info.size > 0) {
                    val img = c.getOutputImage(o)
                    if (img != null) {
                        val plane = img.planes[0]
                        val w = img.cropRect.width(); val h = img.cropRect.height()
                        val stride = plane.rowStride
                        val px = plane.pixelStride
                        val b = plane.buffer
                        val left = img.cropRect.left; val top = img.cropRect.top
                        // tightly packed luma of the visible part
                        if (luma.size < w * h) luma = ByteArray(w * h)
                        for (y in 0 until h) {
                            val row = (y + top) * stride + left * px
                            if (px == 1) { b.position(row); b.get(luma, y * w, w) }
                            else for (x in 0 until w) luma[y * w + x] = b.get(row + x * px)
                        }
                        img.close()
                        c.releaseOutputBuffer(o, false)
                        val g = GrayImage.fromLuma(luma, w, h, w, maxSide)?.turned(rotation / 90)
                        if (g != null) { last = t; frame(t, g) }
                    } else c.releaseOutputBuffer(o, false)
                } else c.releaseOutputBuffer(o, false)
                if (end || t > t1 + 1e-3) break
            }
        } finally {
            try { codec?.stop() } catch (_: Exception) {}
            codec?.release()
            ex.release()
        }
    }
}
