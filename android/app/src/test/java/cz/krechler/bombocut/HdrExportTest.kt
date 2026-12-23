package cz.krechler.bombocut

import androidx.media3.transformer.Composition
import cz.krechler.bombocut.app.Strings
import cz.krechler.bombocut.engine.ExportSettings
import cz.krechler.bombocut.engine.HdrExport
import cz.krechler.bombocut.engine.Ink
import cz.krechler.bombocut.engine.Media3Hooks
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
        assertTrue(HdrExport.fellBack(hdr = true, outTransfer = 3))
        assertFalse(HdrExport.fellBack(hdr = true, outTransfer = 7))
        assertFalse(HdrExport.fellBack(hdr = false, outTransfer = 3))
    }

    /** The switches in Media3 (Media3Hooks): nothing changes unless an HDR export or 10-bit footage asks for it. */
    @Test fun hooks() {
        val f = androidx.media3.common.Format.Builder().setColorInfo(androidx.media3.common.ColorInfo.SDR_BT709_LIMITED).build()
        assertFalse(Media3Hooks.hdr); assertFalse(Media3Hooks.deep)
        assertTrue(Media3Hooks.output(f) === f)
        assertFalse(Media3Hooks.allowed(false)); assertTrue(Media3Hooks.refused(true)); assertFalse(Media3Hooks.half(false))
        Media3Hooks.hdr = true
        try {
            assertEquals(Media3Hooks.HLG, Media3Hooks.output(f).colorInfo)
            assertTrue(Media3Hooks.allowed(false)); assertFalse(Media3Hooks.refused(true))
        } finally { Media3Hooks.hdr = false }
    }

    /** Standard colors in an HLG video, as Core Image puts them there (measured): white is 75 % of the signal. */
    @Test fun signal() {
        val white = Ink.rgb(1.0, 1.0, 1.0, hdr = true)
        for (v in white) assertEquals(0.75f, v, 0.002f)
        val c = Ink.rgb(0.8, 0.4, 0.2, hdr = true)
        assertEquals(0.6123f, c[0], 0.002f); assertEquals(0.3967f, c[1], 0.002f); assertEquals(0.2216f, c[2], 0.002f)
        for (x in listOf(0.0, 0.02, 0.2, 0.7, 1.0)) assertEquals(x, Ink.eotf(Ink.oetf(x)), 1e-6)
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
