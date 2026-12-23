package cz.krechler.bombocut

import cz.krechler.bombocut.app.phoneWords
import cz.krechler.bombocut.engine.CameraVideo
import cz.krechler.bombocut.engine.ClipImport
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.nio.ByteBuffer

/** Port of the camera formats in Tests/SonyLogTests.swift, and which of them this phone lets in. */
class CameraVideoTest {
    @get:Rule val tmp = TemporaryFolder()

    /** The codec settings of the camera's H.264 4:2:2 10-bit, of an iPhone's H.264 and of HEVC Main 10. */
    @Test fun readsBitDepthAndChroma() {
        fun bytes(vararg v: Int) = ByteArray(v.size) { v[it].toByte() }
        fun avc(profile: Int, vararg tail: Int) = CameraVideo.avc(bytes(1, profile, 0, 51, 0xFF, 0xE1, 0, 3, 0x27, profile, 0, 1, 0, 2, 0x28, 0xEE, *tail))
        val sony = avc(122, 0xFE, 0xFA, 0xFA, 0)
        assertEquals(CameraVideo("H.264", 10, 2), sony)
        assertEquals("H.264 4:2:2 10-bit", sony.title)
        assertTrue(sony.unusual)
        val phone = avc(100, 0xFD, 0xF8, 0xF8, 0)
        assertEquals(CameraVideo("H.264", 8, 1), phone)
        assertFalse(phone.unusual)
        assertEquals(10, CameraVideo.avc(bytes(1, 122, 0, 51, 0xFF, 0xE1, 0xFF, 0xFF)).bits)
        val hevc = CameraVideo.hevc(ByteArray(16) + bytes(0xFD, 0xFA, 0xFA, 0, 0))
        assertEquals(CameraVideo("HEVC", 10, 1), hevc)
        assertFalse(hevc.unusual)
        // and out of a whole movie
        fun box(type: String, body: ByteArray) = ByteBuffer.allocate(8 + body.size).putInt(8 + body.size).put(type.toByteArray()).put(body).array()
        fun movie(entry: ByteArray) = tmp.newFile().apply {
            writeBytes(box("ftyp", ByteArray(8)) + box("moov", box("trak", box("mdia", box("minf", box("stbl", box("stsd", ByteArray(8) + entry)))))))
        }
        assertEquals(sony, CameraVideo.read(movie(box("avc1", ByteArray(78) + box("avcC", bytes(1, 122, 0, 51, 0xFF, 0xE0, 0, 0xFE, 0xFA, 0xFA, 0))))))
        assertEquals("ProRes", CameraVideo.read(movie(box("apch", ByteArray(78))))!!.title)
        assertNull(CameraVideo.read(movie(box("av01", ByteArray(78)))))
        for (b in listOf(ByteArray(0), ByteArray(5000), ByteArray(5000) { -1 })) assertNull(CameraVideo.read(tmp.newFile().apply { writeBytes(b) }))
    }

    /** What decoders say decides, and for the unusual kinds the first picture too. */
    @Test fun onlyWhatThePhoneCanPlayComesIn() {
        val main10 = 2; val high422 = 32
        fun never(): Boolean? = error("not tried")
        val sony = CameraVideo("H.264", 10, 2); val hevc422 = CameraVideo("HEVC", 10, 2); val hevc10 = CameraVideo("HEVC", 10)
        // what phones shoot is never tried
        assertTrue(CameraVideo("H.264").plays(emptySet(), ::never)); assertTrue(CameraVideo("HEVC").plays(emptySet(), ::never)); assertTrue(CameraVideo().plays(emptySet(), ::never))
        assertTrue(hevc10.plays(setOf(main10), ::never))
        assertFalse(hevc10.plays(setOf(1)) { false })
        // the usual phone: nothing for 4:2:2, one that says it can but can't, one that really can, one that is busy now
        assertFalse(sony.plays(setOf(1, 2, 8), ::never))
        assertFalse(sony.plays(setOf(high422)) { false }); assertTrue(sony.plays(setOf(high422)) { true }); assertTrue(sony.plays(setOf(high422)) { null })
        // Android has no name for HEVC 4:2:2, only trying tells
        assertNull(hevc422.profile); assertFalse(hevc422.plays(setOf(main10)) { false }); assertTrue(hevc422.plays(setOf(main10)) { true })
        assertFalse(CameraVideo("ProRes").plays(emptySet(), ::never))
        assertEquals("This phone can't play H.264 4:2:2 10-bit video. In the camera choose HEVC 4:2:0 10-bit (XAVC HS on Sony), it records S-Log3 too, or convert the file on a computer.", sony.reason)
        assertEquals("This phone can't play ProRes video. Convert the file to H.264 on a computer.", CameraVideo("ProRes").reason)
        // the iPhone's Czech words
        assertEquals("Tenhle telefon neumí přehrát video", phoneWords("Tenhle iPhone neumí přehrát video"))
    }

    /** The message after the import: the reason first, then the files that are just broken. */
    @Test fun theReasonIsSaid() {
        assertNull(ClipImport.problems(2, emptyList(), null))
        assertEquals("C1: why", ClipImport.problems(0, emptyList(), null, listOf("C1: why")))
        assertEquals("C1: why\n\n" + ClipImport.problems(1, listOf("x.mov"), null), ClipImport.problems(0, listOf("x.mov"), null, listOf("C1: why")))
        assertNotNull(ClipImport.problems(0, listOf("x.mov"), null))
    }
}
