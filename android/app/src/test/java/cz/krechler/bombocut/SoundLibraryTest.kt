package cz.krechler.bombocut

import cz.krechler.bombocut.app.Strings
import cz.krechler.bombocut.engine.LibraryLists
import cz.krechler.bombocut.engine.LibraryLists.Tab
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** Bombo Library (iOS SoundLibraryTests): only CC0 / public domain, bad items skipped one by one, lists, search. */
class SoundLibraryTest {
    private fun item(id: String, kind: String = "sfx", category: String = "Hits", license: String = "CC0-1.0",
                     title: String = "Boom $id", source: String = "https://opengameart.org/x") = """
        {"id":"$id","kind":"$kind","category":"$category","title":"$title","author":"Kenney","license":"$license",
         "source":"$source","duration":1.5,"file":"audio/$id.m4a","newField":{"a":1}}"""

    @Test fun onlyFreeLicenses() {
        val text = """{"version":1,"items":[${item("a")},${item("b", license = "CC-BY-4.0")},${item("c", license = "Public domain")},
            ${item("d", source = "ftp://x")},{"id":"broken"},${item("a")}]}"""
        assertEquals(listOf("a", "c"), LibraryLists.read(text).map { it.id })
    }

    @Test fun starterSetInTheRepo() {
        val items = LibraryLists.read(File("../../BomboLibrary/manifest.json").readText())
        assertTrue(items.count { !it.isMusic } > 10)   // the curated starter set (iOS 1.5 04): about 40 effects
        assertTrue(items.count { it.isMusic } >= 3)
        for (i in items) assertTrue(i.file, File("../../BomboLibrary/" + i.file).exists())
    }

    @Test fun listsAndSearch() {
        val all = LibraryLists.read("""{"version":1,"items":[${item("a", category = "UI", title = "Click")},
            ${item("b", category = "Hits", title = "Kopnutí")},${item("m", kind = "music", category = "Chiptune", title = "Tune")},
            ${item("z", category = "Zzz")}]}""")
        assertEquals(listOf("a", "b", "z"), LibraryLists.list(all, emptyList(), Tab.sfx, null, "").map { it.id })
        assertEquals(listOf("m"), LibraryLists.list(all, emptyList(), Tab.music, null, "").map { it.id })
        assertEquals(listOf("z", "m"), LibraryLists.list(all, listOf("z", "m", "gone"), Tab.liked, null, "").map { it.id })
        assertEquals(listOf("b"), LibraryLists.list(all, emptyList(), Tab.sfx, null, "kopnuti").map { it.id })   // no accents needed
        assertEquals(listOf("a"), LibraryLists.list(all, emptyList(), Tab.sfx, "UI", "").map { it.id })
        assertEquals(listOf("Hits", "UI", "Zzz"), LibraryLists.categories(all, emptyList(), Tab.sfx))
        assertEquals(listOf("a", "b"), LibraryLists.merge(all.take(1), all.take(2)).map { it.id })
        assertEquals("2.5 s", LibraryLists.length(2.5)); assertEquals("1:05", LibraryLists.length(65.0))
    }

    @Test fun czech() {
        val cs = Strings.fromXcstrings(File("../../Bombocut/Localizable.xcstrings").readText(), "cs")
        assertEquals("Knihovna zvuků", cs.translate("Sound library"))
        for (k in listOf("Sound effects", "Liked", "Search sounds", "Add at the playhead", "Nothing found."))
            assertNotEquals(k, cs.translate(k))
    }
}
