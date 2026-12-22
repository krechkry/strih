// Animated PNG (the dancing stickers, iOS 1.5 06, are APNGs): Android has no APNG player, so the frames are taken
// apart here. Each frame's data (IDAT / fdAT) is put back into a small PNG of its own with the file's header and
// decoded by BitmapFactory, then laid onto the canvas the way the frame control says (region, dispose, blend).
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.nio.ByteBuffer
import java.util.zip.CRC32

class Apng(val frames: List<Bitmap>, val delays: List<Double>) {
    val length: Double get() = delays.sum()
    val bytes: Long get() = frames.sumOf { it.width.toLong() * it.height * 4 }

    /** The frame showing `t` seconds into the loop. */
    fun at(t: Double): Bitmap {
        var u = t
        for ((k, d) in delays.withIndex()) { if (u < d) return frames[k]; u -= d }
        return frames.last()
    }

    companion object {
        private val SIG = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A)

        private class Chunk(val type: String, val data: ByteArray)

        private fun chunks(b: ByteArray): List<Chunk> {
            val out = ArrayList<Chunk>()
            val buf = ByteBuffer.wrap(b)
            buf.position(8)
            while (buf.remaining() >= 12) {
                val n = buf.int
                val t = ByteArray(4).also { buf.get(it) }
                if (n < 0 || n > buf.remaining() - 4) break
                val d = ByteArray(n).also { buf.get(it) }
                buf.int
                out += Chunk(String(t, Charsets.US_ASCII), d)
            }
            return out
        }

        private fun DataOutputStream.chunk(type: String, data: ByteArray) {
            writeInt(data.size)
            val t = type.toByteArray(Charsets.US_ASCII)
            write(t); write(data)
            val crc = CRC32().apply { update(t); update(data) }
            writeInt(crc.value.toInt())
        }

        /** Whether a PNG file moves: its animation chunk comes before the picture (only the start of the file is read). */
        fun isAnimated(file: java.io.File): Boolean = runCatching {
            java.io.RandomAccessFile(file, "r").use { f ->
                val sig = ByteArray(8).also { f.readFully(it) }
                if (!sig.contentEquals(SIG)) return false
                while (true) {
                    val n = f.readInt()
                    val t = ByteArray(4).also { f.readFully(it) }
                    when (String(t, Charsets.US_ASCII)) { "acTL" -> return f.readInt() > 1; "IDAT", "IEND" -> return false }
                    if (n < 0) return false
                    f.seek(f.filePointer + n + 4)
                }
                @Suppress("UNREACHABLE_CODE") false
            }
        }.getOrDefault(false)

        /** The frames of an APNG, each the whole canvas, at most `maxSide` pixels and `most` of them; null when it isn't one. */
        fun read(bytes: ByteArray, maxSide: Int = 480, most: Int = Int.MAX_VALUE): Apng? {
            if (bytes.size < 8 || !bytes.copyOfRange(0, 8).contentEquals(SIG)) return null
            val all = chunks(bytes)
            val ihdr = all.firstOrNull { it.type == "IHDR" }?.data ?: return null
            if (all.none { it.type == "acTL" }) return null
            val w = ByteBuffer.wrap(ihdr).int; val h = ByteBuffer.wrap(ihdr, 4, 4).int
            val extras = all.takeWhile { it.type != "IDAT" && it.type != "fcTL" }.filter { it.type == "PLTE" || it.type == "tRNS" }
            val canvasBm = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
            val canvas = Canvas(canvasBm)
            val frames = ArrayList<Bitmap>(); val delays = ArrayList<Double>()
            val k = minOf(1.0, maxSide.toDouble() / maxOf(w, h))
            var i = 0
            while (i < all.size && frames.size < most) {
                val c = all[i]
                if (c.type != "fcTL") { i++; continue }
                val f = ByteBuffer.wrap(c.data)
                f.int
                val fw = f.int; val fh = f.int; val fx = f.int; val fy = f.int
                val dn = f.short.toInt() and 0xFFFF; val dd = (f.short.toInt() and 0xFFFF).let { if (it == 0) 100 else it }
                val dispose = c.data[24].toInt(); val blend = c.data[25].toInt()
                // the frame's data: the IDATs or fdATs right after its control
                val data = ByteArrayOutputStream()
                var j = i + 1
                while (j < all.size && all[j].type != "fcTL" && all[j].type != "IEND") {
                    if (all[j].type == "IDAT") data.write(all[j].data)
                    if (all[j].type == "fdAT") data.write(all[j].data, 4, all[j].data.size - 4)
                    j++
                }
                i = j
                val png = ByteArrayOutputStream()
                DataOutputStream(png).use { o ->
                    o.write(SIG)
                    val head = ihdr.copyOf().also { ByteBuffer.wrap(it).putInt(0, fw).putInt(4, fh) }
                    o.chunk("IHDR", head)
                    for (e in extras) o.chunk(e.type, e.data)
                    o.chunk("IDAT", data.toByteArray())
                    o.chunk("IEND", ByteArray(0))
                }
                val pic = BitmapFactory.decodeByteArray(png.toByteArray(), 0, png.size()) ?: continue
                val before = if (dispose == 2) canvasBm.copy(Bitmap.Config.ARGB_8888, false) else null
                val p = Paint().apply { if (blend == 0) xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC) }
                canvas.drawBitmap(pic, fx.toFloat(), fy.toFloat(), p)
                pic.recycle()
                frames += if (k < 1) Bitmap.createScaledBitmap(canvasBm, maxOf(1, (w * k).toInt()), maxOf(1, (h * k).toInt()), true)
                          else canvasBm.copy(Bitmap.Config.ARGB_8888, false)
                delays += GifVideo.playedDelay(dn.toDouble() / dd)
                when (dispose) {
                    1 -> canvas.drawRect(fx.toFloat(), fy.toFloat(), (fx + fw).toFloat(), (fy + fh).toFloat(), Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.CLEAR) })
                    2 -> before?.let { canvas.drawBitmap(it, 0f, 0f, Paint().apply { xfermode = PorterDuffXfermode(PorterDuff.Mode.SRC) }) }
                }
            }
            canvasBm.recycle()
            return if (frames.isEmpty()) null else Apng(frames, delays)
        }
    }
}
