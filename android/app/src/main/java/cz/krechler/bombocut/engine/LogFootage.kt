// Port of LogFootage in Bombocut/Home/LogFootage.swift: footage shot in Apple Log (the iPhone camera or the Blackmagic
// Camera app), spotted on import by the tag in the file. Settings > Defaults: ask, always convert, never convert.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.RandomAccessFile
import java.util.UUID

object LogFootage {
    enum class Choice(val title: String) { ask("Ask on import"), convert("Convert to Rec.709"), keep("Don't convert") }

    const val settingKey = "logFootage"
    /** The filter a conversion puts on a clip. */
    const val convertFilter = "logNeutral"

    var choice: Choice
        get() = Choice.entries.firstOrNull { it.name == Defaults.store.string(settingKey) } ?: Choice.ask
        set(v) = Defaults.store.set(settingKey, v.name)

    /** What iOS writes for Apple Log (kCMFormatDescriptionLogTransferFunction_AppleLog). Apple Log 2 from newer iPhones is a
     *  different curve and isn't treated yet, like on iOS. */
    const val appleLog = "com.apple.rec2020.apple-log"

    fun isAppleLog(file: File): Boolean = LogTag.read(file) == appleLog

    /** The new clips shot in LOG (videos without a filter yet; a reused file is read once). */
    suspend fun logClips(clips: List<Clip>): Set<UUID> = withContext(Dispatchers.IO) {
        val known = HashMap<String, Boolean>()
        clips.filter { c -> !c.still && c.filter == null && known.getOrPut(c.mediaFile) { isAppleLog(Paths.mediaFile(c.mediaFile)) } }.map { it.id }.toSet()
    }
}

/**
 * The log curve a movie's video track is tagged with. Android's MediaExtractor doesn't say it (it only gives the usual
 * transfer functions, and a LOG file says "unspecified" there), so the file's boxes are read: moov > trak > mdia > minf >
 * stbl > stsd > the video's sample entry > `logs`, which holds the name as text.
 */
object LogTag {
    /** Bytes a sample entry of a video has before its own boxes (ISO 14496-12 VisualSampleEntry, QuickTime the same). */
    private const val entryHead = 78L
    private val inside = setOf("moov", "trak", "mdia", "minf", "stbl")

    fun read(file: File): String? = runCatching { RandomAccessFile(file, "r").use { find(it, 0, it.length(), 0) } }.getOrNull()

    private fun find(f: RandomAccessFile, from: Long, to: Long, depth: Int): String? {
        var at = from
        var boxes = 0
        while (at + 8 <= to && boxes++ < 4096 && depth < 8) {
            f.seek(at)
            var size = f.readInt().toLong() and 0xFFFFFFFFL
            val name = ByteArray(4).also { f.readFully(it) }.toString(Charsets.ISO_8859_1)
            var head = 8L
            if (size == 1L) { size = f.readLong(); head = 16 }
            if (size == 0L) size = to - at
            if (size < head || at + size > to) return null
            val got = when (name) {
                in inside -> find(f, at + head, at + size, depth + 1)
                "stsd" -> entry(f, at + head + 8, at + size)
                else -> null
            }
            if (got != null) return got
            at += size
        }
        return null
    }

    /** The first sample entry's own boxes. A sound track's entry is shorter and has no `logs`: nothing is found there. */
    private fun entry(f: RandomAccessFile, from: Long, to: Long): String? {
        if (from + 8 > to) return null
        f.seek(from)
        val end = minOf(to, from + (f.readInt().toLong() and 0xFFFFFFFFL))
        var at = from + 8 + entryHead
        while (at + 8 <= end) {
            f.seek(at)
            val size = f.readInt().toLong() and 0xFFFFFFFFL
            val name = ByteArray(4).also { f.readFully(it) }.toString(Charsets.ISO_8859_1)
            if (size < 8 || at + size > end) return null
            if (name == "logs") return ByteArray(minOf(size - 8, 200L).toInt()).also { f.readFully(it) }.toString(Charsets.UTF_8).trim('\u0000', ' ')
            at += size
        }
        return null
    }
}
