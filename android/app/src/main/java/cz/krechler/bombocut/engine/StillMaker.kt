// Ported from Bombocut/Engine/StillVideo.swift (iOS 1.3.2) on Media3: photos and freeze frames become short "still
// videos" in Media/, the picture held for a minute at one frame a second, exactly what iOS stores (so a project made
// here opens on an iPhone and the other way round). iOS draws the frames with AVAssetWriter; here Transformer encodes
// the picture as an image input. The picture itself stays in Paths.stills: the editor and the export play that
// (CompositionBuilder.stillItem) at the project's frame rate, the video is for iOS and the fallback.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.ColorSpace
import android.graphics.ImageDecoder
import android.media.MediaMetadataRetriever
import android.net.Uri
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.StillVideo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.resume

object StillMaker {
    /** A still video in Media/ (its file name) and the picture's size. */
    data class Made(val name: String, val width: Int, val height: Int)

    /** A still video from an image file (any orientation; turned upright). Null when it can't be opened. */
    suspend fun fromImage(context: Context, image: File): Made? {
        val bmp = withContext(Dispatchers.IO) { decodeUpright(image) } ?: return null
        return fromBitmap(context, bmp)
    }

    /** A still video holding `bmp` (already upright). */
    suspend fun fromBitmap(context: Context, bmp: Bitmap): Made? {
        Paths.ensure()
        val name = StillVideo.newName()
        val pic = StillVideo.picture(name) ?: File(context.cacheDir, "$name.jpg")
        val (w, h) = withContext(Dispatchers.IO) {
            val (w, h) = StillVideo.videoSize(bmp.width, bmp.height)
            val sized = if (w != bmp.width || h != bmp.height) Bitmap.createScaledBitmap(bmp, w, h, true) else bmp
            pic.parentFile?.mkdirs()
            pic.outputStream().use { sized.compress(Bitmap.CompressFormat.JPEG, 95, it) }
            w to h
        }
        val out = Paths.mediaFile(name)
        // one frame a second like iOS; an encoder that refuses that gets the usual 30
        val ok = encode(context, pic, out, w, h, fps = 1) || encode(context, pic, out, w, h, fps = 30)
        if (!ok) {
            out.delete(); pic.delete()
            return null
        }
        if (Paths.stills == null) pic.delete()
        return Made(name, w, h)
    }

    /** Transformer: the picture as an image input held for StillVideo.length seconds. Runs on the main thread. */
    private suspend fun encode(context: Context, picture: File, out: File, w: Int, h: Int, fps: Int): Boolean =
        withContext(Dispatchers.Main) {
            out.delete()
            val media = MediaItem.Builder()
                .setUri(Uri.fromFile(picture))
                .setMimeType(MimeTypes.IMAGE_JPEG)
                .setImageDurationMs((StillVideo.length * 1000).toLong())
                .build()
            val item = EditedMediaItem.Builder(media).setFrameRate(fps).build()
            // iOS: max(4 Mbit/s, 6 bits a pixel), a key frame every 5 s. Half the bits here: the frames are all the
            // same, and Android plays the picture itself (the video is what an iPhone plays)
            val encoders = DefaultEncoderFactory.Builder(context)
                .setRequestedVideoEncoderSettings(
                    VideoEncoderSettings.Builder()
                        .setBitrate(maxOf(4_000_000, w * h * 3))
                        .setiFrameIntervalSeconds(5f)
                        .build()
                )
                .build()
            suspendCancellableCoroutine { cont ->
                val t = Transformer.Builder(context)
                    .setVideoMimeType(if (maxOf(w, h) > 4096) MimeTypes.VIDEO_H265 else MimeTypes.VIDEO_H264)
                    .setEncoderFactory(encoders)
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                            if (cont.isActive) cont.resume(out.length() > 0)
                        }
                        override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                            android.util.Log.w("Bombocut", "still video at $fps fps failed", exportException)
                            if (cont.isActive) cont.resume(false)
                        }
                    })
                    .build()
                t.start(item, out.path)
                cont.invokeOnCancellation { t.cancel() }
            }
        }

    /** The picture right way up (ImageDecoder reads the EXIF turn), at most a little over 4K, in sRGB. */
    fun decodeUpright(file: File): Bitmap? = runCatching {
        ImageDecoder.decodeBitmap(ImageDecoder.createSource(file)) { decoder, info, _ ->
            decoder.allocator = ImageDecoder.ALLOCATOR_SOFTWARE
            decoder.setTargetColorSpace(ColorSpace.get(ColorSpace.Named.SRGB))
            var s = 1
            while (maxOf(info.size.width, info.size.height) / (s * 2) >= StillVideo.maxSide) s *= 2
            decoder.setTargetSampleSize(s)
        }
    }.onFailure { android.util.Log.w("Bombocut", "picture can't be opened", it) }.getOrNull()

    /** The frame of a video file at `seconds` exactly (upright), for Freeze frame. */
    suspend fun frame(file: File, seconds: Double): Bitmap? = withContext(Dispatchers.IO) {
        runCatching {
            val r = MediaMetadataRetriever()
            try {
                r.setDataSource(file.path)
                r.getFrameAtTime((seconds * 1_000_000).toLong(), MediaMetadataRetriever.OPTION_CLOSEST)
            } finally { r.release() }
        }.getOrNull()
    }

    /**
     * The picture of a still video (an iPhone's, or one whose cached picture was cleaned up): its first frame, saved
     * next to the others. Blocking: call it off the main thread. Null when the video can't be read.
     */
    fun ensurePicture(mediaFile: String): File? {
        val pic = StillVideo.picture(mediaFile) ?: return null
        if (pic.exists() && pic.length() > 0) return pic
        val video = Paths.mediaFile(mediaFile)
        if (!video.exists()) return null
        return runCatching {
            val r = MediaMetadataRetriever()
            val bmp: Bitmap = (try {
                r.setDataSource(video.path)
                r.getFrameAtTime(0, MediaMetadataRetriever.OPTION_CLOSEST_SYNC)
            } finally { r.release() }) ?: return null
            pic.parentFile?.mkdirs()
            val tmp = File(pic.path + ".tmp")
            tmp.outputStream().use { bmp.compress(Bitmap.CompressFormat.JPEG, 95, it) }
            tmp.renameTo(pic)
            pic
        }.getOrNull()
    }

    /** Every still clip of the project has its picture (before the editor opens it). Blocking. */
    fun preparePictures(project: Project) {
        fun walk(c: Clip) { if (c.still) ensurePicture(c.mediaFile); c.stack?.forEach(::walk) }
        project.clips.forEach(::walk)
    }
}
