package cz.krechler.bombocut

import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.LogFootage
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.MovColor
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream

/** LOG footage on import: reading the colour tags of a .mov / .mp4, which clips, the setting. */
class LogFootageTest {
    private fun box(type: String, vararg body: ByteArray): ByteArray {
        val inner = body.fold(ByteArray(0)) { a, b -> a + b }
        val out = ByteArrayOutputStream()
        val n = inner.size + 8
        out.write(byteArrayOf((n ushr 24).toByte(), (n ushr 16).toByte(), (n ushr 8).toByte(), n.toByte()))
        out.write(type.toByteArray(Charsets.ISO_8859_1)); out.write(inner)
        return out.toByteArray()
    }
    private fun u16(v: Int) = byteArrayOf((v ushr 8).toByte(), v.toByte())
    private fun colr(kind: String, p: Int, t: Int, m: Int) = box("colr", kind.toByteArray(Charsets.ISO_8859_1), u16(p), u16(t), u16(m))

    /** A file with one video track: `codec` sample entry, depth 24, its extra boxes. */
    private fun movie(codec: String, vararg extra: ByteArray, handler: String = "vide", mdatFirst: Boolean = false): ByteArray {
        val visual = ByteArray(78).also { val d = u16(24); it[74] = d[0]; it[75] = d[1] }
        val entry = box(codec, visual, *extra)
        val stsd = box("stsd", ByteArray(4), byteArrayOf(0, 0, 0, 1), entry)
        val hdlr = box("hdlr", ByteArray(8), handler.toByteArray(Charsets.ISO_8859_1), ByteArray(12))
        val trak = box("trak", box("tkhd", ByteArray(20)), box("mdia", box("mdhd", ByteArray(24)), hdlr, box("minf", box("stbl", stsd))))
        val moov = box("moov", box("mvhd", ByteArray(100)), trak)
        val ftyp = box("ftyp", "qt  ".toByteArray(), ByteArray(4))
        val mdat = box("mdat", ByteArray(500))
        return if (mdatFirst) ftyp + mdat + moov else ftyp + moov + mdat
    }

    private fun tags(b: ByteArray) = MovColor.read(MovColor.Bytes(b))

    @Test fun readsTheColourBox() {
        val t = tags(movie("apch", colr("nclc", 9, 2, 9)))!!
        assertEquals("apch", t.codec)
        assertEquals(24, t.depth)
        assertEquals(9, t.primaries); assertEquals(2, t.transfer); assertEquals(9, t.matrix)
        assertTrue(t.looksAppleLog)
    }

    @Test fun moovAtTheEnd() = assertTrue(tags(movie("hvc1", colr("nclx", 9, 2, 9), mdatFirst = true))!!.looksAppleLog)

    @Test fun normalAndHdrVideoIsNotLog() {
        assertFalse(tags(movie("hvc1", colr("nclx", 1, 1, 1)))!!.looksAppleLog)     // BT.709
        assertFalse(tags(movie("hvc1", colr("nclx", 9, 18, 9)))!!.looksAppleLog)    // HLG (iPhone HDR)
        assertFalse(tags(movie("hvc1", colr("nclx", 9, 16, 9)))!!.looksAppleLog)    // PQ / HDR10
        assertFalse(tags(movie("avc1"))!!.looksAppleLog)                             // no colour box at all
    }

    @Test fun theAppleLogName() {
        val named = box("xlog", "com.apple.AppleLog".toByteArray())
        assertTrue(tags(movie("apch", colr("nclc", 1, 1, 1), named))!!.looksAppleLog)
        // Apple Log 2 is another curve: not converted (as on iOS)
        val two = box("xlog", "AppleLog2".toByteArray())
        assertFalse(tags(movie("apch", colr("nclc", 9, 2, 9), two))!!.looksAppleLog)
    }

    /** The video sample entry's own boxes of an iPhone 16 Pro Apple Log clip (ProRes 422 HQ, iOS 27), byte for byte. */
    @Test fun realIPhoneSampleEntry() {
        val colrBytes = byteArrayOf(0, 0, 0, 0x12) + "colrnclc".toByteArray() + byteArrayOf(0, 9, 0, 2, 0, 9)
        val fiel = byteArrayOf(0, 0, 0, 0x0a) + "fiel".toByteArray() + byteArrayOf(1, 0)
        val logs = byteArrayOf(0, 0, 0, 0x23) + "logs".toByteArray() + "com.apple.rec2020.apple-log".toByteArray()
        val t = tags(movie("apch", colrBytes, fiel, logs, ByteArray(4), mdatFirst = true))!!
        assertTrue(t.appleLogName)
        assertEquals(9, t.primaries); assertEquals(2, t.transfer); assertEquals(9, t.matrix)
        assertTrue(t.looksAppleLog)
        // the name alone is enough, whatever the colour box says
        assertTrue(tags(movie("apch", colr("nclc", 1, 1, 1), logs))!!.looksAppleLog)
        // a guess at Apple Log 2's name: not converted
        val logs2 = box("logs", "com.apple.rec2020.apple-log-2".toByteArray())
        assertFalse(tags(movie("apch", colr("nclc", 9, 2, 9), logs2))!!.looksAppleLog)
    }

    @Test fun notAMovie() {
        assertNull(tags(ByteArray(100) { 7 }))
        assertNull(tags(movie("mp4a", handler = "soun")))
        assertNull(tags(ByteArray(0)))
    }

    @Test fun whichClips() {
        val a = Clip.new("A.mov", 5.0)
        val a2 = Clip.new("A.mov", 5.0)
        val b = Clip.new("B.mov", 5.0)
        val graded = Clip.new("A.mov", 5.0).copy(filter = LookFilter("bw"))
        val reads = mutableListOf<String>()
        val ids = LogFootage.logClips(listOf(a, a2, b, graded)) { reads += it; it == "A.mov" }
        assertEquals(setOf(a.id, a2.id), ids)
        assertEquals(listOf("A.mov", "B.mov"), reads)   // a reused file is read once
        val out = LogFootage.converted(listOf(a, b), ids)
        assertEquals("logNeutral", out[0].filter?.id)
        assertNull(out[1].filter)
    }

    @Test fun theSetting() {
        Defaults.store = MemorySettings()
        assertEquals(LogFootage.Choice.ask, LogFootage.choice)
        LogFootage.choice = LogFootage.Choice.keep
        assertEquals("keep", Defaults.store.string("logFootage"))   // the iPhone's key and value
        assertEquals(LogFootage.Choice.keep, LogFootage.choice)
        Defaults.store.set("logFootage", "nonsense")
        assertEquals(LogFootage.Choice.ask, LogFootage.choice)
    }
}
