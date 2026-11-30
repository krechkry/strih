// Ported from Bombocut/Home/LogFootage.swift (iOS 1.4): LOG footage (Apple Log, from the iPhone camera or the
// Blackmagic Camera app) spotted on import. The app asks once per import whether to convert it to normal colours
// (Rec.709, the Log Neutral filter, still changeable in Filters) or leave it flat to grade by hand. Settings > Defaults:
// ask, always convert, never convert ("Don't ask me again" picks one of the last two). Same setting key as iOS.
//
// How the file is read differs: the iPhone asks AVFoundation for the Apple Log transfer function. Android's
// MediaExtractor only knows the transfers it can play (SDR, HLG, PQ, linear) and says nothing about log, so the
// file's own boxes are read here (QuickTime / MP4: the video track's sample description). See MovColor.
// A real iPhone 16 Pro Apple Log clip (ProRes 422 HQ, iOS 27) has colr nclc 9 / 2 / 9 and a "logs" box with
// "com.apple.rec2020.apple-log" in its sample entry; both are checked (LogFootageTest.realIPhoneSampleEntry).
package cz.krechler.bombocut.model

import java.util.UUID

object LogFootage {
    enum class Choice(val raw: String, val title: String) {
        ask("ask", "Ask on import"),
        convert("convert", "Convert to Rec.709"),
        keep("keep", "Don't convert");

        companion object { fun of(raw: String?) = entries.firstOrNull { it.raw == raw } }
    }

    const val settingKey = "logFootage"
    /** The filter a conversion puts on a clip. */
    const val convertFilter = "logNeutral"

    var choice: Choice
        get() = Choice.of(Defaults.store.string(settingKey)) ?: Choice.ask
        set(v) = Defaults.store.set(settingKey, v.raw)

    /**
     * The new clips shot in LOG (videos without a filter yet; a reused file is read once). `isLog` reads one media
     * file (by its name in Media/).
     */
    fun logClips(clips: List<Clip>, isLog: (String) -> Boolean): Set<UUID> {
        val known = HashMap<String, Boolean>()
        val found = HashSet<UUID>()
        for (c in clips) {
            if (c.still || c.filter != null) continue
            if (known.getOrPut(c.mediaFile) { isLog(c.mediaFile) }) found += c.id
        }
        return found
    }

    /** The clips with the conversion filter on the LOG ones. */
    fun converted(clips: List<Clip>, ids: Set<UUID>): List<Clip> =
        clips.map { c -> if (c.id in ids) c.copy(filter = LookFilter(id = convertFilter)) else c }
}

/**
 * Reads the colour tags of a QuickTime / MP4 file's first video track, without decoding anything: the codec, the
 * bit depth, the `colr` box (primaries, transfer, matrix, as ITU-T H.273 numbers) and whether "AppleLog" is written
 * anywhere in the sample description.
 */
object MovColor {
    /** Random access to the file's bytes (a RandomAccessFile in the app, a byte array in tests). */
    interface Source {
        val size: Long
        fun read(at: Long, n: Int): ByteArray
    }

    class Bytes(private val b: ByteArray) : Source {
        override val size get() = b.size.toLong()
        override fun read(at: Long, n: Int): ByteArray {
            if (at < 0 || at >= b.size) return ByteArray(0)
            return b.copyOfRange(at.toInt(), minOf(b.size.toLong(), at + n).toInt())
        }
    }

    data class Tags(
        val codec: String,
        val depth: Int,
        val primaries: Int?,
        val transfer: Int?,
        val matrix: Int?,
        /**
         * The Apple Log name written in the sample description: the iPhone puts a "logs" box there holding
         * "com.apple.rec2020.apple-log" (CoreMedia's own name is "AppleLog").
         */
        val appleLogName: Boolean,
        /** "AppleLog2" written there: the newer curve, not treated yet (as on iOS). */
        val appleLog2Name: Boolean = false,
    ) {
        /**
         * Apple Log as the iPhone and Blackmagic Camera write it: the Apple Log name when it is there; otherwise
         * BT.2020 primaries with the transfer left unspecified (2) or missing. HDR video always names its curve
         * (HLG 18, PQ 16) and normal video is BT.709, so a BT.2020 file that names no curve is the log one.
         */
        val looksAppleLog: Boolean
            get() = !appleLog2Name && (appleLogName || (primaries == 9 && (transfer == null || transfer == 2) && (matrix == null || matrix == 9 || matrix == 2)))
    }

    private class Box(val type: String, val start: Long, val body: Long, val end: Long)

    private fun u32(b: ByteArray, i: Int) =
        ((b[i].toLong() and 0xff) shl 24) or ((b[i + 1].toLong() and 0xff) shl 16) or ((b[i + 2].toLong() and 0xff) shl 8) or (b[i + 3].toLong() and 0xff)
    private fun u16(b: ByteArray, i: Int) = ((b[i].toInt() and 0xff) shl 8) or (b[i + 1].toInt() and 0xff)

    /** The boxes from `from` to `to` (one level). */
    private fun boxes(src: Source, from: Long, to: Long): List<Box> {
        val out = mutableListOf<Box>()
        var at = from
        while (at + 8 <= to && out.size < 10_000) {
            val h = src.read(at, 16)
            if (h.size < 8) break
            var size = u32(h, 0)
            val type = String(h, 4, 4, Charsets.ISO_8859_1)
            var body = at + 8
            if (size == 1L) {
                if (h.size < 16) break
                size = (u32(h, 8) shl 32) or u32(h, 12)
                body = at + 16
            } else if (size == 0L) {
                size = to - at
            }
            if (size < body - at || at + size > to) break
            out += Box(type, at, body, at + size)
            at += size
        }
        return out
    }

    private fun child(src: Source, b: Box, type: String, skip: Long = 0) =
        boxes(src, b.body + skip, b.end).firstOrNull { it.type == type }

    /** The first video track's tags, or null when the file isn't QuickTime / MP4 or has no video track. */
    fun read(src: Source): Tags? = runCatching {
        val moov = boxes(src, 0, src.size).firstOrNull { it.type == "moov" } ?: return null
        for (trak in boxes(src, moov.body, moov.end).filter { it.type == "trak" }) {
            val mdia = child(src, trak, "mdia") ?: continue
            val hdlr = child(src, mdia, "hdlr") ?: continue
            val hb = src.read(hdlr.body, 12)
            if (hb.size < 12 || String(hb, 8, 4, Charsets.ISO_8859_1) != "vide") continue
            val stbl = child(src, mdia, "minf")?.let { child(src, it, "stbl") } ?: continue
            val stsd = child(src, stbl, "stsd") ?: continue
            // full box header (4) + entry count (4), then the first sample entry
            val entry = boxes(src, stsd.body + 8, stsd.end).firstOrNull() ?: continue
            // visual sample entry: 6 reserved + 2 index + 16 predefined + w, h, res, res, 4 reserved, frames (2),
            // compressor name (32), depth (2), predefined (2) = 78 bytes, then its own boxes
            val head = src.read(entry.body, 78)
            if (head.size < 78) continue
            val depth = u16(head, 74)
            val len = (entry.end - entry.body).coerceAtMost(1 shl 20).toInt()
            val all = src.read(entry.body, len)
            // Apple Log 2 ("AppleLog2") is another curve: the Log Neutral filter isn't made for it
            val text = String(all, Charsets.ISO_8859_1)
            // the iPhone writes a "logs" box holding "com.apple.rec2020.apple-log" (iPhone 16 Pro, iOS 27)
            val named = Regex("apple[ -]?log(?![ -]?2)", RegexOption.IGNORE_CASE).containsMatchIn(text)
            val named2 = Regex("apple[ -]?log[ -]?2", RegexOption.IGNORE_CASE).containsMatchIn(text)
            var p: Int? = null; var t: Int? = null; var m: Int? = null
            for (b in boxes(src, entry.body + 78, entry.end)) {
                if (b.type != "colr") continue
                val c = src.read(b.body, 10)
                if (c.size < 10) continue
                val kind = String(c, 0, 4, Charsets.ISO_8859_1)
                if (kind == "nclx" || kind == "nclc") { p = u16(c, 4); t = u16(c, 6); m = u16(c, 8); break }
            }
            return Tags(entry.type, depth, p, t, m, named, named2)
        }
        null
    }.getOrNull()

    /** Reads a file on disk. */
    fun read(file: java.io.File): Tags? = runCatching {
        java.io.RandomAccessFile(file, "r").use { raf ->
            read(object : Source {
                override val size = raf.length()
                override fun read(at: Long, n: Int): ByteArray {
                    if (at < 0 || at >= size) return ByteArray(0)
                    val k = minOf(n.toLong(), size - at).toInt()
                    val b = ByteArray(k)
                    raf.seek(at); raf.readFully(b)
                    return b
                }
            })
        }
    }.getOrNull()

    /** The video is tagged Apple Log (Apple Log 2 from newer iPhones is a different curve and isn't treated yet). */
    fun isAppleLog(file: java.io.File): Boolean = read(file)?.looksAppleLog == true
}
