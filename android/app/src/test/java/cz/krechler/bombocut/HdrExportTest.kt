package cz.krechler.bombocut

import androidx.media3.transformer.Composition
import cz.krechler.bombocut.app.Strings
import cz.krechler.bombocut.engine.ExportSettings
import cz.krechler.bombocut.engine.HdrExport
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** HDR export (iOS ExportSheet hdrGroup): HEVC always, Media3 keeps HDR footage HDR; off turns it into SDR like iOS. */
class HdrExportTest {
    @Test fun modeAndCodec() {
        assertEquals(Composition.HDR_MODE_KEEP_HDR, HdrExport.mode(true))
        assertEquals(Composition.HDR_MODE_TONE_MAP_HDR_TO_SDR_USING_OPEN_GL, HdrExport.mode(false))
        assertTrue(HdrExport.hevc(false, true))
        assertFalse(HdrExport.hevc(false, false))
        assertTrue(HdrExport.hevc(true, false))
        assertFalse(ExportSettings(1080, 1920, 30.0, 12.0, false).hdr)
    }

    @Test fun fallBack() {
        // MediaFormat: HLG 7, ST2084 (HDR10) 6, SDR video 3
        assertTrue(HdrExport.isHdr(7)); assertTrue(HdrExport.isHdr(6))
        assertFalse(HdrExport.isHdr(3)); assertFalse(HdrExport.isHdr(null))
        assertTrue(HdrExport.fellBack(hdr = true, sourceHdr = true, outTransfer = 3))
        assertFalse(HdrExport.fellBack(hdr = true, sourceHdr = true, outTransfer = 7))
        assertFalse(HdrExport.fellBack(hdr = true, sourceHdr = false, outTransfer = 3))   // SDR footage stays SDR
        assertFalse(HdrExport.fellBack(hdr = false, sourceHdr = true, outTransfer = 3))
    }

    @Test fun czech() {
        val cs = Strings.fromXcstrings(File("../../Bombocut/Localizable.xcstrings").readText(), "cs") +
                 Strings.fromXcstrings(File("src/main/assets/strings-android.json").readText(), "cs")
        for (k in listOf("HDR export", "HDR is always 10-bit HEVC.",
                         "10-bit HEVC in HLG, like the iPhone films. HDR footage keeps its bright highlights on HDR screens.",
                         "Filters and LUTs are SDR looks: on HDR footage they can flatten the brightest highlights.",
                         "This phone can't record HDR video, so it was saved in standard color (SDR)."))
            assertNotEquals(k, cs.translate(k))
    }
}
