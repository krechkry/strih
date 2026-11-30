// Ported in part from Bombocut/Engine/Exporter.swift (iOS ad3827a): the same Composition as the preview, encoded
// by Media3's Transformer, saved to the gallery (Movies/BOMBOCUT). Presets match iOS (Sheets.swift ExportPreset).
// Size, frame rate, codec and bitrate like iOS. Not yet: the end card, HDR, custom size, the green guy, export steps.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.ContentValues
import android.content.Context
import android.os.Environment
import android.provider.MediaStore
import androidx.media3.common.MimeTypes
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.ProgressHolder
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.File
import kotlin.coroutines.resume

data class ExportPreset(val id: String, val title: String, val shortSide: Int, val fps: Double, val mbps: Double) {
    val detail: String get() = (if (shortSide == 2160) "2160p" else "${shortSide}p") + " · " + cz.krechler.bombocut.app.Fmt.g(mbps) + " Mbps"

    companion object {
        val all = listOf(
            ExportPreset("fhd30", "Full HD · 30 fps", 1080, 30.0, 16.0),
            ExportPreset("fhd60", "Full HD · 60 fps", 1080, 60.0, 24.0),
            ExportPreset("uhd30", "4K · 30 fps", 2160, 30.0, 45.0),
            ExportPreset("uhd60", "4K · 60 fps", 2160, 60.0, 68.0),
        )
    }
}

object Exporter {
    sealed class Result {
        data class Saved(val file: File, val durationMs: Long) : Result()
        data class Failed(val message: String) : Result()
    }

    /** iOS Exporter.autoBitrate: enough bits per pixel for the frame rate (HEVC needs fewer). */
    fun autoBitrate(width: Int, height: Int, fps: Double, hevc: Boolean): Double {
        val bitsPerPixel = if (hevc) 0.09 else 0.15
        val mbps = width.toDouble() * height * fps * bitsPerPixel / 1_000_000
        return maxOf(0.2, Math.round(mbps * 10) / 10.0)
    }

    /** Renders the project to an .mp4 in the cache. `progress` gets 0...1. Runs on the main thread (Transformer's). */
    suspend fun render(context: Context, project: Project, preset: ExportPreset, hevc: Boolean = false,
                       progress: (Double) -> Unit): Result {
        val (w, h) = project.canvas.size(preset.shortSide)
        return render(context, project, w, h, preset.fps, preset.mbps, hevc, progress)
    }

    /** `w` x `h` at `fps`, `mbps` megabits a second, H.264 or HEVC. */
    suspend fun render(context: Context, project: Project, w: Int, h: Int, fps: Double, mbps: Double, hevc: Boolean,
                       progress: (Double) -> Unit): Result {
        // Speech: every cleaned sound the project plays is made first (iOS SpeechCleanup.prepare)
        SpeechCleanup.prepare(project)
        // Auto Mix's master stage: the finished mix measured first, then brought to the platform's loudness with
        // the peak limiter (iOS: gain = target - measured, clamped -20...+30 dB, ceiling -1.5 dBFS)
        val master = project.autoMix?.settings?.target?.lufs?.let { lufs ->
            AutoMixAnalyzer.mixLoudness(context, project)?.let { measured ->
                MasterProcessor((lufs - measured).coerceIn(-20.0, 30.0), -1.5)
            }
        }
        val comp = CompositionBuilder.build(project, w, h, fps, master = master) ?: return Result.Failed("Nothing to export")
        val out = File(context.cacheDir, "export-${System.currentTimeMillis()}.mp4")
        val encoders = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate((mbps * 1_000_000).toInt()).build())
            .build()
        val holder = ProgressHolder()
        return suspendCancellableCoroutine { cont ->
            lateinit var transformer: Transformer
            transformer = Transformer.Builder(context)
                .setVideoMimeType(if (hevc) MimeTypes.VIDEO_H265 else MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setEncoderFactory(encoders)
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                        if (cont.isActive) cont.resume(Result.Saved(out, exportResult.durationMs))
                    }
                    override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                        android.util.Log.e("Bombocut", "export failed ${exportException.errorCodeName}", exportException)
                        if (cont.isActive) cont.resume(Result.Failed(exportException.message ?: "Export failed"))
                    }
                })
                .build()
            transformer.start(comp, out.path)
            cont.invokeOnCancellation { transformer.cancel() }
            // progress, polled like iOS's timer
            val handler = android.os.Handler(android.os.Looper.getMainLooper())
            val poll = object : Runnable {
                override fun run() {
                    if (!cont.isActive) return
                    if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) progress(holder.progress / 100.0)
                    handler.postDelayed(this, 200)
                }
            }
            handler.post(poll)
        }
    }

    /** Copies a rendered video into the gallery (Movies/BOMBOCUT), then deletes the temporary file. */
    fun saveToGallery(context: Context, file: File, name: String): Boolean = saveToGalleryUri(context, file, name) != null

    /** The same, giving the video's address in the gallery (for the share sheet), or null when it failed. */
    fun saveToGalleryUri(context: Context, file: File, name: String): android.net.Uri? = runCatching {
        val values = ContentValues().apply {
            put(MediaStore.Video.Media.DISPLAY_NAME, "$name.mp4")
            put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
            put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/BOMBOCUT")
            put(MediaStore.Video.Media.IS_PENDING, 1)
        }
        val r = context.contentResolver
        val uri = r.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)!!
        r.openOutputStream(uri)!!.use { out -> file.inputStream().use { it.copyTo(out) } }
        values.clear(); values.put(MediaStore.Video.Media.IS_PENDING, 0)
        r.update(uri, values, null, null)
        file.delete()
        uri
    }.getOrNull()

    /** The share sheet for an exported video in the gallery. */
    fun share(context: Context, uri: android.net.Uri) {
        val send = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
            type = "video/mp4"
            putExtra(android.content.Intent.EXTRA_STREAM, uri)
            addFlags(android.content.Intent.FLAG_GRANT_READ_URI_PERMISSION)
        }
        context.startActivity(android.content.Intent.createChooser(send, null).addFlags(android.content.Intent.FLAG_ACTIVITY_NEW_TASK))
    }

    /** The first real video's short side and frame rate (iOS matchFirstClip; photos say nothing about frame rate). */
    fun firstClip(project: Project): Pair<Int, Double>? = runCatching {
        val c = project.clips.firstOrNull { !it.still } ?: return null
        val r = android.media.MediaMetadataRetriever()
        try {
            r.setDataSource(cz.krechler.bombocut.model.Paths.mediaFile(c.mediaFile).path)
            val w = r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: return null
            val h = r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: return null
            val frames = r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_VIDEO_FRAME_COUNT)?.toDoubleOrNull()
            val ms = r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDoubleOrNull()
            val fps = if (frames != null && ms != null && ms > 0) frames / (ms / 1000) else 30.0
            minOf(w, h) to fps
        } finally { r.release() }
    }.getOrNull()
}
