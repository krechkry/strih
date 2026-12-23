package cz.krechler.bombocut

import cz.krechler.bombocut.engine.AnimatedWebp
import cz.krechler.bombocut.engine.Apng
import cz.krechler.bombocut.engine.ApngWriter
import cz.krechler.bombocut.engine.ArgbImage
import cz.krechler.bombocut.engine.GifFile
import cz.krechler.bombocut.engine.GifMaker
import cz.krechler.bombocut.engine.GifVideo
import cz.krechler.bombocut.engine.PixelBox
import cz.krechler.bombocut.engine.RgbImage
import cz.krechler.bombocut.model.MyGifs
import cz.krechler.bombocut.model.Paths
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.ByteBuffer
import java.nio.file.Files
import java.util.zip.CRC32
import java.util.zip.Inflater
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Create your own GIF (iOS GifMakerTests): the part's frames, the crop to where the subject is, the animated PNG. */
class GifMakerTest {
    /** A see-through frame with a red square at `r`. */
    private fun frame(r: PixelBox, w: Int = 100, h: Int = 80) = ArgbImage(w, h, IntArray(w * h) { i ->
        if (i % w in r.x until r.right && i / w in r.y until r.bottom) 0xFFFF0000.toInt() else 0 })
    private val empty = PixelBox(0, 0, 0, 0)

    @Test fun times() {
        assertEquals(15, GifMaker.times(2.0, 1.0).size)
        assertEquals(2.0, GifMaker.times(2.0, 1.0).first(), 0.0)
        assertEquals(75, GifMaker.times(0.0, 60.0).size)
        assertEquals(1, GifMaker.times(0.0, 0.0).size)
    }

    /** Footage of any frame rate gives the same number of frames, 15 a second. */
    @Test fun everyMomentGetsAFrame() {
        for (fps in listOf(10.0, 23.976, 24.0, 25.0, 29.97, 30.0, 60.0)) {
            val times = GifMaker.times(1.0, 2.0)
            var done = 0
            var worst = 0.0; var last = 0.9
            for (k in 0..(4 * fps).toInt()) {
                val t = k / fps
                if (t < 1.0 - 1e-4) continue
                val n = GifMaker.reached(times, done, t, t - last)
                last = t
                for (i in done until done + n) worst = maxOf(worst, Math.abs(times[i] - t))
                done += n
            }
            assertEquals("$fps", 30, done)
            assertTrue("$fps: $worst", worst <= 0.51 / fps)
        }
    }

    @Test fun boxCoversTheSubjectInEveryFrame() {
        val a = PixelBox(10, 5, 20, 30)
        assertEquals(a, GifMaker.opaqueBox(frame(a)))
        assertNull(GifMaker.opaqueBox(frame(empty)))
        val box = GifMaker.subjectBox(listOf(frame(a), frame(empty), frame(PixelBox(50, 40, 10, 10))).map { GifMaker.opaqueBox(it) }, 100, 80)!!
        assertTrue(box.contains(PixelBox(10, 5, 50, 45)))
        assertTrue(PixelBox(0, 0, 100, 80).contains(box))
        assertNull(GifMaker.subjectBox(listOf(null, null), 100, 80))
    }

    @Test fun cutKeepsTheSubjectOnly() {
        val img = RgbImage(40, 20, IntArray(800) { 0x336699 })
        val f = GifMaker.cut(img, FloatArray(800) { if (it % 40 < 20) 1f else 0f })
        assertEquals(0xFF336699.toInt(), f.px[10 * 40 + 5])
        assertEquals(0, f.px[10 * 40 + 35])
        val small = GifMaker.shrink(RgbImage(960, 540, IntArray(960 * 540) { if (it % 2 == 0) 0xFF0000 else 0x0000FF }), 480)
        assertEquals(480 to 270, small.w to small.h)
        assertEquals(0x7F007F, small.px[1234])
    }

    private class Chunk(val type: String, val data: ByteArray)
    private fun chunks(png: ByteArray): List<Chunk> {
        val b = ByteBuffer.wrap(png).also { it.position(8) }
        val out = ArrayList<Chunk>()
        while (b.hasRemaining()) {
            val n = b.int; val t = ByteArray(4).also { b.get(it) }; val d = ByteArray(n).also { b.get(it) }
            assertEquals(CRC32().apply { update(t); update(d) }.value.toInt(), b.int)
            out.add(Chunk(String(t), d))
        }
        return out
    }

    /** The PNG rows read back (all five filters), RGBA to 0xAARRGGBB. */
    private fun pixels(z: ByteArray, w: Int, h: Int): IntArray {
        val raw = ByteArray((w * 4 + 1) * h)
        Inflater().run { setInput(z); var n = 0; while (!finished()) n += inflate(raw, n, raw.size - n); assertEquals(raw.size, n) }
        val rows = Array(h) { IntArray(w * 4) }
        for (y in 0 until h) for (i in 0 until w * 4) {
            val a = if (i >= 4) rows[y][i - 4] else 0; val b = if (y > 0) rows[y - 1][i] else 0; val c = if (i >= 4 && y > 0) rows[y - 1][i - 4] else 0
            val p = a + b - c
            val paeth = listOf(a, b, c).minByOrNull { Math.abs(p - it) }!!
            val add = when (raw[y * (w * 4 + 1)].toInt()) { 0 -> 0; 1 -> a; 2 -> b; 3 -> (a + b) / 2; else -> paeth }
            rows[y][i] = (raw[y * (w * 4 + 1) + 1 + i] + add) and 0xFF
        }
        return IntArray(w * h) { val r = rows[it / w]; val i = it % w * 4; (r[i + 3] shl 24) or (r[i] shl 16) or (r[i + 1] shl 8) or r[i + 2] }
    }

    @Test fun animatedPngLoopsAndKeepsEveryPixel() {
        // squares, and a soft many-colored one, so every filter gets its turn
        val soft = ArgbImage(40, 30, IntArray(1200) { i -> val x = i % 40; val y = i / 40; ((x * 6 + 10) shl 24) or ((x * y % 256) shl 16) or ((y * 8) shl 8) or (255 - x * 5) })
        val frames = (0 until 3).map { frame(PixelBox(10 * it, 0, 10, 10), 40, 30) } + soft
        val data = ApngWriter.write(4, 40, 30, 1, GifMaker.FPS) { frames[it] }
        val c = chunks(data)
        assertEquals(listOf("IHDR", "sRGB", "acTL", "fcTL", "IDAT", "fcTL", "fdAT", "fcTL", "fdAT", "fcTL", "fdAT", "IEND"), c.map { it.type })
        assertEquals(4L shl 32, ByteBuffer.wrap(c[2].data).long)   // 4 frames, for ever
        // fcTL and fdAT count up together
        assertEquals((0..6).toList(), c.filter { it.type == "fcTL" || it.type == "fdAT" }.map { ByteBuffer.wrap(it.data).int })
        for (f in c.filter { it.type == "fcTL" }) assertEquals(1 to 15, ByteBuffer.wrap(f.data, 20, 4).let { it.short.toInt() to it.short.toInt() })
        val pics = c.filter { it.type == "IDAT" }.map { it.data } + c.filter { it.type == "fdAT" }.map { it.data.copyOfRange(4, it.data.size) }
        pics.forEachIndexed { i, z -> assertArrayEquals("frame $i", frames[i].px, pixels(z, 40, 30)) }
        val f = File.createTempFile("made-", ".png")
        try { f.writeBytes(data); assertTrue(Apng.isAnimated(f)) } finally { f.delete() }
    }

    /** iOS GifTests testStartLengthIsWholeLoops, testTinyDelaysPlayLikeBrowsers. */
    @Test fun loopsAndDelays() {
        assertEquals(2.1, GifVideo.startLength(0.7, 2.0, 60.0), 1e-9)
        assertEquals(3.2, GifVideo.startLength(3.2, 2.0, 60.0), 1e-9)
        assertEquals(1.4, GifVideo.startLength(0.7, 2.0, 1.5), 1e-9)
        assertEquals(1.0, GifVideo.startLength(3.0, 2.0, 1.0), 1e-9)
        assertEquals(listOf(0.1, 0.1, 0.1, 0.04), listOf(null, 0.0, 0.01, 0.04).map { GifVideo.playedDelay(it) })
    }

    /** A GIF's blocks: a color table, frames with a delay each, nothing real in them. */
    private fun gif(vararg delays: Int): ByteArray = ByteArrayOutputStream().apply {
        write("GIF89a".toByteArray()); write(byteArrayOf(4, 0, 4, 0, 0x80.toByte(), 0, 0)); write(ByteArray(6))
        for (d in delays) {
            write(byteArrayOf(0x21, 0xF9.toByte(), 4, 0, d.toByte(), (d shr 8).toByte(), 0, 0))
            write(byteArrayOf(0x2C, 0, 0, 0, 0, 4, 0, 4, 0, 0, 2, 3, 0x21, 0x2C, 0x3B, 0))
        }
        write(0x3B)
    }.toByteArray()

    @Test fun gifFramesAndTheirDelays() {
        assertEquals(1, GifFile.read(gif(0))!!.frames)
        val g = GifFile.read(gif(0, 1, 7, 300))!!
        assertEquals(4, g.frames)
        assertArrayEquals(gif(10, 10, 7, 300), g.bytes)
        assertNull(GifFile.read("not a gif, not at all".toByteArray()))
    }

    @Test fun animatedWebpFrames() {
        fun le(v: Int, n: Int) = ByteArray(n) { (v ushr (8 * it)).toByte() }
        fun chunk(name: String, d: ByteArray) = name.toByteArray() + le(d.size, 4) + d + ByteArray(d.size and 1)
        fun file(vararg c: ByteArray): ByteArray { val b = c.fold(ByteArray(0)) { a, x -> a + x }; return "RIFF".toByteArray() + le(b.size + 4, 4) + "WEBP".toByteArray() + b }
        fun anmf(x: Int, y: Int, w: Int, h: Int, ms: Int, flags: Int, inner: ByteArray) =
            chunk("ANMF", le(x / 2, 3) + le(y / 2, 3) + le(w - 1, 3) + le(h - 1, 3) + le(ms, 3) + byteArrayOf(flags.toByte()) + inner)
        val head = le(0x12, 4) + le(99, 3) + le(79, 3)
        val p = AnimatedWebp.parts(file(chunk("VP8X", head), chunk("ANIM", ByteArray(6)),
            anmf(0, 0, 100, 80, 70, 0, chunk("VP8L", byteArrayOf(1, 2, 3))),
            anmf(10, 20, 30, 40, 100, 3, chunk("ALPH", byteArrayOf(4, 5)) + chunk("VP8 ", byteArrayOf(6)))))!!
        assertEquals(100 to 80, p.w to p.h)
        assertEquals(listOf(0.07, 0.1), p.frames.map { it.delay })
        assertArrayEquals(file(chunk("VP8L", byteArrayOf(1, 2, 3))), p.frames[0].webp)
        val f = p.frames[1]
        assertEquals(listOf(10, 20, 30, 40), listOf(f.x, f.y, f.w, f.h))
        assertTrue(f.clearAfter && f.replace)
        assertArrayEquals(file(chunk("VP8X", le(0x10, 4) + le(29, 3) + le(39, 3)), chunk("ALPH", byteArrayOf(4, 5)), chunk("VP8 ", byteArrayOf(6))), f.webp)
        // a still one is an ordinary picture
        assertNull(AnimatedWebp.parts(file(chunk("VP8X", le(0x10, 4) + le(99, 3) + le(79, 3)), chunk("VP8L", ByteArray(20)))))
    }

    /** iOS MyGifsTests: kept outside the projects, there after a restart, can be deleted. */
    @Test fun keptDeletedAndThereNextTime() {
        val tmp = Files.createTempDirectory("mygifs").toFile()
        val before = runCatching { Paths.docs }.getOrNull()
        try {
            Paths.docs = tmp
            val folder = File(tmp, "MyGIFs")
            val lib = MyGifs(folder) { true }
            assertTrue(lib.items.isEmpty())
            assertNull(lib.add("not a picture".toByteArray()))
            assertNull("a broken file", MyGifs(folder) { false }.add(gif(5, 5)))

            val a = lib.add(gif(5, 5))!!
            val b = lib.add(ApngWriter.write(1, 4, 4, 1, 15) { frame(empty, 4, 4) }, made = true)!!
            assertTrue(b.made)
            assertFalse(a.made)
            assertEquals("gif" to "png", a.file.extension to b.file.extension)
            assertTrue(MyGifs.isMade(b.id))
            assertEquals("newest first", b.id, lib.items.first().id)
            assertEquals("webp", MyGifs.kind("RIFF....WEBPVP8X".toByteArray()))

            // another launch (another project) finds them
            assertEquals(2, MyGifs(folder) { true }.items.size)

            // a copy goes into the project's media: deleting the GIF here leaves it there
            val media = MyGifs.copyToMedia(a)
            assertNotNull(media)
            lib.delete(a)
            assertEquals(listOf(b.id), lib.items.map { it.id })
            assertEquals(1, MyGifs(folder) { true }.items.size)
            assertTrue(media!!.exists() && media.parentFile == Paths.media)
        } finally {
            before?.let { Paths.docs = it }
            tmp.deleteRecursively()
        }
    }
}
