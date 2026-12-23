// What stops an export and what is said about it (iOS Exporter: Stuck, NoSpace, LowMemory): stuck when nothing was
// written for 45 s, a full disk, too little memory, and settings this phone's encoder can't do.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import androidx.media3.transformer.ExportException
import cz.krechler.bombocut.app.fmt
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.DiskSpace
import java.io.File

/** Nothing new for `limit` seconds: stuck, not slow. New is a further percent or a longer file. */
class StallWatch(private val limit: Double = ExportGuard.stallLimit) {
    private var progress = -1.0
    private var bytes = -1L
    private var since = 0.0

    /** Looked at every now and then (seconds of any clock); true when it's stuck. */
    fun stuck(now: Double, progress: Double, bytes: Long): Boolean {
        if (progress != this.progress || bytes != this.bytes) { this.progress = progress; this.bytes = bytes; since = now; return false }
        return now - since > limit
    }
}

object ExportGuard {
    const val stallLimit = 45.0
    /** Room left free while writing: below this the export stops. */
    const val spaceFloor = 150L * 1024 * 1024

    /** What the export needs free: the video (the bitrate is an average, some on top), its copy in the gallery, room to spare. */
    fun need(seconds: Double, mbps: Double): Long = ((mbps * 1_000_000 + 192_000) / 8 * seconds * 1.15).toLong() * 2 + 4_000_000 + spaceFloor

    fun noSpace(context: Context, need: Long): Exporter.Result.Failed = Exporter.Result.Failed(
        locf("There isn't enough free space for this video (it needs about %@). Free up some space or pick a lower bitrate, then try again.",
             android.text.format.Formatter.formatShortFileSize(context, need)))

    /** `seconds`: where in the video, `what`: what the phone was doing (for the message to support). */
    fun stuck(seconds: Double, what: String): Exporter.Result.Failed = Exporter.Result.Failed(
        locf("The export got stuck at %@ and was stopped. Try again, and if it stops at the same spot, send this message to bombocut.support@gmail.com.",
             fmt("%d:%04.1f, %s", seconds.toInt() / 60, seconds % 60, what)))

    /** Too little memory: said on a page of its own (iOS tooHeavy). */
    fun outOfMemory(e: Throwable?): Boolean {
        var x = e
        var n = 0
        while (x != null && n++ < 8) {
            val m = (x.message ?: "").lowercase()
            if (x is OutOfMemoryError || "gl_out_of_memory" in m || "0x505" in m || "out of memory" in m || "1285" in m && "gl" in m) return true
            if (x is android.media.MediaCodec.CodecException && x.errorCode == android.media.MediaCodec.CodecException.ERROR_INSUFFICIENT_RESOURCE) return true
            x = x.cause
        }
        return false
    }

    /** A failed run in words: what to do about it, and what support needs to know. */
    fun failed(e: ExportException, need: () -> Exporter.Result.Failed, at: () -> Exporter.Result.Failed): Exporter.Result.Failed = when {
        DiskSpace.isFull(e) -> need()
        outOfMemory(e) -> heavy
        e.errorCode == ExportException.ERROR_CODE_MUXING_TIMEOUT -> at()
        else -> Exporter.Result.Failed(loc(advice(e.errorCode)) + "\n\n" + code(e))
    }

    val heavy = Exporter.Result.Failed("", heavy = true)

    /** By Media3's groups of codes: 2xxx reading, 3xxx decoding, 4xxx encoding, 5xxx pictures, 7xxx writing. */
    fun advice(code: Int): String = when (code / 1000) {
        2, 3 -> "Could not read the clip."
        else -> "This phone couldn't make the video with these settings. Try a smaller resolution, a lower frame rate or the other codec."
    }

    private fun code(e: ExportException): String = e.errorCodeName + (e.cause?.message?.lineSequence()?.firstOrNull()?.take(120)?.let { ": $it" } ?: "")

    /** Videos from earlier exports (already in the gallery or shared) don't need to take space any more. */
    fun removeOld(context: Context) {
        context.cacheDir.listFiles { f -> f.name.startsWith("export-") && f.name.endsWith(".mp4") }?.forEach { it.delete() }
        shareFolder(context).deleteRecursively()
    }

    /** A finished video that couldn't go into the gallery waits here, so it can still be shared (cache/share, see file_paths). */
    fun shareFolder(context: Context) = File(context.cacheDir, "share/video")
}
