package cz.krechler.bombocut

import cz.krechler.bombocut.model.FontCatalog
import cz.krechler.bombocut.model.FontCatalogData
import cz.krechler.bombocut.model.FontFileInfo
import cz.krechler.bombocut.model.FontLibrary
import cz.krechler.bombocut.model.FontLikes
import cz.krechler.bombocut.model.Paths
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File

/** Imported and liked fonts (iOS FontLibrary, FontPicking.liked). */
class FontLibraryTest {
    private val fonts = File("../../Bombocut/Fonts")

    /** The font file reader gives the same PostScript names, slant and weight axes as Core Text did for the catalog. */
    @Test fun readsFontsLikeCoreText() {
        assumeTrue(fonts.isDirectory)
        var checked = 0
        for (fam in FontCatalogData.bundled) for (face in fam.faces) {
            val f = File(fonts, face.file)
            if (!f.exists()) continue
            val got = FontFileInfo.read(f.readBytes())
            val match = got.firstOrNull { it.ps == face.ps }
            assertNotNull("${face.file}: ${face.ps} not in ${got.map { it.ps }}", match)
            assertEquals(face.file, face.italic, match!!.italic)
            assertEquals(face.file, face.range != null, match.range != null)
            if (face.range == null) assertEquals(face.file, face.weight, match.weight, 1.0)
            checked++
        }
        assertTrue(checked > 60)
    }

    @Test fun importsAFamily() {
        assumeTrue(fonts.isDirectory)
        val dir = kotlin.io.path.createTempDirectory("bombocut").toFile()
        Paths::class.java.getDeclaredField("docs").apply { isAccessible = true }.set(Paths, dir)
        val src = File(fonts, "Anton-400.ttf")
        assertEquals(0, FontLibrary.add("notes.txt", src.readBytes()))
        assertEquals(1, FontLibrary.add("MyAnton.ttf", src.readBytes()))
        assertEquals(0, FontLibrary.add("MyAnton.ttf", src.readBytes()))   // already there
        val fam = FontLibrary.families.single()
        assertTrue(fam.imported)
        assertEquals("imported.Anton", fam.id)
        // a stored name finds the file on the phone
        val ps = fam.faces[0].ps
        val s = FontCatalog.source(ps, null)!!
        assertTrue(s.disk)
        assertTrue(File(s.file).exists())
        FontLibrary.remove(fam)
        assertTrue(FontLibrary.families.isEmpty())
        dir.deleteRecursively()
    }

    @Test fun likes() {
        val raw = FontLikes.toggled("", "builtin.heavy")
        assertEquals("builtin.heavy", raw)
        // an older like of a single file counts for its family
        assertEquals(listOf("builtin.heavy", "Inter"), FontLikes.parse("$raw,Inter-ExtraBold"))
        assertEquals("", FontLikes.toggled(raw, "builtin.heavy"))
    }
}
