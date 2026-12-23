// Port of Bombocut/Import/SonyLog.swift: finds out from the file itself that a Sony camera shot it in S-Log3. Sony doesn't
// tag the video track: the only sign is the camera's metadata XML ("NonRealTimeMeta") inside the MP4 / MOV, with the lines
// CaptureGammaEquation and CaptureColorPrimaries. Only those two are read (never the serial number or anything else), and
// the picture itself is never guessed from: no XML, S-Log2 or anything unknown = no log.
//
// Fast on big files: the walk jumps from box to box, so a 100 GB clip costs a few small reads. When there is no XML where
// it belongs, the start and the end of the file are searched, half a megabyte each.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.SLog3
import java.io.File
import java.io.RandomAccessFile

object SonyLog {
    /** The S-Log3 gamut of a clip (null: not S-Log3, or the file doesn't say). */
    fun gamut(file: File): SLog3.Gamut? = runCatching {
        RandomAccessFile(file, "r").use { f ->
            val end = f.length()
            if (end < 16) return null
            xmlBox(f, 0, end, 0, intArrayOf(0))?.let { return gamut(it) }
            val part = minOf(end, 512 * 1024L)
            for (start in if (end > part) listOf(end - part, 0) else listOf(0L)) cut(read(f, start, part.toInt()))?.let { return gamut(it) }
            null
        }
    }.getOrNull()

    /** What the XML says: S-Log3 with one of its two gamuts, each named exactly once or always the same. */
    fun gamut(xml: ByteArray): SLog3.Gamut? {
        val curve = mutableSetOf<String>(); val colors = mutableSetOf<String>()
        for (item in Regex("<Item\\s[^<>]*>").findAll(xml.toString(Charsets.UTF_8))) {
            val value = attribute("value", item.value)?.lowercase() ?: continue
            when (attribute("name", item.value)) {
                "CaptureGammaEquation" -> curve += value
                "CaptureColorPrimaries" -> colors += value
            }
        }
        if (curve != setOf("s-log3-cine") && curve != setOf("s-log3")) return null
        return when (colors) { setOf("s-gamut3-cine") -> SLog3.Gamut.cine; setOf("s-gamut3") -> SLog3.Gamut.full; else -> null }
    }

    private fun attribute(name: String, tag: String): String? {
        val from = tag.indexOf(" $name=\"").takeIf { it >= 0 } ?: return null
        val rest = tag.substring(from + name.length + 3)
        return rest.indexOf('"').takeIf { it >= 0 }?.let { rest.substring(0, it) }
    }

    /** The camera's XML out of a piece of the file. */
    private fun cut(d: ByteArray): ByteArray? {
        val s = d.toString(Charsets.ISO_8859_1)   // one character a byte
        val close = "</NonRealTimeMeta>"
        val a = s.indexOf("<NonRealTimeMeta").takeIf { it >= 0 } ?: return null
        val b = s.indexOf(close, a).takeIf { it >= 0 } ?: return null
        return d.copyOfRange(a, b + close.length)
    }

    /** Up to `count` bytes, fewer at the end of the file. */
    private fun read(f: RandomAccessFile, at: Long, count: Int): ByteArray {
        val d = ByteArray(minOf(count.toLong(), maxOf(f.length() - at, 0)).toInt())
        f.seek(at)
        f.readFully(d)
        return d
    }

    /** The camera's XML from the metadata box (`meta` / `xml `), which Sony puts at the end of the file; also looked for
     *  inside `moov` and `udta`. A broken size stops the walk, and it never looks at more than 4000 boxes (`seen`). */
    private fun xmlBox(f: RandomAccessFile, from: Long, end: Long, depth: Int, seen: IntArray): ByteArray? {
        var at = from
        while (end - at >= 8 && seen[0] < 4000) {
            seen[0]++
            val head = read(f, at, 16)
            fun number(r: IntRange) = r.fold(0L) { n, k -> n shl 8 or (head[k].toLong() and 0xFF) }
            var size = number(0..3); var header = 8L
            if (size == 1L) {
                if (head.size < 16) return null
                size = number(8..15); header = 16
            } else if (size == 0L) size = end - at   // the last box: up to the end
            if (size < header || size > end - at) return null
            val body = at + header; val stop = at + size
            when (String(head, 4, 4, Charsets.ISO_8859_1)) {
                "xml " -> if (size - header <= 1 shl 20) cut(read(f, body, (size - header).toInt()))?.let { return it }
                "meta" -> if (depth < 4) {
                    // MP4 has 4 bytes of version before the boxes inside, QuickTime doesn't
                    val b = read(f, body, 8)
                    val plain = b.size == 8 && String(b, 4, 4, Charsets.ISO_8859_1) == "hdlr"
                    xmlBox(f, minOf(if (plain) body else body + 4, stop), stop, depth + 1, seen)?.let { return it }
                }
                "moov", "udta" -> if (depth < 4) xmlBox(f, body, stop, depth + 1, seen)?.let { return it }
            }
            at = stop
        }
        return null
    }
}
