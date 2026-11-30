// Port of Bombocut/Engine/Reverser.swift: plays a clip backwards. Media3 can't run video in reverse, so the used
// part of the clip is written out once as a new file, frame order flipped. Frames are read in short stretches from
// the end towards the start (MediaMetadataRetriever.getFramesAtIndex, only a few in memory at a time), drawn into
// the encoder's input surface and written with the picture's rotation. The reversed copy is silent (like iOS):
// a silent sound track, so the export handles it like any clip.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.media.MediaCodec
import android.media.MediaCodecInfo
import android.media.MediaFormat
import android.media.MediaMetadataRetriever
import android.media.MediaMuxer
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID
import kotlin.coroutines.coroutineContext
import kotlin.math.ceil
import kotlin.math.floor

object Reverser {
    class Failure : Exception() { override val message: String get() = loc("This clip couldn't be reversed.") }

    /** Writes [start, end) seconds of the video `file` backwards into a new file in Media. `progress` 0...1. */
    suspend fun reverse(file: File, start: Double, end: Double, progress: (Double) -> Unit): File = withContext(Dispatchers.Default) {
        val r = MediaMetadataRetriever()
        r.setDataSource(file.path)
        val out = File(Paths.mediaFile("reversed-" + UUID.randomUUID().toString().uppercase() + ".mp4").path)
        var muxer: MediaMuxer? = null
        var encoder: MediaCodec? = null
        var ok = false
        try {
            fun meta(k: Int) = r.extractMetadata(k)
            val frames = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toIntOrNull() ?: throw Failure()
            val durMs = meta(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDoubleOrNull() ?: throw Failure()
            val rawW = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: throw Failure()
            val rawH = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: throw Failure()
            val rotation = meta(MediaMetadataRetriever.METADATA_KEY_VIDEO_ROTATION)?.toIntOrNull() ?: 0
            if (frames <= 0 || durMs <= 0 || end - start <= 0.02) throw Failure()
            val fps = (frames / (durMs / 1000)).coerceIn(1.0, 240.0)
            val first = floor(start * fps).toInt().coerceIn(0, frames - 1)
            val last = (ceil(end * fps).toInt() - 1).coerceIn(first, frames - 1)
            val count = last - first + 1

            // the first stretch tells the frames' real size (and whether they come turned already)
            var w = 0; var h = 0
            val perFrame = rawW.toLong() * rawH * 4
            val chunk = (120_000_000L / maxOf(perFrame, 1L)).toInt().coerceIn(2, 30)
            var hi = last
            var written = 0
            val frameUs = 1_000_000.0 / fps
            var drain: Thread? = null
            var drainError: Throwable? = null
            val surfaceLock = Any()
            var inputSurface: android.view.Surface? = null

            while (hi >= first) {
                coroutineContext.ensureActive()
                val lo = maxOf(first, hi - chunk + 1)
                val bitmaps: List<Bitmap> = r.getFramesAtIndex(lo, hi - lo + 1) ?: throw Failure()
                if (encoder == null) {
                    val b0 = bitmaps.firstOrNull() ?: throw Failure()
                    w = b0.width and 1.inv(); h = b0.height and 1.inv()
                    // frames that come unturned get the rotation as a hint, like the original file
                    val hint = if (b0.width == rawW && b0.height == rawH) rotation else 0
                    val fmt = MediaFormat.createVideoFormat(MediaFormat.MIMETYPE_VIDEO_AVC, w, h).apply {
                        setInteger(MediaFormat.KEY_COLOR_FORMAT, MediaCodecInfo.CodecCapabilities.COLOR_FormatSurface)
                        setInteger(MediaFormat.KEY_BIT_RATE, maxOf(6_000_000, minOf(w * h * 6, 60_000_000)))
                        setFloat(MediaFormat.KEY_FRAME_RATE, fps.toFloat())
                        setInteger(MediaFormat.KEY_I_FRAME_INTERVAL, 1)
                    }
                    val enc = MediaCodec.createEncoderByType(MediaFormat.MIMETYPE_VIDEO_AVC)
                    enc.configure(fmt, null, null, MediaCodec.CONFIGURE_FLAG_ENCODE)
                    inputSurface = enc.createInputSurface()
                    enc.start()
                    encoder = enc
                    val mux = MediaMuxer(out.path, MediaMuxer.OutputFormat.MUXER_OUTPUT_MPEG_4)
                    mux.setOrientationHint(hint)
                    muxer = mux
                    // the encoder's output, written in the order it comes, timed frame by frame
                    drain = Thread {
                        try {
                            val info = MediaCodec.BufferInfo()
                            var track = -1
                            var n = 0L
                            var quiet: Silence? = null
                            while (true) {
                                val i = enc.dequeueOutputBuffer(info, 10_000)
                                if (i == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                                    track = mux.addTrack(enc.outputFormat)
                                    quiet = Silence.add(mux)
                                    mux.start()
                                    continue
                                }
                                if (i < 0) continue
                                val buf = enc.getOutputBuffer(i)!!
                                val config = info.flags and MediaCodec.BUFFER_FLAG_CODEC_CONFIG != 0
                                if (!config && info.size > 0 && track >= 0) {
                                    info.presentationTimeUs = (n * frameUs).toLong()
                                    n++
                                    buf.position(info.offset); buf.limit(info.offset + info.size)
                                    mux.writeSampleData(track, buf, info)
                                }
                                enc.releaseOutputBuffer(i, false)
                                if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                            }
                            // silence as long as the picture
                            quiet?.write(mux, (n * frameUs).toLong())
                        } catch (e: Throwable) { drainError = e }
                    }.also { it.start() }
                }
                // the last frame of the range shows first
                for (b in bitmaps.asReversed()) {
                    coroutineContext.ensureActive()
                    drainError?.let { throw it }
                    synchronized(surfaceLock) {
                        val s = inputSurface ?: throw Failure()
                        val c = s.lockHardwareCanvas()
                        try {
                            c.drawColor(android.graphics.Color.BLACK)
                            c.drawBitmap(b, null, android.graphics.Rect(0, 0, w, h), null)
                        } finally { s.unlockCanvasAndPost(c) }
                    }
                    b.recycle()
                    written++
                    progress(written.toDouble() / count)
                }
                hi = lo - 1
            }
            encoder?.signalEndOfInputStream()
            drain?.join(20_000)
            drainError?.let { throw it }
            ok = true
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Failure) {
            throw e
        } catch (e: Throwable) {
            android.util.Log.w("Bombocut", "reverse failed", e)
            throw Failure()
        } finally {
            runCatching { encoder?.stop() }
            runCatching { encoder?.release() }
            runCatching { muxer?.stop() }
            runCatching { muxer?.release() }
            runCatching { r.release() }
            if (!ok) out.delete()
        }
        out
    }

    /**
     * A silent sound track (the bundled filler clip's), so the reversed copy carries sound like other clips: Media3's
     * export stops on a row whose first clip has no sound when later ones have (SequenceAssetLoader).
     */
    private class Silence(val track: Int, val samples: List<Triple<java.nio.ByteBuffer, Long, Int>>, val length: Long) {
        fun write(mux: MediaMuxer, until: Long) {
            val info = MediaCodec.BufferInfo()
            var offset = 0L
            while (offset < until && length > 0) {
                for ((buf, pts, flags) in samples) {
                    val t = offset + pts
                    if (t >= until) return
                    buf.position(0)
                    info.set(0, buf.remaining(), t, flags)
                    mux.writeSampleData(track, buf, info)
                }
                offset += length
            }
        }

        companion object {
            fun add(mux: MediaMuxer): Silence? = runCatching {
                val f = Paths.filler ?: return null
                val x = android.media.MediaExtractor()
                try {
                    x.setDataSource(f.path)
                    val k = (0 until x.trackCount).first { x.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                    x.selectTrack(k)
                    val fmt = x.getTrackFormat(k)
                    val list = mutableListOf<Triple<java.nio.ByteBuffer, Long, Int>>()
                    val buf = java.nio.ByteBuffer.allocate(64 * 1024)
                    var last = 0L
                    while (true) {
                        buf.clear()
                        val size = x.readSampleData(buf, 0)
                        if (size < 0) break
                        val copy = java.nio.ByteBuffer.allocate(size)
                        buf.limit(size); copy.put(buf); copy.flip()
                        last = x.sampleTime
                        list.add(Triple(copy, last, if (x.sampleFlags and android.media.MediaExtractor.SAMPLE_FLAG_SYNC != 0) MediaCodec.BUFFER_FLAG_KEY_FRAME else 0))
                        x.advance()
                    }
                    if (list.isEmpty()) return null
                    // one AAC frame after the last one's start
                    val step = if (list.size > 1) list[1].second - list[0].second else 23_220L
                    Silence(mux.addTrack(fmt), list, last + step)
                } finally { x.release() }
            }.getOrNull()
        }
    }

    /** The video's length in seconds (Media.probe). */
    fun length(file: File): Double? = runCatching {
        val r = MediaMetadataRetriever()
        try { r.setDataSource(file.path); r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDouble()?.div(1000) }
        finally { r.release() }
    }.getOrNull()
}
