// Ported from Bombocut/Engine/Proxies.swift: playback copies of heavy clips. A video bigger than 1080p, or with more than
// 8 bits per channel (Apple Log and other 10-bit footage), gets a light 1080p H.264 copy, made once in the background (one
// at a time) and kept in the cache. Only the editor's preview plays them; exports, masks and captions read the originals.
// Settings > Playback > Smooth playback (on by default) turns them off.
// Android differences: the copy of a log clip has 8 bits like any other (the iPhone keeps 10 for it, here the preview draws
// with 8 anyway); HDR clips (HLG, PQ) stay as they are, an 8-bit copy would show their colors differently from the other
// clips; ProRes has no decoder here; the copies have two key frames a second, so moving the playhead is quick.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.media.MediaCodecInfo
import android.media.MediaExtractor
import android.media.MediaFormat
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.effect.Presentation
import androidx.media3.transformer.Composition
import androidx.media3.transformer.DefaultEncoderFactory
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import androidx.media3.transformer.VideoEncoderSettings
import cz.krechler.bombocut.app.Exporting
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.DiskSpace
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID
import kotlin.coroutines.resume

object Proxies {
    const val settingKey = "smoothPlayback"
    var enabled: Boolean
        get() = Defaults.store.bool(settingKey) ?: true
        set(v) = Defaults.store.set(settingKey, v)

    /** Goes up when a new copy is ready (the editor builds its preview again to play it, once it isn't playing). */
    var made by mutableIntStateOf(0)
        private set
    /** While the preview plays no new copy is started (making one needs the video decoders too). */
    @Volatile var playing = false

    enum class Result { made, notNeeded, failed, stopped }

    private const val ending = ".proxy.mp4"
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main)
    private val queue = ArrayDeque<String>()
    /** Checked this session: light enough to play as they are, or no copy could be made. */
    private val done = mutableSetOf<String>()
    private var worker: Job? = null

    /** Where the copies live (set at start). */
    var folder: File? = null

    /** Start: copies of media files that are gone (their project was deleted) go too. */
    fun init(context: Context) { folder = File(context.cacheDir, "Proxies") }
    fun tidy() { folder?.listFiles()?.forEach { if (!Paths.mediaFile(it.name.removeSuffix(ending)).exists()) it.delete() } }

    private fun copy(file: String): File? = folder?.let { File(it, file + ending) }
    /** The copy the preview plays for this media file, when there is one (any thread). */
    fun ready(file: String): File? = if (!enabled) null else copy(file)?.takeIf { it.exists() }
    /** The file to play: the copy in the preview, always the original anywhere else. */
    fun file(media: String, preview: Boolean): File = (if (preview) ready(media) else null) ?: Paths.mediaFile(media)

    /** These media files are in the project: heavy ones without a copy get one, in this order. */
    fun want(context: Context, files: List<String>) {
        if (!enabled) return
        for (f in files) if (f !in done && f !in queue && ready(f) == null) queue.add(f)
        if (worker?.isActive == true || queue.isEmpty()) return
        val app = context.applicationContext
        worker = scope.launch {
            while (queue.isNotEmpty()) {
                while (playing || Exporting.on) delay(500)
                val f = queue.first()
                val r = make(app, f)
                if (r != Result.stopped) { queue.remove(f); if (r == Result.made) made++ else done += f }
            }
        }
    }

    /** One copy. Stops (to be made again later) when an export starts: that needs everything the phone has. */
    private suspend fun make(context: Context, file: String): Result {
        val src = Paths.mediaFile(file)
        val out = copy(file) ?: return Result.failed
        if (out.exists()) return Result.notNeeded
        val video = withContext(Dispatchers.IO) { read(src) } ?: return Result.notNeeded
        if (!heavy(video)) return Result.notNeeded
        val bitrate = bitrate(video.fps)
        val need = (video.seconds * (bitrate + 256_000) / 8).toLong() + 200_000_000
        if (DiskSpace.free(context.cacheDir)?.let { it < need } == true) return Result.failed
        val tmp = File(context.cacheDir, "proxy-" + UUID.randomUUID() + ".mp4")
        android.util.Log.i("Bombocut", "playback copy of $file: ${video.width} x ${video.height}, ${video.bits} bit")
        val run = scope.async { encode(context, src, tmp, minOf(1080, minOf(video.width, video.height)), bitrate, video) }
        while (run.isActive && !Exporting.on) delay(200)
        if (run.isActive) { run.cancel(); run.join(); tmp.delete(); return Result.stopped }
        // (the project may be gone by now)
        val ok = run.await() && src.exists() && withContext(Dispatchers.IO) { out.parentFile?.mkdirs(); tmp.renameTo(out) }
        if (!ok) { tmp.delete(); return Result.failed }
        return Result.made
    }

    private suspend fun encode(context: Context, src: File, out: File, shortSide: Int, bitrate: Int, video: Video): Boolean = suspendCancellableCoroutine { cont ->
        val item = EditedMediaItem.Builder(MediaItem.fromUri(Uri.fromFile(src))).setEffects(Effects(emptyList(), listOf(Presentation.createForShortSide(shortSide)))).build()
        val encoder = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate(bitrate).setiFrameIntervalSeconds(0.5f).build()).build()
        val t = Transformer.Builder(context).setVideoMimeType(MimeTypes.VIDEO_H264).setEncoderFactory(encoder)
            .addListener(object : Transformer.Listener {
                override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                    android.util.Log.i("Bombocut", "playback copy: ${exportResult.videoFrameCount} frames")
                    if (cont.isActive) cont.resume(whole(exportResult.videoFrameCount, video))
                }
                override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                    android.util.Log.w("Bombocut", "playback copy failed", exportException)
                    if (cont.isActive) cont.resume(false)
                }
            }).build()
        cont.invokeOnCancellation { t.cancel() }
        t.start(item, out.path)
    }

    // MARK: Which clips

    data class Video(val width: Int, val height: Int, val fps: Double, val seconds: Double, val bits: Int, val hdr: Boolean)

    /** Bigger than 1080p (long side over 2000 px), or more than 8 bits per channel; HDR plays as it is. */
    fun heavy(v: Video): Boolean = !v.hdr && (maxOf(v.width, v.height) > 2000 || v.bits > 8)

    /** A copy that lost frames on the way (some decoders do that) would play worse than the original. */
    fun whole(frames: Int, v: Video): Boolean = frames >= v.fps * v.seconds * 0.9

    /** 12 Mbps at 30 frames a second, more for faster footage. */
    fun bitrate(fps: Double): Int = (12_000_000 * (fps / 30).coerceIn(1.0, 2.0)).toInt()

    private val hdrProfiles = setOf(MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10, MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10HDR10Plus)

    /** 10-bit footage that doesn't say how it is to be shown counts as HDR (left alone), unless it is log (Apple Log, Sony
     *  S-Log3): that is a flat picture in plain colors. */
    fun read(file: File): Video? {
        val ex = MediaExtractor()
        return try {
            ex.setDataSource(file.path)
            val f = (0 until ex.trackCount).map { ex.getTrackFormat(it) }.firstOrNull { it.getString(MediaFormat.KEY_MIME)?.startsWith("video/") == true } ?: return null
            fun int(key: String) = if (f.containsKey(key)) runCatching { f.getInteger(key) }.getOrNull() else null
            val profile = int(MediaFormat.KEY_PROFILE)
            val mime = f.getString(MediaFormat.KEY_MIME)
            // (Android has no name for some camera formats, HEVC 4:2:2 for one: the file's own settings say it)
            val tenBit = (CameraVideo.read(file)?.bits ?: 8) > 8 || when (mime) {
                MimeTypes.VIDEO_H265 -> profile == MediaCodecInfo.CodecProfileLevel.HEVCProfileMain10 || profile in hdrProfiles
                MimeTypes.VIDEO_H264 -> profile == MediaCodecInfo.CodecProfileLevel.AVCProfileHigh10 || profile == MediaCodecInfo.CodecProfileLevel.AVCProfileHigh422
                MimeTypes.VIDEO_DOLBY_VISION -> true
                else -> false
            }
            val transfer = int(MediaFormat.KEY_COLOR_TRANSFER)
            val hdr = transfer == MediaFormat.COLOR_TRANSFER_HLG || transfer == MediaFormat.COLOR_TRANSFER_ST2084 || profile in hdrProfiles && mime == MimeTypes.VIDEO_H265 ||
                mime == MimeTypes.VIDEO_DOLBY_VISION || tenBit && transfer != MediaFormat.COLOR_TRANSFER_SDR_VIDEO && LogFootage.kind(file) == null
            Video(int(MediaFormat.KEY_WIDTH) ?: return null, int(MediaFormat.KEY_HEIGHT) ?: return null,
                  int(MediaFormat.KEY_FRAME_RATE)?.toDouble() ?: 24.0, (if (f.containsKey(MediaFormat.KEY_DURATION)) f.getLong(MediaFormat.KEY_DURATION) else 0L) / 1e6,
                  if (tenBit) 10 else 8, hdr)
        } catch (_: Exception) { null } finally { ex.release() }
    }
}
