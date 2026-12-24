// Ported in part from Bombocut/Engine/Exporter.swift (iOS ad3827a): the same Composition as the preview, encoded
// by Media3's Transformer, saved to the gallery (Movies/BOMBOCUT). Presets match iOS (Sheets.swift ExportPreset).
// Custom size, frame rate, bitrate and codec like iOS (ExportSettings), HDR export (HdrExport). What stops an export and
// what is said then: ExportGuard.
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
import cz.krechler.bombocut.model.footage
import cz.krechler.bombocut.model.DiskSpace
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.cutAfter
import cz.krechler.bombocut.model.blankBefore
import kotlinx.coroutines.suspendCancellableCoroutine
import java.io.File
import kotlin.coroutines.resume

data class ExportPreset(val id: String, val title: String, val shortSide: Int, val fps: Double, val mbps: Double) {
    companion object {
        val all = listOf(
            ExportPreset("fhd30", "Full HD · 30 fps", 1080, 30.0, 16.0),
            ExportPreset("fhd60", "Full HD · 60 fps", 1080, 60.0, 24.0),
            ExportPreset("uhd30", "4K · 30 fps", 2160, 30.0, 45.0),
            ExportPreset("uhd60", "4K · 60 fps", 2160, 60.0, 68.0),
        )
    }
}

/** What an export makes: pixel size, frame rate, bitrate and codec (iOS ExportSettings). */
data class ExportSettings(val width: Int, val height: Int, val fps: Double, val mbps: Double, val hevc: Boolean,
                          /** The BOMBOCUT end card after the last clip (iOS endCard). */
                          val endCard: Boolean = false,
                          /** HDR export: 10-bit HEVC, HDR footage keeps its highlights (iOS ExportSheet hdr). */
                          val hdr: Boolean = false,
                          /** Only this part of the timeline (iOS 1.5 08 In / Out); null: the whole video. */
                          val range: cz.krechler.bombocut.model.ExportRange? = null)

/** HDR export (iOS ExportSheet hdrGroup, Exporter hdr): 10-bit HEVC in HLG. HDR footage keeps its highlights, standard
 *  footage, pictures and texts sit in it at 75 % (plain white), like on iOS. Media3 can't do that on its own with
 *  transitions, layers or standard footage: Media3Hooks. A phone without an HDR encoder writes standard color (Media3
 *  falls back, the export page says so). Off, HDR footage is turned into standard color (iOS: iPhone HDR to Rec.709). */
object HdrExport {
    /** What Media3 does with HDR footage. */
    fun mode(hdr: Boolean): Int =
        if (hdr) Composition.HDR_MODE_KEEP_HDR else Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL
    /** HDR is always HEVC (H.264 has no 10-bit HDR players take). */
    fun hevc(hevc: Boolean, hdr: Boolean): Boolean = hevc || hdr
    /** A color transfer that is HDR (MediaFormat KEY_COLOR_TRANSFER: HLG or PQ / HDR10). */
    fun isHdr(transfer: Int?): Boolean =
        transfer == android.media.MediaFormat.COLOR_TRANSFER_HLG || transfer == android.media.MediaFormat.COLOR_TRANSFER_ST2084
    /** HDR wanted, but the file came out SDR: the phone has no HDR encoder (Media3 falls back). */
    fun fellBack(hdr: Boolean, outTransfer: Int?): Boolean = hdr && !isHdr(outTransfer)

    /** The color transfer of a file's video track, null when it doesn't say. */
    fun transfer(path: String): Int? {
        val ex = android.media.MediaExtractor()
        return try {
            ex.setDataSource(path)
            (0 until ex.trackCount).map { ex.getTrackFormat(it) }
                .firstOrNull { it.getString(android.media.MediaFormat.KEY_MIME)?.startsWith("video/") == true }
                ?.takeIf { it.containsKey(android.media.MediaFormat.KEY_COLOR_TRANSFER) }
                ?.getInteger(android.media.MediaFormat.KEY_COLOR_TRANSFER)
        } catch (e: Exception) { null } finally { ex.release() }
    }

    private val transfers = java.util.concurrent.ConcurrentHashMap<String, Int>()
    /** The same, remembered. */
    fun transferOf(f: File): Int = transfers.getOrPut(f.path) { transfer(f.path) ?: 0 }
}

/** The sums behind the export page (iOS ExportSheet / Exporter.autoBitrate). */
object ExportMath {
    val sizes = listOf("144p" to 144, "240p" to 240, "360p" to 360, "480p" to 480, "720p" to 720, "1080p" to 1080,
                       "1440p" to 1440, "4K" to 2160)
    val rates = listOf(12.0, 15.0, 23.976, 24.0, 25.0, 29.97, 30.0, 48.0, 50.0, 59.94, 60.0, 120.0)

    /** The size for a short side, or (`shortSide` 0) the typed width and height, kept between 16 and 8192, even. */
    fun outSize(canvas: cz.krechler.bombocut.model.Canvas, shortSide: Int, customW: Int, customH: Int): Pair<Int, Int> =
        if (shortSide == 0) cz.krechler.bombocut.model.Canvas.even(customW.coerceIn(16, 8192).toDouble()) to
                            cz.krechler.bombocut.model.Canvas.even(customH.coerceIn(16, 8192).toDouble())
        else canvas.size(shortSide)

    /** Bits per pixel and frame: 0.15 for H.264, 0.09 for HEVC; at least 0.2 Mbps, one decimal. */
    fun autoBitrate(w: Int, h: Int, fps: Double, hevc: Boolean): Double {
        val mbps = w.toDouble() * h * fps * (if (hevc) 0.09 else 0.15) / 1_000_000
        return maxOf(0.2, Math.round(mbps * 10) / 10.0)
    }

    /** The first clip's settings (iOS matchFirstClip): the nearest size to its short side and the nearest frame rate. */
    data class Match(val shortSide: Int, val fps: Double, val hevc: Boolean)

    fun match(short: Int, rate: Double, hevc: Boolean, fallbackFps: Double = 30.0): Match? {
        if (short <= 0) return null
        val side = sizes.minByOrNull { kotlin.math.abs(it.second - short) }?.second ?: 1080
        val fr = if (rate > 0) rates.minByOrNull { kotlin.math.abs(it - rate) } ?: 30.0 else fallbackFps
        return Match(side, fr, hevc)
    }

    /** Reads the first real video of the project (photos and freezes say nothing about frame rate). */
    fun firstClip(project: cz.krechler.bombocut.model.Project): Match? {
        val c = project.clips.firstOrNull { !it.still } ?: return null
        val ex = android.media.MediaExtractor()
        return try {
            ex.setDataSource(cz.krechler.bombocut.model.Paths.mediaFile(c.mediaFile).path)
            val f = (0 until ex.trackCount).map { ex.getTrackFormat(it) }
                .firstOrNull { it.getString(android.media.MediaFormat.KEY_MIME)?.startsWith("video/") == true } ?: return null
            val w = f.getInteger(android.media.MediaFormat.KEY_WIDTH); val h = f.getInteger(android.media.MediaFormat.KEY_HEIGHT)
            val rate = if (f.containsKey(android.media.MediaFormat.KEY_FRAME_RATE))
                runCatching { f.getInteger(android.media.MediaFormat.KEY_FRAME_RATE).toDouble() }.getOrElse { f.getFloat(android.media.MediaFormat.KEY_FRAME_RATE).toDouble() }
                else 0.0
            match(minOf(w, h), rate, f.getString(android.media.MediaFormat.KEY_MIME) == android.media.MediaFormat.MIMETYPE_VIDEO_HEVC)
        } catch (e: Exception) { null } finally { ex.release() }
    }

    /** The export is what the first clip is. The codec counts only where it is yours to pick (`picksCodec`): Basic always
     *  writes H.264, HDR and sizes over 4096 px always HEVC (iOS isMatched). */
    fun isMatched(m: Match?, short: Int, fps: Double, hevc: Boolean, picksCodec: Boolean): Boolean =
        m != null && m.shortSide == short && m.fps == fps && (!picksCodec || m.hevc == hevc)

    /** "1080p · 30 fps" for the first clip tile. */
    fun detail(m: Match): String = (sizes.firstOrNull { it.second == m.shortSide }?.first ?: "${m.shortSide}p") +
        " · " + cz.krechler.bombocut.app.Fmt.g(m.fps) + " fps"

    /** H.264 stops at 4096 px. */
    fun tooBigForH264(w: Int, h: Int): Boolean = maxOf(w, h) > 4096

    /** About how many MB: the picture's bitrate and 192 kbps of sound. */
    fun estimatedMB(mbps: Double, seconds: Double): Double = (mbps * 1_000_000 + 192_000) * seconds / 8 / 1_000_000

    /** The bitrate slider: 0.1 to 200 Mbps on a log scale, one decimal. */
    fun sliderToMbps(x: Double): Double = Math.round(0.1 * Math.pow(2000.0, x.coerceIn(0.0, 1.0)) * 10) / 10.0
    /** A bitrate typed by hand: a comma or a dot, 0.1 to 200; null while it isn't a number in that range. */
    fun typedMbps(t: String): Double? = t.replace(',', '.').toDoubleOrNull()?.takeIf { it in 0.1..200.0 }
    fun mbpsToSlider(m: Double): Double = (Math.log(maxOf(m, 0.1) / 0.1) / Math.log(2000.0)).coerceIn(0.0, 1.0)
}

object Exporter {
    sealed class Result {
        /** `sdrFallback`: HDR was asked for, but this phone could only write SDR. */
        data class Saved(val file: File, val durationMs: Long, val sdrFallback: Boolean = false,
                         /** The size the encoder wrote (width, height). */
                         val written: Pair<Int, Int>? = null,
                         /** The phone's encoder couldn't write the size asked for and Media3 made it smaller (width, height). */
                         val smaller: Pair<Int, Int>? = null) : Result()
        /** `heavy`: the phone ran out of memory (a page of its own says so). */
        data class Failed(val message: String, val heavy: Boolean = false) : Result()
    }

    /** Renders the project to an .mp4 in the cache. `progress` gets 0...1. Runs on the main thread (Transformer's). */
    suspend fun render(context: Context, project: Project, preset: ExportPreset, hevc: Boolean = false,
                       mask: MaskOut = MaskOut.none, progress: (Double) -> Unit): Result {
        val (w, h) = project.canvas.size(preset.shortSide)
        return render(context, project, ExportSettings(w, h, preset.fps, preset.mbps, hevc), mask, progress = progress)
    }

    /** The same with every setting picked by hand (iOS export with ExportSettings). `work`: the first two rows of the
     *  export's checklist (getting ready, building the timeline). */
    suspend fun render(context: Context, asked: Project, settings: ExportSettings,
                       mask: MaskOut = MaskOut.none, work: cz.krechler.bombocut.app.WorkSteps? = null, progress: (Double) -> Unit): Result {
        val whole = MusicFeature.opening(asked)   // a robo song is only for cutting to
        val made = mutableListOf<File>()
        var saved: File? = null
        if (mask == MaskOut.none) kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { ExportGuard.removeOld(context) }
        return try {
            Media3Hooks.hdr = settings.hdr && mask == MaskOut.none
            work?.working(0, cz.krechler.bombocut.app.loc("Checking clips and sound…"))
            renderAll(context, whole, settings, mask, work, made, progress).also { saved = (it as? Result.Saved)?.file }
        } catch (e: OutOfMemoryError) {
            ExportGuard.heavy
        } finally {
            Media3Hooks.hdr = false
            // cancelled or failed: nothing half written stays
            made.forEach { if (it != saved) it.delete() }
        }
    }

    private suspend fun renderAll(context: Context, whole: Project, settings: ExportSettings, mask: MaskOut,
                                  work: cz.krechler.bombocut.app.WorkSteps?, made: MutableList<File>, progress: (Double) -> Unit): Result {
        // export part: nothing after the part is rendered (the timeline ends on the part's last frame), so the end card
        // comes right after it and the second run takes one piece from the part's start to the end of the file
        val fd = 1.0 / settings.fps.coerceIn(1.0, 240.0)
        val part = settings.range?.clamped(whole.duration)?.frames(fd)
        val cutEnd = part?.let { (_, b) -> whole.cutAfter(b * fd) } ?: whole
        // and the clips well before it play a tiny black video: same times, nothing heavy to decode or work out
        val project0 = part?.let { (a, _) ->
            kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) { Blank.prepare(context) }
                ?.let { f -> cutEnd.blankBefore(a * fd, f, StillVideo.length) }
        } ?: cutEnd
        // the end card: one more clip after the last one (iOS EndCard), when its file is there
        val project1 = if (settings.endCard && mask == MaskOut.none &&
                          kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { EndCard.prepare(context) })
            EndCard.appended(project0, kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { EndCard.fileLength() })
        else project0
        // clips whose file is gone play a dark picture that says so, the rest exports as it is (iOS MissingClip)
        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Main) { MissingClip.prepare(context, project1) }
        val project = MissingClip.fill(project1)
        val w = settings.width; val h = settings.height
        // not enough free space for the video (it, its copy in the gallery, room to spare): stop before starting, a
        // full disk made the writer fail (iOS e939244f NoSpace)
        val need = ExportGuard.need(project.duration, settings.mbps)
        DiskSpace.free(context.cacheDir)?.let { if (it < need) return ExportGuard.noSpace(context, need) }
        val hevc = HdrExport.hevc(settings.hevc, settings.hdr)
        // Speech: every cleaned sound the project needs, before the composition reads them
        if (SpeechCleanup.missing(project).isNotEmpty()) work?.working(0, cz.krechler.bombocut.app.loc("Cleaning up speech…"))
        SpeechCleanup.prepare(project)
        SubjectMasks.prepare(project)
        // Auto Mix: the finished mix is measured first, its master stage goes by that
        if (mask == MaskOut.none) MasterStage.measure(context, project, part?.let { (a, b) -> a * fd..b * fd })
        work?.done(0)
        work?.working(1, cz.krechler.bombocut.app.locf("%lld clips, effects, captions and sound", whole.footage.size))
        val comp = CompositionBuilder.build(project, w, h, settings.fps, mask = mask,
                                            hdrMode = HdrExport.mode(settings.hdr && mask == MaskOut.none)) ?: return Result.Failed("Nothing to export")
        val wantsHdr = settings.hdr && mask == MaskOut.none
        work?.done(1)
        // a mask's file is used as a layer afterwards: named so the next export doesn't take it for an old video
        val out = File(context.cacheDir, (if (mask == MaskOut.none) "export-" else "mask-") + "${System.currentTimeMillis()}.mp4").also { made += it }
        val encoders = DefaultEncoderFactory.Builder(context)
            .setRequestedVideoEncoderSettings(VideoEncoderSettings.Builder().setBitrate((settings.mbps * 1_000_000).toInt()).build())
            .build()
        var first = transform(context, comp, out, hevc, encoders, project.duration, need, progress = if (part == null) progress else { p -> progress(p * 0.8) })
        // Media3 falls back to a size the encoder can do without saying so (the emulator's HEVC encoder: 270x480 for a
        // 1080x1920 export); iOS always writes the size asked for, so it is said
        val smaller = (first as? Result.Saved)?.written?.takeIf { (gw, gh) -> maxOf(gw, gh) in 1 until maxOf(w, h) - 16 }   // encoders may round a side to 16 px
        if (first is Result.Saved) first = first.copy(smaller = smaller)
        if (first !is Result.Saved || part == null) return first.withHdr(wantsHdr, out)
        // export part (iOS 1.5 08 ExportPlan): the part and the end card straight after it, read from the first render.
        // One clipped piece, so Media3 re-encodes only up to the first key frame and copies the rest (no slow second
        // render, no second decode of a big file)
        val cut = File(context.cacheDir, "export-part-${System.currentTimeMillis()}.mp4").also { made += it }
        val item = androidx.media3.transformer.EditedMediaItem.Builder(androidx.media3.common.MediaItem.Builder()
            .setUri(android.net.Uri.fromFile(first.file))
            .setClippingConfiguration(androidx.media3.common.MediaItem.ClippingConfiguration.Builder()
                .setStartPositionUs((part.first * fd * 1e6).toLong()).build())
            .build()).build()
        val partComp = Composition.Builder(androidx.media3.transformer.EditedMediaItemSequence.Builder(listOf(item)).build())
            // (the render has its final colors; asking for a conversion would encode all of it again)
            .setHdrMode(Composition.HDR_MODE_KEEP_HDR).build()
        val second = transform(context, partComp, cut, hevc, Copying(encoders), project.duration, need, trim = true) { p -> progress(0.8 + p * 0.2) }
        first.file.delete()
        return (if (second is Result.Saved) second.copy(smaller = smaller) else second).withHdr(wantsHdr, cut)
    }

    private fun Result.withHdr(wanted: Boolean, out: File): Result =
        if (this is Result.Saved) copy(sdrFallback = HdrExport.fellBack(wanted, HdrExport.transfer(out.path))) else this

    /**
     * The same encoder, for the part cut out of a finished render: a bitrate asked for makes Media3 encode the whole
     * video again, here only the bit up to the first key frame is encoded and the rest is copied as it is.
     */
    private class Copying(val real: DefaultEncoderFactory) : androidx.media3.transformer.Codec.EncoderFactory {
        override fun createForAudioEncoding(format: androidx.media3.common.Format, log: android.media.metrics.LogSessionId?) = real.createForAudioEncoding(format, log)
        override fun createForVideoEncoding(format: androidx.media3.common.Format, log: android.media.metrics.LogSessionId?) = real.createForVideoEncoding(format, log)
        override fun isVideoFormatSupported(format: androidx.media3.common.Format) = real.isVideoFormatSupported(format)
        override fun audioNeedsEncoding() = false
        override fun videoNeedsEncoding() = false
    }

    /**
     * What the finished file says about itself: made now, nothing else. Media3 copies the first clip's header over: the
     * place it was filmed at (anybody who gets the video could read it), the camera and its date (the gallery then
     * files a new export among old videos). The iPhone writes none of that.
     */
    internal fun header(entries: MutableSet<androidx.media3.common.Metadata.Entry>, nowMs: Long) {
        entries.clear()
        val t = androidx.media3.container.Mp4TimestampData.unixTimeToMp4TimeSeconds(nowMs)
        entries += androidx.media3.container.Mp4TimestampData(t, t)
    }

    /** One Transformer run of `comp` into `out`. */
    private suspend fun transform(context: Context, comp: Composition, out: File, hevc: Boolean, encoders: androidx.media3.transformer.Codec.EncoderFactory,
                                  seconds: Double, need: Long, trim: Boolean = false, progress: (Double) -> Unit): Result {
        val holder = ProgressHolder()
        val stall = StallWatch()
        fun percent() = holder.progress / 100.0
        fun stuck() = ExportGuard.stuck(percent() * seconds, "${holder.progress} %, ${out.length() / 1000} kB${if (trim) ", part" else ""}")
        return suspendCancellableCoroutine { cont ->
            lateinit var transformer: Transformer
            transformer = Transformer.Builder(context)
                .setVideoMimeType(if (hevc) MimeTypes.VIDEO_H265 else MimeTypes.VIDEO_H264)
                .setAudioMimeType(MimeTypes.AUDIO_AAC)
                .setEncoderFactory(encoders)
                .setMuxerFactory(androidx.media3.transformer.InAppMp4Muxer.Factory { header(it, System.currentTimeMillis()) })
                .experimentalSetTrimOptimizationEnabled(trim)
                // Media3 gives up after 10 s without a new sample: too soon for heavy frames
                .setMaxDelayBetweenMuxerSamplesMs((ExportGuard.stallLimit * 1000).toLong())
                .addListener(object : Transformer.Listener {
                    override fun onCompleted(composition: Composition, exportResult: ExportResult) {
                        if (trim) android.util.Log.i("Bombocut", "export part: optimization ${exportResult.optimizationResult} (1 = most of it copied)")
                        if (cont.isActive) cont.resume(Result.Saved(out, exportResult.durationMs, written = exportResult.width to exportResult.height))
                    }
                    override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                        android.util.Log.w("Bombocut", "export failed", exportException)
                        if (cont.isActive) cont.resume(ExportGuard.failed(exportException, { ExportGuard.noSpace(context, need) }, ::stuck))
                    }
                })
                .build()
            transformer.start(comp, out.path)
            cont.invokeOnCancellation { transformer.cancel() }
            // progress, polled like iOS's timer
            val handler = android.os.Handler(android.os.Looper.getMainLooper())
            val poll = object : Runnable {
                var tick = 0
                fun stop(why: Result.Failed) { if (cont.isActive) { transformer.cancel(); cont.resume(why) } }
                override fun run() {
                    if (!cont.isActive) return
                    if (transformer.getProgress(holder) == Transformer.PROGRESS_STATE_AVAILABLE) progress(percent())
                    // once a second: is it stuck, is there still room (a full disk makes the writer fail)
                    if (tick++ % 5 == 0) {
                        if (stall.stuck(System.nanoTime() / 1e9, percent(), out.length())) return stop(stuck())
                        val free = context.cacheDir.usableSpace
                        if (free in 1 until ExportGuard.spaceFloor) return stop(ExportGuard.noSpace(context, need))
                    }
                    handler.postDelayed(this, 200)
                }
            }
            handler.post(poll)
        }
    }

    /** Copies a rendered video into the gallery (Movies/BOMBOCUT), then deletes the temporary file. */
    fun saveToGallery(context: Context, file: File, name: String): Boolean = toGallery(context, file, name) != null

    /** The same, giving the video's address there (to share it); null when it couldn't be saved, the file stays then. */
    fun toGallery(context: Context, file: File, name: String, progress: cz.krechler.bombocut.model.FileProgress = cz.krechler.bombocut.model.FileProgress()): android.net.Uri? {
        val r = context.contentResolver
        var uri: android.net.Uri? = null
        return try {
            val values = ContentValues().apply {
                put(MediaStore.Video.Media.DISPLAY_NAME, "$name.mp4")
                put(MediaStore.Video.Media.MIME_TYPE, "video/mp4")
                put(MediaStore.Video.Media.RELATIVE_PATH, Environment.DIRECTORY_MOVIES + "/BOMBOCUT")
                put(MediaStore.Video.Media.IS_PENDING, 1)
            }
            uri = r.insert(MediaStore.Video.Media.EXTERNAL_CONTENT_URI, values)!!
            progress.total = file.length()
            r.openOutputStream(uri)!!.use { out -> file.inputStream().use { progress.copy(it, out) } }
            values.clear(); values.put(MediaStore.Video.Media.IS_PENDING, 0)
            r.update(uri, values, null, null)
            file.delete()
            uri
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "not saved to the gallery", e)
            uri?.let { u -> runCatching { r.delete(u, null, null) } }
            null
        }
    }
}

/** The tiny black still video an export of a part plays instead of the clips well before the part (made once). */
object Blank {
    const val file = "export-blank-v1.mp4"

    /** Its name among the media files, or null when it can't be made. */
    suspend fun prepare(context: Context): String? {
        val out = cz.krechler.bombocut.model.Paths.mediaFile(file)
        if (out.exists() && out.length() > 0) return file
        val b = android.graphics.Bitmap.createBitmap(16, 16, android.graphics.Bitmap.Config.ARGB_8888).apply { eraseColor(android.graphics.Color.BLACK) }
        val made = StillVideo.make(context, b) ?: return null
        return if (made.renameTo(out)) file else null
    }
}
