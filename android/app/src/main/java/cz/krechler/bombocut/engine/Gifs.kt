// Animated GIFs and animated PNGs (the dancing stickers) as picture layers (iOS 1.5 05 plays a GIF layer as a looping movie, GifVideo). Android-obdoba: the GIF
// stays a picture layer (the file as it came, the project still opens on the iPhone as a picture) and its frame at the
// layer's own time is drawn, looping, see-through parts kept. android.graphics.Movie reads the GIF and seeks in it.
@file:Suppress("DEPRECATION")
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Movie

object Gifs {
    private val movies = HashMap<String, Movie?>()
    private val frames = LinkedHashMap<Pair<String, Int>, Bitmap>()

    @Synchronized
    private fun movie(file: String): Movie? = movies.getOrPut(file) {
        if (!file.lowercase().endsWith(".gif")) return@getOrPut null
        runCatching { Movie.decodeFile(cz.krechler.bombocut.model.Paths.mediaFile(file).path) }.getOrNull()?.takeIf { it.duration() > 0 && it.width() > 0 }
    }

    private val apngs = HashMap<String, Apng?>()

    @Synchronized
    private fun apng(file: String): Apng? = apngs.getOrPut(file) {
        if (!file.lowercase().endsWith(".apng")) return@getOrPut null
        runCatching { Apng.read(cz.krechler.bombocut.model.Paths.mediaFile(file).readBytes()) }.getOrNull()
    }

    /** A GIF or APNG with more than one frame. */
    fun animated(file: String): Boolean = movie(file) != null || apng(file) != null

    /** How long one loop of it plays (seconds), null for a still picture. */
    fun loop(file: String): Double? = movie(file)?.duration()?.div(1000.0) ?: apng(file)?.length

    /** Its frame `ms` into the layer (looping); `loop`: the loop's exact length when known (a dance on the beat). */
    @Synchronized
    fun frame(file: String, ms: Int, loop: Double? = null): Bitmap? {
        apng(file)?.let { a ->
            val len = loop?.takeIf { it > 0.01 } ?: a.length
            var u = (ms / 1000.0 % len) / len * a.length
            for ((k, d) in a.delays.withIndex()) { if (u < d) return a.frames[k]; u -= d }
            return a.frames.last()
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
}
