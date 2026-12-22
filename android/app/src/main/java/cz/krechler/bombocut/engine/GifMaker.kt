// Ported from Bombocut/Engine/GifMaker.swift (iOS 1.5 26), "like Instagram's own stickers": a part of a video with its
// subject cut out of every frame, by the same bundled models as the Mask panel (People or Main subject, on the phone,
// offline). The result is an animated PNG (full see-through edges, unlike a GIF's on / off ones), cropped to where the
// subject moves, kept in Mine (MyGifs) and used like any GIF.
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import cz.krechler.bombocut.model.MaskMath
import cz.krechler.bombocut.model.SubjectMask
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.File
import java.util.zip.Deflater
import java.util.zip.Inflater
import kotlin.math.roundToInt

object GifMaker {
    const val FPS = 15
    const val MAX_LENGTH = 5.0
    const val MAX_SIDE = 480

    /** What went wrong, as the panel says it (English, translated with `loc`). */
    class Failure(message: String) : Exception(message) {
        companion object {
            val noVideo get() = Failure("This video can't be opened.")
            val nothingFound get() = Failure("Nothing to cut out was found in this part. Try another part or Main subject.")
            const val CANT_WRITE = "The GIF couldn't be saved."
        }
    }

    /** The frame times of a part: `FPS` a second from `start`, `length` long (at most `MAX_LENGTH`), at least one. */
    fun times(start: Double, length: Double): List<Double> =
        List(maxOf(1, (minOf(length, MAX_LENGTH) * FPS).roundToInt())) { start + it.toDouble() / FPS }

    /** How many of `times` (from the `done`-th on) the frame at `t` is the nearest one for; `gap`: how long after the
     *  frame before it (the next one comes about as much later). Slow footage gives one frame more than once. */
    fun reached(times: List<Double>, done: Int, t: Double, gap: Double): Int {
        var k = done
        while (k < times.size && t >= times[k] - minOf(gap, 1.0 / FPS) / 2 - 1e-6) k++
        return k - done
    }

    /** The bounding box of the pixels that are clearly there (alpha over about 6 %); null when there are none. */
    fun opaqueBox(f: ArgbImage): PixelBox? {
        var x0 = f.w; var y0 = f.h; var x1 = -1; var y1 = -1
        for (y in 0 until f.h) for (x in 0 until f.w) if (f.px[y * f.w + x] ushr 24 > 16) {
            if (x < x0) x0 = x; if (x > x1) x1 = x; if (y < y0) y0 = y; if (y > y1) y1 = y
        }
        return if (x1 < x0) null else PixelBox(x0, y0, x1 - x0 + 1, y1 - y0 + 1)
    }

    /** Where anything is in any frame (`boxes`: each frame's opaqueBox), with a little room; null when all are empty. */
    fun subjectBox(boxes: List<PixelBox?>, w: Int, h: Int): PixelBox? {
        val b = boxes.filterNotNull().reduceOrNull { a, c -> a.union(c) } ?: return null
        val pad = (maxOf(b.w, b.h) * 0.04).roundToInt()
        val l = maxOf(0, b.x - pad); val t = maxOf(0, b.y - pad)
        return PixelBox(l, t, minOf(w, b.right + pad) - l, minOf(h, b.bottom + pad) - t)
    }

    /** The frame with only its subject left: the mask (0...1, the frame's size) as its alpha. */
    fun cut(img: RgbImage, mask: FloatArray): ArgbImage {
        // the soft hair of edge iOS puts on every Vision mask (SubjectMasker.fitted: sigma 1.5)
        val m = MaskMath.blur(mask, img.w, img.h, 1.5)
        return ArgbImage(img.w, img.h, IntArray(img.px.size) { i ->
            val a = (m[i] * 255 + 0.5f).toInt().coerceIn(0, 255)
            if (a == 0) 0 else (a shl 24) or (img.px[i] and 0xFFFFFF)
        })
    }

    /** `img` made smaller, at most `side` pixels, each pixel the average of the ones under it. */
    fun shrink(img: RgbImage, side: Int): RgbImage {
        val s = side.toDouble() / maxOf(img.w, img.h)
        if (s >= 1) return img
        val w = maxOf(1, (img.w * s).roundToInt()); val h = maxOf(1, (img.h * s).roundToInt())
        return RgbImage(w, h, IntArray(w * h) { i ->
            val x = i % w; val y = i / w
            val xa = x * img.w / w; val xb = maxOf(xa + 1, (x + 1) * img.w / w)
            val ya = y * img.h / h; val yb = maxOf(ya + 1, (y + 1) * img.h / h)
            var r = 0; var g = 0; var b = 0
            for (yy in ya until yb) for (xx in xa until xb) {
                val p = img.px[yy * img.w + xx]
                r += (p shr 16) and 0xFF; g += (p shr 8) and 0xFF; b += p and 0xFF
            }
            val n = (xb - xa) * (yb - ya)
            ((r / n) shl 16) or ((g / n) shl 8) or (b / n)
        })
    }

    /** The frame of the video at `t` with its subject cut out, for the panel; null when there is no frame there. A
     *  frame where nothing is found comes back see-through. */
    suspend fun preview(context: Context, video: File, t: Double, kind: SubjectMask.Kind): Bitmap? = withContext(Dispatchers.Default) {
        val img = runCatching { FrameReader.firstRgb(video, t, MAX_SIDE * 2) }.getOrNull()?.let { shrink(it, MAX_SIDE) } ?: return@withContext null
        val f = Matter.open(context, kind).use { cut(img, it.mask(img)) }
        ensureActive()
        Bitmap.createBitmap(f.px, f.w, f.h, Bitmap.Config.ARGB_8888)
    }

    /** The animated PNG of the part of `video` from `start`, `length` long, with `kind` cut out. */
    suspend fun make(context: Context, video: File, start: Double, length: Double, kind: SubjectMask.Kind,
                     progress: (Double) -> Unit): ByteArray = withContext(Dispatchers.Default) {
        val times = times(start, length)
        // the frames wait packed (75 of them open would be 70 MB)
        val frames = ArrayList<ByteArray>(); val boxes = ArrayList<PixelBox?>()
        var w = 0; var h = 0; var last = start - 1.0 / FPS
        try {
            Matter.open(context, kind).use { m ->
                // twice the size, then averaged down: small and clean, like iOS's generator
                FrameReader.readRgb(video, start, times.last() + 1.0 / FPS, MAX_SIDE * 2, 3.0 * FPS) { t, big ->
                    val n = reached(times, frames.size, t, t - last)
                    last = t
                    if (n == 0) return@readRgb
                    val img = shrink(big, MAX_SIDE)
                    val f = cut(img, m.mask(img))
                    w = f.w; h = f.h
                    val packed = pack(f); val box = opaqueBox(f)
                    repeat(n) { frames.add(packed); boxes.add(box) }
                    progress(frames.size.toDouble() / times.size)
                }
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "GIF from a video failed", e)
            throw Failure.noVideo
        }
        ensureActive()
        if (frames.isEmpty()) throw Failure.noVideo
        val box = subjectBox(boxes, w, h) ?: throw Failure.nothingFound
        ApngWriter.write(frames.size, box.w, box.h, 1, FPS) { i -> ensureActive(); unpack(frames[i], w, h).crop(box) }
    }

    private fun pack(f: ArgbImage): ByteArray {
        val raw = java.nio.ByteBuffer.allocate(f.px.size * 4).also { it.asIntBuffer().put(f.px) }.array()
        val out = java.io.ByteArrayOutputStream()
        val d = Deflater(Deflater.BEST_SPEED)
        java.util.zip.DeflaterOutputStream(out, d, 1 shl 14).use { it.write(raw) }
        d.end()
        return out.toByteArray()
    }

    private fun unpack(b: ByteArray, w: Int, h: Int): ArgbImage {
        val raw = ByteArray(w * h * 4)
        Inflater().run { setInput(b); var n = 0; while (n < raw.size && !finished()) n += inflate(raw, n, raw.size - n); end() }
        return ArgbImage(w, h, IntArray(w * h).also { java.nio.ByteBuffer.wrap(raw).asIntBuffer().get(it) })
    }
}
