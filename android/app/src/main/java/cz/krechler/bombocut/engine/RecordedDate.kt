// Ported from Bombocut/Engine/RecordedDate.swift (iOS 1.5.2): when a clip or a picture was shot, for the VHS tape's date
// and clock: a video's creation date from its metadata, a photo's EXIF date, else the file's own date. Read once per file.
package cz.krechler.bombocut.engine

import android.media.ExifInterface
import android.media.MediaMetadataRetriever
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import java.io.File
import java.text.SimpleDateFormat
import java.util.Locale
import java.util.TimeZone
import java.util.concurrent.ConcurrentHashMap

object RecordedDate {
    private val cache = ConcurrentHashMap<String, Long>()

    /** Milliseconds since 1970; null: no such file. `file`: a name inside Media, or a full path. */
    fun of(file: String?): Long? {
        if (file.isNullOrEmpty()) return null
        cache[file]?.let { return it }
        val f = if (file.startsWith("/")) File(file) else Paths.mediaFile(file)
        if (!f.exists()) return null
        val t = shot(f) ?: f.lastModified().takeIf { it > 0 } ?: return null
        cache[file] = t
        return t
    }

    /** The tape's clock for a clip whose footage is at `source` seconds of its file at an output time. */
    fun clock(c: Clip, source: (Long) -> Double): ((Long) -> Long)? = of(c.reversed?.mediaFile ?: c.mediaFile)?.let { d -> { us -> d + (source(us) * 1000).toLong() } }

    /** The tape's clock for a layer: its footage's date and how far into it we are. */
    fun clock(o: Overlay): ((Long) -> Long)? {
        val inPoint = (o.kind as? OverlayKind.Video)?.inPoint ?: 0.0
        return of(o.kind.mediaFile)?.let { d -> { us -> d + ((inPoint + us / 1e6 - o.start) * 1000).toLong() } }
    }

    private fun shot(f: File): Long? = photo(f) ?: video(f)

    private fun photo(f: File): Long? = runCatching {
        if (f.extension.lowercase() !in setOf("jpg", "jpeg", "png", "webp", "heic", "heif", "dng")) return null
        val e = ExifInterface(f.path)
        val text = e.getAttribute(ExifInterface.TAG_DATETIME_ORIGINAL) ?: e.getAttribute(ExifInterface.TAG_DATETIME) ?: return null
        exifDate(text, e.getAttribute(ExifInterface.TAG_OFFSET_TIME_ORIGINAL))
    }.getOrNull()

    /** "2026:12:22 15:48:47" (+ "+01:00"): without an offset it is the phone's own time zone. */
    fun exifDate(text: String, offset: String?): Long? {
        fun read(s: String, p: String) = runCatching { SimpleDateFormat(p, Locale.US).apply { isLenient = false }.parse(s)?.time }.getOrNull()
        if (!offset.isNullOrEmpty()) read(text + offset, "yyyy:MM:dd HH:mm:ssXXX")?.let { return it }
        return read(text, "yyyy:MM:dd HH:mm:ss")
    }

    private fun video(f: File): Long? = runCatching {
        val r = MediaMetadataRetriever()
        try { r.setDataSource(f.path); r.extractMetadata(MediaMetadataRetriever.METADATA_KEY_DATE)?.let { videoDate(it) } } finally { r.release() }
    }.getOrNull()

    /** "20261222T154847.000Z" (UTC). A file without a date says 1904 or 1970: none. */
    fun videoDate(text: String): Long? = runCatching {
        SimpleDateFormat("yyyyMMdd'T'HHmmss", Locale.US).apply { timeZone = TimeZone.getTimeZone("UTC") }.parse(text.take(15))?.time
    }.getOrNull()?.takeIf { it > 86_400_000L * 366 }
}
