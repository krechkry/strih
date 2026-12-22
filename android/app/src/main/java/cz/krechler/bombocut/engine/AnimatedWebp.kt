// Animated WebP (an own GIF in Mine can be one, iOS reads it with ImageIO): Android plays them but gives no single
// frame, so the file is taken apart like an animated PNG (Apng.kt). Each frame (ANMF) becomes a small WebP of its own,
// decoded by BitmapFactory and laid onto the canvas the way its flags say.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import java.io.ByteArrayOutputStream

object AnimatedWebp {
    class Frame(val x: Int, val y: Int, val w: Int, val h: Int, val delay: Double, val clearAfter: Boolean, val replace: Boolean, val webp: ByteArray)
    class Parts(val w: Int, val h: Int, val frames: List<Frame>)

    private fun le(b: ByteArray, at: Int, n: Int): Int { var v = 0; for (i in 0 until n) v = v or ((b[at + i].toInt() and 0xFF) shl (8 * i)); return v }
    private fun put(o: ByteArrayOutputStream, v: Int, n: Int) { for (i in 0 until n) o.write((v ushr (8 * i)) and 0xFF) }

    /** The RIFF pieces between `from` and `to`: name, where the data starts, how long. */
    private fun chunks(b: ByteArray, from: Int, to: Int): List<Triple<String, Int, Int>> {
        val out = ArrayList<Triple<String, Int, Int>>()
        var i = from
        while (i + 8 <= to) {
            val n = le(b, i + 4, 4)
            if (n < 0 || n > to - i - 8) break
            out.add(Triple(String(b, i, 4, Charsets.US_ASCII), i + 8, n))
            i += 8 + n + (n and 1)
        }
        return out
    }

    /** The frames as they are in the file; null when it isn't an animated WebP. */
    fun parts(b: ByteArray): Parts? {
        if (b.size < 30 || String(b, 0, 4, Charsets.US_ASCII) != "RIFF" || String(b, 8, 4, Charsets.US_ASCII) != "WEBP") return null
        val all = chunks(b, 12, b.size)
        val head = all.firstOrNull { it.first == "VP8X" && it.third >= 10 } ?: return null
        if (b[head.second].toInt() and 0x02 == 0) return null
        val frames = all.filter { it.first == "ANMF" && it.third > 16 }.mapNotNull { (_, at, n) ->
            val w = le(b, at + 6, 3) + 1; val h = le(b, at + 9, 3) + 1
            val inner = chunks(b, at + 16, at + n)
            val pic = inner.firstOrNull { it.first == "VP8 " || it.first == "VP8L" } ?: return@mapNotNull null
            val alpha = inner.firstOrNull { it.first == "ALPH" }?.takeIf { pic.first == "VP8 " }
            val body = ByteArrayOutputStream()
            fun chunk(name: String, data: ByteArray) {
                body.write(name.toByteArray(Charsets.US_ASCII)); put(body, data.size, 4); body.write(data)
                if (data.size and 1 == 1) body.write(0)
            }
            fun bytes(c: Triple<String, Int, Int>) = b.copyOfRange(c.second, c.second + c.third)
            if (alpha != null) {
                chunk("VP8X", ByteArrayOutputStream().also { put(it, 0x10, 4); put(it, w - 1, 3); put(it, h - 1, 3) }.toByteArray())
                chunk("ALPH", bytes(alpha))
            }
            chunk(pic.first, bytes(pic))
            val file = ByteArrayOutputStream()
            file.write("RIFF".toByteArray()); put(file, body.size() + 4, 4); file.write("WEBP".toByteArray()); file.write(body.toByteArray())
            val flags = b[at + 15].toInt()
            Frame(le(b, at, 3) * 2, le(b, at + 3, 3) * 2, w, h, le(b, at + 12, 3) / 1000.0, flags and 1 != 0, flags and 2 != 0, file.toByteArray())
        }
        return Parts(le(b, head.second + 4, 3) + 1, le(b, head.second + 7, 3) + 1, frames).takeIf { frames.isNotEmpty() }
    }

    /** The frames, each the whole canvas, at most `maxSide` pixels and `most` of them. */
    fun read(bytes: ByteArray, maxSide: Int = 480, most: Int = Int.MAX_VALUE): Apng? {
        val p = parts(bytes) ?: return null
        val canvasBm = Bitmap.createBitmap(p.w, p.h, Bitmap.Config.ARGB_8888)
        val canvas = Canvas(canvasBm)
        val k = minOf(1.0, maxSide.toDouble() / maxOf(p.w, p.h))
        val frames = ArrayList<Bitmap>(); val delays = ArrayList<Double>()
        for (f in p.frames.take(most)) {
            val pic = BitmapFactory.decodeByteArray(f.webp, 0, f.webp.size) ?: continue
            canvas.drawBitmap(pic, f.x.toFloat(), f.y.toFloat(), Paint().apply { if (f.replace) xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC) })
            pic.recycle()
            frames += if (k < 1) Bitmap.createScaledBitmap(canvasBm, maxOf(1, (p.w * k).toInt()), maxOf(1, (p.h * k).toInt()), true)
                      else canvasBm.copy(Bitmap.Config.ARGB_8888, false)
            delays += GifVideo.playedDelay(f.delay)
            if (f.clearAfter) canvas.drawRect(f.x.toFloat(), f.y.toFloat(), (f.x + f.w).toFloat(), (f.y + f.h).toFloat(),
                                              Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR) })
        }
        canvasBm.recycle()
        return if (frames.isEmpty()) null else Apng(frames, delays)
    }
}
