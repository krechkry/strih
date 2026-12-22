// A GIF file's blocks, looked through before android.graphics.Movie gets it: how many pictures are in it (one is a still
// picture, not an animation) and each one's delay, with none or a tiny one made a tenth of a second, as browsers and the
// iPhone play it (iOS GifLoop.playedDelay). Movie would run such a GIF through in a blink.
package cz.krechler.bombocut.engine

object GifFile {
    class Info(val bytes: ByteArray, val frames: Int)

    fun read(file: ByteArray): Info? {
        if (file.size < 13 || String(file, 0, 4, Charsets.US_ASCII) != "GIF8") return null
        val b = file.copyOf()
        fun at(i: Int) = if (i < b.size) b[i].toInt() and 0xFF else 0
        fun table(flags: Int) = if (flags and 0x80 != 0) 3 * (2 shl (flags and 7)) else 0
        // the data pieces after a block, each with its length in front, up to an empty one
        fun after(start: Int): Int { var i = start; while (at(i) != 0) i += at(i) + 1; return i + 1 }
        var i = 13 + table(at(10))
        var frames = 0
        while (i < b.size) when (at(i)) {
            0x21 -> {
                if (at(i + 1) == 0xF9 && at(i + 2) >= 4 && i + 5 < b.size) {
                    val d = at(i + 4) or (at(i + 5) shl 8)
                    val played = Math.round(GifVideo.playedDelay(d / 100.0) * 100).toInt()
                    b[i + 4] = played.toByte(); b[i + 5] = (played shr 8).toByte()
                }
                i = after(i + 2)
            }
            0x2C -> { frames++; i = after(i + 10 + table(at(i + 9)) + 1) }
            else -> break
        }
        return if (frames > 0) Info(b, frames) else null
    }

    /** The file ready to play; null when it doesn't move. */
    @Suppress("DEPRECATION")
    fun movie(f: java.io.File): android.graphics.Movie? = runCatching {
        val g = read(f.readBytes())?.takeIf { it.frames > 1 } ?: return null
        android.graphics.Movie.decodeByteArray(g.bytes, 0, g.bytes.size)?.takeIf { it.duration() > 0 && it.width() > 0 && it.height() > 0 }
    }.getOrNull()
}
