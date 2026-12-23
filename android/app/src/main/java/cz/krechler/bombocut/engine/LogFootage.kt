// Port of LogFootage in Bombocut/Home/LogFootage.swift: LOG footage, spotted on import: Apple Log (the iPhone camera or the
// Blackmagic Camera app) by the tag in the file, Sony S-Log3 by the camera's metadata in the file (SonyLog). Settings >
// Defaults: ask, always convert (the filter made for that log), never convert.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.LUTLibrary
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.SLog3
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.RandomAccessFile
import java.util.Optional
import java.util.UUID

object LogFootage {
    /** Which log a clip was shot in. `filter`: what a conversion puts on it, made for this very log. */
    enum class Kind(val filter: String) {
        appleLog("logNeutral"),
        /** Sony S-Log3 with S-Gamut3.Cine, and with S-Gamut3. */
        sLog3Cine("sLog3Neutral"),
        sLog3Full("sGamut3Neutral");

        val isSony: Boolean get() = this != appleLog
    }

    enum class Choice(val title: String) { ask("Ask on import"), convert("Convert to Rec.709"), keep("Don't convert") }

    const val settingKey = "logFootage"

    var choice: Choice
        get() = Choice.entries.firstOrNull { it.name == Defaults.store.string(settingKey) } ?: Choice.ask
        set(v) = Defaults.store.set(settingKey, v.name)

    /** What iOS writes for Apple Log (kCMFormatDescriptionLogTransferFunction_AppleLog). Apple Log 2 from newer iPhones is a
     *  different curve and isn't treated yet, like on iOS. */
    const val appleLog = "com.apple.rec2020.apple-log"

    fun isAppleLog(file: File): Boolean = LogTag.read(file) == appleLog

    /** The log a video was shot in (null: none, or one the app has no conversion for). */
    fun kind(file: File): Kind? = if (isAppleLog(file)) Kind.appleLog else when (SonyLog.gamut(file)) {
        SLog3.Gamut.cine -> Kind.sLog3Cine
        SLog3.Gamut.full -> Kind.sLog3Full
        null -> null
    }

    /** The new clips shot in LOG and which one (videos without a filter yet; a reused file is read once). */
    suspend fun logClips(clips: List<Clip>): Map<UUID, Kind> = withContext(Dispatchers.IO) {
        val known = HashMap<String, Optional<Kind>>()
        val found = LinkedHashMap<UUID, Kind>()
        for (c in clips) if (!c.still && c.filter == null) {
            known.getOrPut(c.mediaFile) { Optional.ofNullable(kind(Paths.mediaFile(c.mediaFile))) }.ifPresent { found[c.id] = it }
        }
        found
    }

    /** Works the conversions out before the first picture needs them (a moment of work, kept until the app ends). */
    suspend fun prepare(kinds: Collection<Kind>) = withContext(Dispatchers.Default) { for (k in kinds.toSet()) LUTLibrary.cube(k.filter) }
}

/** The log curve a movie's video track is tagged with (`logs`, which holds the name as text). Android's MediaExtractor
 *  doesn't say it: it only gives the usual transfer functions, and a LOG file says "unspecified" there. */
object LogTag {
    fun read(file: File): String? = VideoEntry.read(file).firstNotNullOfOrNull { it["logs"] }?.toString(Charsets.UTF_8)?.trim('\u0000', ' ')
}

/** How a movie describes a track (its sample entry): the name of the codec and the boxes inside, read from the file: moov >
 *  trak > mdia > minf > stbl > stsd. A sound track's entry is shorter than a video's, so nothing useful is found in it. */
class VideoEntry private constructor(val codec: String, private val boxes: Map<String, ByteArray>) {
    operator fun get(box: String): ByteArray? = boxes[box]

    companion object {
        /** Bytes a sample entry of a video has before its own boxes (ISO 14496-12 VisualSampleEntry, QuickTime the same). */
        private const val entryHead = 78L
        private val inside = setOf("moov", "trak", "mdia", "minf", "stbl")

        /** The first entry of every track, in the order of the file (empty: not a movie, or a broken one). */
        fun read(file: File): List<VideoEntry> {
            val out = ArrayList<VideoEntry>()
            runCatching { RandomAccessFile(file, "r").use { find(it, 0, it.length(), 0, out) } }
            return out
        }

        private fun find(f: RandomAccessFile, from: Long, to: Long, depth: Int, out: MutableList<VideoEntry>) {
            var at = from
            var boxes = 0
            while (at + 8 <= to && boxes++ < 4096 && depth < 8) {
                f.seek(at)
                var size = f.readInt().toLong() and 0xFFFFFFFFL
                val name = name(f)
                var head = 8L
                if (size == 1L) { size = f.readLong(); head = 16 }
                if (size == 0L) size = to - at
                if (size < head || size > to - at) return
                if (name in inside) find(f, at + head, at + size, depth + 1, out)
                else if (name == "stsd") entry(f, at + head + 8, at + size)?.let { out += it }
                at += size
            }
        }

        private fun entry(f: RandomAccessFile, from: Long, to: Long): VideoEntry? {
            if (from + 8 > to) return null
            f.seek(from)
            val end = minOf(to, from + (f.readInt().toLong() and 0xFFFFFFFFL))
            val codec = name(f)
            val boxes = HashMap<String, ByteArray>()
            var at = from + 8 + entryHead
            while (at + 8 <= end) {
                f.seek(at)
                val size = f.readInt().toLong() and 0xFFFFFFFFL
                val name = name(f)
                if (size < 8 || at + size > end) break
                // (codec settings and tags are small)
                if (name !in boxes) boxes[name] = ByteArray(minOf(size - 8, 65_536L).toInt()).also { f.readFully(it) }
                at += size
            }
            return VideoEntry(codec, boxes)
        }

        private fun name(f: RandomAccessFile) = ByteArray(4).also { f.readFully(it) }.toString(Charsets.ISO_8859_1)
    }
}
