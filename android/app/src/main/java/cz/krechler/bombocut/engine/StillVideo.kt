// Ported from Bombocut/Engine/StillVideo.swift (iOS b0b0c78): a picture as a video file, so it plays like any clip
// (Freeze, pictures as clips). 30 frames a second for 30 s, H.264; a clip uses the first 2 s and can stretch.
// Made with Media3 Transformer from the picture instead of AVAssetWriter.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID
import kotlin.coroutines.resume

object StillVideo {
    const val defaultDuration = 2.0
    /** How long the file is (the clip can be stretched up to this). */
    const val length = 30.0   // iOS: 60 s at 1 fps; here 30 fps, so half the room keeps the making quick
    private const val maxSide = 3840

    /** A still video holding `image`, in Media/ (null when it could not be made). */
    suspend fun make(context: Context, image: Bitmap): File? {
        val k = minOf(1f, maxSide.toFloat() / maxOf(image.width, image.height))
        val w = maxOf(2, Math.round(image.width * k / 2) * 2)
        val h = maxOf(2, Math.round(image.height * k / 2) * 2)
        val png = File(context.cacheDir, "still-" + UUID.randomUUID() + ".png")
        withContext(Dispatchers.IO) {
            val scaled = if (w != image.width || h != image.height) Bitmap.createScaledBitmap(image, w, h, true) else image
            png.outputStream().use { scaled.compress(Bitmap.CompressFormat.PNG, 100, it) }
        }
        Paths.ensure()
        val out = Paths.mediaFile("still-" + UUID.randomUUID().toString().uppercase() + ".mp4")
        val ok = withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { cont ->
                val item = MediaItem.Builder().setUri(android.net.Uri.fromFile(png)).setImageDurationMs((length * 1000).toLong()).build()
                // 30 frames a second: Media3 composes at the inputs' own rate, so a 1 fps still (iOS's choice) made
                // transitions, texts and keyframes over a picture move once a second in the export
                val edited = EditedMediaItem.Builder(item).setFrameRate(30).build()
                val t = Transformer.Builder(context).setVideoMimeType(MimeTypes.VIDEO_H264)
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, exportResult: ExportResult) { if (cont.isActive) cont.resume(true) }
                        override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                            android.util.Log.w("Bombocut", "still video failed", exportException)
                            if (cont.isActive) cont.resume(false)
                        }
                    }).build()
                // with a silent sound track: a picture between clips with sound in one sequence (a transition's roll)
                // otherwise stopped the export ("Muxer error")
                val seq = androidx.media3.transformer.EditedMediaItemSequence.Builder(edited).experimentalSetForceAudioTrack(true).build()
                t.start(Composition.Builder(seq).build(), out.path)
                cont.invokeOnCancellation { t.cancel() }
            }
        }
        png.delete()
        if (!ok) { out.delete(); return null }
        return out
    }

    /** A clip for a still video: 2 s long (Settings > Defaults), the rest of the minute there to stretch into. */
    fun clip(file: File, w: Int, h: Int, duration: Double? = null): Clip = Clip(
        mediaFile = file.name, sourceDuration = length,
        outPoint = minOf(length, maxOf(0.2, duration ?: Defaults.stillLength)),
        still = true, aspect = if (h > 0) w.toDouble() / h else null,
    )

    /** The frame of a video at source time `seconds`, the right way up. */
    fun frame(file: File, seconds: Double): Bitmap? = runCatching {
        val r = android.media.MediaMetadataRetriever()
        try {
            r.setDataSource(file.path)
            r.getFrameAtTime((seconds * 1_000_000).toLong(), android.media.MediaMetadataRetriever.OPTION_CLOSEST)
        } finally { r.release() }
    }.getOrNull()
}
