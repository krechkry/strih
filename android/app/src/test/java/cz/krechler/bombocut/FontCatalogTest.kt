package cz.krechler.bombocut

import cz.krechler.bombocut.model.FontCatalog
import cz.krechler.bombocut.model.FontCatalogData
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The fonts that come with the app (FontCatalog.swift): every face has its file, stored names find their file
 *  and weight, the way the iPhone stores them (presets, old projects). */
class FontCatalogTest {
    private val dir = listOf("../../Bombocut/Fonts", "../Bombocut/Fonts").map(::File).first { it.isDirectory }

    @Test fun everyFaceHasItsFile() {
        assertEquals(74, FontCatalogData.bundled.size)
        for (fam in FontCatalogData.bundled) for (f in fam.faces) assertTrue(f.file, File(dir, f.file).exists())
        for (file in FontCatalogData.instances.values) assertTrue(file, File(dir, file).exists())
    }

    @Test fun storedNamesFindTheirFont() {
        // the Brainrot preset: Montserrat (variable) at 900
        val m = FontCatalog.source("Montserrat-Thin", 900.0)!!
        assertEquals("Montserrat.ttf", m.file); assertEquals(900.0, m.weight!!, 0.0)
        // a named cut inside a variable file (Mixed font preset)
        val o = FontCatalog.source("Oswald-Regular", 400.0)!!
        assertEquals(400.0, o.weight!!, 0.0)
        // an old project's name: where it lives now, at its old weight
        val old = FontCatalog.source("Montserrat-Black", null)!!
        assertEquals("Montserrat.ttf", old.file); assertEquals(900.0, old.weight!!, 0.0)
        // a fixed file keeps its own weight
        assertNull(FontCatalog.source("Anton-Regular", 900.0)!!.weight)
        assertNull(FontCatalog.source("NoSuchFont-Bold", null))
        assertNull(FontCatalog.source(null, 700.0))
        assertNotNull(FontCatalog.source("BarlowCondensed-ExtraBold", null))
    }

    @Test fun weightsAndLookup() {
        val (fam, w, italic) = FontCatalog.lookup("Montserrat-Black", null)!!
        assertEquals("Montserrat", fam.id); assertEquals(900.0, w, 0.0); assertEquals(false, italic)
        assertEquals((1..9).map { it * 100.0 }, fam.weights(false))
        val lato = FontCatalogData.bundled.first { it.id == "Lato" }
        assertEquals(listOf(300.0, 400.0, 700.0, 900.0), lato.weights(false))
        assertEquals("Lato-Black", lato.resolve(850.0, false).first.ps)
        assertEquals("Lato-BlackItalic", lato.resolve(900.0, true).first.ps)
    }
}
