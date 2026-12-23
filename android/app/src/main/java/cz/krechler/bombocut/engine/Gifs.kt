// Animated GIFs, animated PNGs (the dancing stickers, Create your own) and animated WebPs as picture layers (iOS 1.5 05
// plays a GIF layer as a looping movie, GifVideo). Android-obdoba: the file stays a picture layer as it came (the
// project still opens on the iPhone, as a picture) and its frame at the layer's own time is drawn, looping, see-through
// parts kept. android.graphics.Movie reads a GIF and seeks in it; the other two are taken apart into frames.
@file:Suppress("DEPRECATION")
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Movie
import java.io.File

object Gifs {
    private val movies = HashMap<String, Movie?>()
    private val frames = LinkedHashMap<Pair<String, Int>, Bitmap>()

    @Synchronized
    private fun movie(file: String): Movie? = movies.getOrPut(file) {
        if (!file.lowercase().endsWith(".gif")) return@getOrPut null
        GifFile.movie(cz.krechler.bombocut.model.Paths.mediaFile(file))
    }

    /** The files that move, by name (a still PNG stays an ordinary picture), and the frames of the ones used last. */
    private val moving = HashMap<String, Boolean>()
    private val apngs = LinkedHashMap<String, Apng>(8, 0.75f, true)
    private const val KEPT_BYTES = 200L * 1024 * 1024

    @Synchronized
    private fun apng(file: String): Apng? {
        apngs[file]?.let { return it }
        if (moving[file] == false) return null
        val f = cz.krechler.bombocut.model.Paths.mediaFile(file)
        val a = runCatching { if (animatedPicture(f)) read(f, 480) else null }.getOrNull()
        moving[file] = a != null
        a ?: return null
        // a few GIFs in a project are fine, many big ones are read again when they come back
        apngs[file] = a
        val it = apngs.entries.iterator()
        while (apngs.size > 1 && apngs.values.sumOf { p -> p.bytes } > KEPT_BYTES && it.hasNext()) { it.next(); it.remove() }
        return a
    }

    /** An animated PNG or WebP (a GIF goes through Movie). */
    private fun animatedPicture(f: File): Boolean = when (f.extension.lowercase()) {
        "png", "apng" -> Apng.isAnimated(f)
        "webp" -> true   // (reading it says)
        else -> false
    }

    private fun read(f: File, side: Int, most: Int = Int.MAX_VALUE): Apng? =
        if (f.extension.lowercase() == "webp") AnimatedWebp.read(f.readBytes(), side, most) else Apng.read(f.readBytes(), side, most)

    /** A GIF, APNG or WebP with more than one frame. */
    fun animated(file: String): Boolean = movie(file) != null || apng(file) != null

    /** How long one loop of it plays (seconds), null for a still picture. */
    fun loop(file: String): Double? = movie(file)?.duration()?.div(1000.0) ?: apng(file)?.length

    /** Its frame `ms` into the layer (looping); `loop`: the loop's exact length when known (a dance on the beat). */
    @Synchronized
    fun frame(file: String, ms: Int, loop: Double? = null): Bitmap? {
        apng(file)?.let { a ->
            val len = loop?.takeIf { it > 0.01 } ?: a.length
            return a.at((ms / 1000.0 % len) / len * a.length)
        }
        val m = movie(file) ?: return null
        val at = ms % m.duration()
        frames[file to at]?.let { return it }
        val b = Bitmap.createBitmap(m.width(), m.height(), Bitmap.Config.ARGB_8888)
        m.setTime(at)
        m.draw(Canvas(b), 0f, 0f)
        frames[file to at] = b
        while (frames.size > 120) frames.remove(frames.keys.first())
        return b
    }

    /** A small moving copy of any picture file for a tile (iOS AnimatedFileTile: at most 150 frames, 220 px); a still
     *  picture is one frame. */
    fun tile(f: File, side: Int = 220): Apng? = runCatching {
        if (f.extension.lowercase() == "gif") GifFile.movie(f)?.let { m ->
            val n = Math.round(m.duration() / 1000.0 * 15).toInt().coerceIn(1, 150)
            val k = minOf(1f, side.toFloat() / maxOf(m.width(), m.height()))
            val pics = (0 until n).map { i ->
                val b = Bitmap.createBitmap(maxOf(1, (m.width() * k).toInt()), maxOf(1, (m.height() * k).toInt()), Bitmap.Config.ARGB_8888)
                m.setTime((i.toLong() * m.duration() / n).toInt())
                m.draw(Canvas(b).apply { scale(k, k) }, 0f, 0f)
                b
            }
            return Apng(pics, pics.map { m.duration() / 1000.0 / n })
        }
        (if (animatedPicture(f)) read(f, side, 150) else null) ?: still(f, side)
    }.getOrNull()

    private fun still(f: File, side: Int): Apng? {
        val b = android.graphics.ImageDecoder.decodeBitmap(android.graphics.ImageDecoder.createSource(f)) { d, info, _ ->
            d.allocator = android.graphics.ImageDecoder.ALLOCATOR_SOFTWARE
            val k = minOf(1.0, side.toDouble() / maxOf(info.size.width, info.size.height))
            d.setTargetSize(maxOf(1, (info.size.width * k).toInt()), maxOf(1, (info.size.height * k).toInt()))
        }
        return Apng(listOf(b), listOf(1.0))
    }
}
