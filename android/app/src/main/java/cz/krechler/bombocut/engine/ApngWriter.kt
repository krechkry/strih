// Writes an animated PNG (Create your own GIF, iOS GifMaker.apng: ImageIO does it there). Android has no APNG encoder,
// so the chunks are put together here: acTL (how many frames, loop for ever), then each frame's fcTL and its picture
// (IDAT for the first, fdAT for the rest), whole frames laid down as they are. The same format iOS writes and reads.
package cz.krechler.bombocut.engine

import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.util.zip.CRC32
import java.util.zip.Deflater
import java.util.zip.DeflaterOutputStream

/** A picture with see-through parts: 0xAARRGGBB per pixel (not premultiplied), row by row from the top-left. */
class ArgbImage(val w: Int, val h: Int, val px: IntArray) {
    fun crop(r: PixelBox): ArgbImage = ArgbImage(r.w, r.h, IntArray(r.w * r.h) { px[(r.y + it / r.w) * w + r.x + it % r.w] })
}

/** A box in whole pixels (y down). */
data class PixelBox(val x: Int, val y: Int, val w: Int, val h: Int) {
    val right: Int get() = x + w
    val bottom: Int get() = y + h
    fun union(o: PixelBox): PixelBox {
        val l = minOf(x, o.x); val t = minOf(y, o.y)
        return PixelBox(l, t, maxOf(right, o.right) - l, maxOf(bottom, o.bottom) - t)
    }
    fun contains(o: PixelBox): Boolean = o.x >= x && o.y >= y && o.right <= right && o.bottom <= bottom
}

object ApngWriter {
    /** `count` frames of `w` x `h` (`frame(i)` hands them over one by one), each shown `num` / `den` of a second. */
    fun write(count: Int, w: Int, h: Int, num: Int, den: Int, frame: (Int) -> ArgbImage): ByteArray {
        val file = ByteArrayOutputStream()
        val o = DataOutputStream(file)
        o.write(byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A))
        // 8 bits a channel, RGBA, sRGB
        o.chunk("IHDR") { writeInt(w); writeInt(h); write(byteArrayOf(8, 6, 0, 0, 0)) }
        o.chunk("sRGB") { writeByte(0) }
        o.chunk("acTL") { writeInt(count); writeInt(0) }
        var seq = 0
        for (i in 0 until count) {
            val f = frame(i)
            require(f.w == w && f.h == h) { "frame $i is ${f.w} x ${f.h}, not $w x $h" }
            o.chunk("fcTL") {
                writeInt(seq++); writeInt(w); writeInt(h); writeInt(0); writeInt(0)
                writeShort(num); writeShort(den)
                writeByte(0); writeByte(0)   // stays, and the next one replaces it whole (see-through parts too)
            }
            val data = pixels(f)
            if (i == 0) o.chunk("IDAT") { write(data) } else o.chunk("fdAT") { writeInt(seq++); write(data) }
        }
        o.chunk("IEND") {}
        return file.toByteArray()
    }

    private fun DataOutputStream.chunk(type: String, body: DataOutputStream.() -> Unit) {
        val b = ByteArrayOutputStream()
        DataOutputStream(b).body()
        val data = b.toByteArray(); val t = type.toByteArray(Charsets.US_ASCII)
        writeInt(data.size); write(t); write(data)
        writeInt(CRC32().apply { update(t); update(data) }.value.toInt())
    }

    /** The picture's rows, each with the PNG filter that leaves the smallest numbers, compressed. */
    private fun pixels(f: ArgbImage): ByteArray {
        val n = f.w * 4
        var up = ByteArray(n); var row = ByteArray(n)
        val tries = Array(5) { ByteArray(n) }
        val out = ByteArrayOutputStream(f.w * f.h)
        val d = Deflater(6)
        DeflaterOutputStream(out, d, 1 shl 14).use { z ->
            for (y in 0 until f.h) {
                for (x in 0 until f.w) {
                    // nothing there: one kind of nothing (it packs into almost no bytes)
                    val p = f.px[y * f.w + x].let { if (it ushr 24 == 0) 0 else it }
                    row[4 * x] = (p shr 16).toByte(); row[4 * x + 1] = (p shr 8).toByte(); row[4 * x + 2] = p.toByte(); row[4 * x + 3] = (p ushr 24).toByte()
                }
                val sums = IntArray(5)
                for (i in 0 until n) {
                    val v = row[i].toInt() and 0xFF; val b = up[i].toInt() and 0xFF
                    val a = if (i >= 4) row[i - 4].toInt() and 0xFF else 0
                    val c = if (i >= 4) up[i - 4].toInt() and 0xFF else 0
                    for (k in 0..4) {
                        val r = (v - when (k) { 0 -> 0; 1 -> a; 2 -> b; 3 -> (a + b) / 2; else -> paeth(a, b, c) }).toByte()
                        tries[k][i] = r
                        sums[k] += Math.abs(r.toInt())
                    }
                }
                val best = sums.indices.minByOrNull { sums[it] } ?: 0
                z.write(best); z.write(tries[best])
                val t = up; up = row; row = t
            }
        }
        d.end()
        return out.toByteArray()
    }

    private fun paeth(a: Int, b: Int, c: Int): Int {
        val p = a + b - c
        val pa = Math.abs(p - a); val pb = Math.abs(p - b); val pc = Math.abs(p - c)
        return if (pa <= pb && pa <= pc) a else if (pb <= pc) b else c
    }
}
