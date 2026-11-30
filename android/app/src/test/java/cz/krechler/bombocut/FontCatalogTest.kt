package cz.krechler.bombocut

import cz.krechler.bombocut.model.CaptionFont
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.FontCatalog
import cz.krechler.bombocut.model.FontCatalogData
import cz.krechler.bombocut.model.FontFile
import cz.krechler.bombocut.model.FontLook
import cz.krechler.bombocut.model.FontPicking
import cz.krechler.bombocut.model.FontTab
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The fonts that come with the app (the iOS list), finding stored fonts again, reading font files. */
class FontCatalogTest {
    /** The iOS app's font files (the same ones Android copies into its assets). */
    private val dir = listOf("../../Bombocut/Fonts", "../Bombocut/Fonts", "Bombocut/Fonts").map { File(it) }.first { it.isDirectory }

    @Test fun everyFaceHasItsFile() {
        assertEquals(74, FontCatalogData.bundled.size)
        for (fam in FontCatalogData.bundled) for (f in fam.faces) {
            val file = File(dir, f.file)
            assertTrue("${f.ps}: ${f.file}", file.isFile)
            // the file's own PostScript name is the one the iPhone stores
            assertEquals(f.ps, FontFile.read(file.readBytes(), f.file).first().face.ps)
        }
    }

    @Test fun variableFile() {
        val inter = FontFile.read(File(dir, "Inter.ttf").readBytes(), "Inter.ttf").single()
        assertEquals("Inter", inter.family)
        assertEquals(100.0, inter.face.range!!.start, 0.01)
        assertEquals(900.0, inter.face.range!!.endInclusive, 0.01)
        assertEquals(false, inter.face.italic)
        assertEquals(true, FontFile.read(File(dir, "Inter-Italic.ttf").readBytes(), "x").single().face.italic)
        // imported files make families like iOS: a variable one starts Bold
        val fams = FontFile.families(listOf(inter))
        assertEquals("imported.Inter", fams.single().id)
        assertEquals(700.0, fams.single().defaultWeight, 0.0)
    }

    @Test fun weightsAndResolve() {
        val poppins = FontCatalogData.bundled.first { it.id == "Poppins" }
        assertEquals(listOf(300.0, 400.0, 500.0, 600.0, 700.0, 900.0), poppins.weights(false))
        assertEquals(listOf(400.0, 700.0, 900.0), poppins.weights(true))
        assertEquals("Poppins-Bold", poppins.resolve(750.0, false).first.ps)
        assertEquals(null, poppins.resolve(750.0, false).second)
        val inter = FontCatalogData.bundled.first { it.id == "Inter" }
        assertEquals("Inter-Italic", inter.resolve(1200.0, true).first.ps)
        assertEquals(900.0, inter.resolve(1200.0, true).second!!, 0.0)
        assertEquals((100..900 step 100).map { it.toDouble() }, inter.weights(false))
    }

    @Test fun storedFontsFoundAgain() {
        val l = FontCatalog.lookup("Montserrat-Black", null)!!
        assertEquals("Montserrat", l.family.id); assertEquals(900.0, l.weight, 0.0)
        val m = FontCatalog.lookup("Inter-Italic", 600.0)!!
        assertEquals(true, m.italic); assertEquals(600.0, m.weight, 0.0)
        assertEquals(null, FontCatalog.lookup("NoSuch-Font", null))
        val s = CaptionStyle(fontName = "Poppins-Black", fontWeight = null)
        assertEquals("Poppins", FontPicking.currentKey(s))
        assertEquals("builtin.rounded", FontPicking.currentKey(CaptionStyle(font = CaptionFont.rounded)))
        assertEquals(listOf("Montserrat", "builtin.heavy"), FontPicking.liked("Montserrat-Black,builtin.heavy,Montserrat"))
        // a family picked from the Fat tab: its heaviest
        val pick = FontPicking.pickFamily(CaptionStyle(), FontCatalogData.bundled.first { it.id == "Lato" },
                                          FontPicking.previewWeight(FontCatalogData.bundled.first { it.id == "Lato" }, FontLook.fat))
        assertEquals("Lato-Black", pick.name)
        assertEquals(FontTab.Look(FontLook.wacky), FontTab.of("wacky"))
        assertEquals(10, FontTab.all.size)
    }
}
