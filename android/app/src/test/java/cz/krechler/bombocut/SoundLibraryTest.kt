package cz.krechler.bombocut

import cz.krechler.bombocut.app.Strings
import cz.krechler.bombocut.editor.SymbolIcons
import cz.krechler.bombocut.engine.LibraryBook
import cz.krechler.bombocut.engine.LibraryBook.Tab
import cz.krechler.bombocut.engine.LibraryManifest
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.SettingsStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

/** Bombo Library (iOS SoundLibraryTests): only CC0 / public domain, bad items skipped one by one, the curator's order,
 *  subtypes, icons, hearts and liked sounds that left the library. */
class SoundLibraryTest {
    private fun item(id: String, kind: String = "sfx", category: String = "UI", license: String = "CC0-1.0",
                     title: String = "Click", source: String = "https://opengameart.org/x", file: String = "audio/$id.m4a", more: String = "") = """
        {"id":"$id","kind":"$kind","category":"$category","title":"$title","author":"Kenney","license":"$license",
         "source":"$source","duration":1.5,"file":"$file","newField":{"a":1}$more}"""

    private fun manifest(items: List<String>, categories: List<String>? = null) =
        """{"version":${if (categories == null) 1 else 2},"items":[${items.joinToString(",")}]${categories?.let { ",\"categories\":[${it.joinToString(",")}]" } ?: ""}}"""

    private fun category(id: String, en: String, cs: String, subtypes: List<Triple<String, String, String>> = emptyList()) =
        """{"id":"$id","kind":"sfx","name":{"en":"$en","cs":"$cs"},"icon":"wind","subtypes":[${subtypes.joinToString(",") { (i, e, c) ->
            """{"id":"$i","name":{"en":"$e","cs":"$c"},"icon":"${if (i == "fast") "hare.fill" else "no.such.symbol"}"}""" }}]}"""

    private fun temp(): File = Files.createTempDirectory("lib").toFile().also { it.deleteOnExit() }
    private fun book(starter: String?, folder: File = temp(), s: SettingsStore = MemorySettings()) = LibraryBook(folder, starter, s)

    @Test fun onlyFreeLicenses() {
        val text = manifest(listOf(item("a"), item("b", license = "CC-BY-4.0"), item("c", kind = "music", license = "Public domain"),
            item("d", source = "ftp://x"), """{"id":"broken"}""", item("e", kind = "video"), item("a"), item("g", file = "../../secret")))
        assertEquals(listOf("a", "c"), LibraryManifest.read(text).items.map { it.id })
    }

    @Test fun brokenManifestThrows() {
        assertThrows(Exception::class.java) { LibraryManifest.read("nope") }
        // an empty answer (our site gives one to a request that doesn't take gzip) is not a list either: the cached one stays
        val folder = temp()
        val b = book(manifest(listOf(item("a"))), folder)
        assertThrows(Exception::class.java) { b.keep("") }
        assertFalse(File(folder, "manifest-v2.json").exists())
    }

    @Test fun starterSetInTheRepo() {
        val text = File("../../BomboLibrary/manifest.json").readText()
        val m = LibraryManifest.read(text)
        assertTrue(m.items.count { !it.isMusic } > 10)
        assertTrue(m.items.count { it.isMusic } >= 3)
        for (i in m.items) assertTrue(i.file, File("../../BomboLibrary/" + i.file).exists())
        // every icon the library names has its Material picture
        for (c in m.categories) for (icon in listOfNotNull(c.icon) + (c.subtypes ?: emptyList()).mapNotNull { it.icon }) {
            assertTrue(icon, SymbolIcons.has(icon))
            assertNotNull(SymbolIcons.of(icon))
        }
        assertEquals(m.items.size, book(text).items.size)
    }

    @Test fun heartsAreKept() {
        val s = MemorySettings()
        val m = manifest(listOf(item("a"), item("b", kind = "music", category = "Lo-fi")))
        val lib = book(m, s = s)
        lib.toggleLike(lib.items[1])
        assertEquals(listOf("b"), lib.list(Tab.liked, null, "").map { it.id })
        val again = book(m, s = s)
        assertTrue(again.isLiked(again.items[1]))
        again.toggleLike(again.items[1])
        assertTrue(book(m, s = s).liked.isEmpty())
    }

    @Test fun tabsCategoriesAndSearch() {
        val lib = book(manifest(listOf(item("a", title = "Click soft"), item("b", category = "Whoosh", title = "Kopnutí"),
                                       item("c", kind = "music", category = "Ragtime", title = "The Entertainer"))))
        assertEquals(2, lib.list(Tab.sfx, null, "").size)
        assertEquals(listOf("c"), lib.list(Tab.music, null, "").map { it.id })
        assertEquals(listOf("UI", "Whoosh"), lib.categories(Tab.sfx))   // no category list: by name
        assertEquals(listOf("b"), lib.list(Tab.sfx, "Whoosh", "").map { it.id })
        assertEquals(listOf("c"), lib.list(Tab.music, null, "entertainer").map { it.id })
        assertEquals(listOf("b"), lib.list(Tab.sfx, null, "kopnuti").map { it.id })   // no accents needed
        assertEquals(2, lib.list(Tab.sfx, null, "kenney").size)
        assertEquals("2.5 s", LibraryBook.length(2.5)); assertEquals("1:05", LibraryBook.length(65.0))
    }

    /** Categories in the library's order (not the alphabet), inside a category the curator's order cut into subtype
     *  sections, names from the library. */
    @Test fun curatedOrderCategoriesAndSubtypes() {
        val items = listOf(listOf("w2", "whoosh", "slow", "2"), listOf("u1", "ui", "click", "3"), listOf("w1", "whoosh", "fast", "1"),
                           listOf("w3", "whoosh", "fast", "0"), listOf("z", "zzz", "", "4")).map { (id, cat, sub, order) ->
            item(id, category = cat, title = "Sound $id", more = ""","order":$order""" + (if (sub.isEmpty()) "" else ""","subtype":"$sub"""") +
                if (id == "w2") ""","titles":{"cs":"Pomalý whoosh"},"tags":["airy"]""" else "")
        }
        val lib = book(manifest(items, listOf(
            category("whoosh", "Swooshes & whooshes", "Swooshe a whooshe", listOf(Triple("fast", "Fast", "Rychlé"), Triple("slow", "Slow", "Pomalé"))),
            category("ui", "Clicks & UI", "Kliky a UI"), """{"id":"broken"}""")))
        assertEquals(listOf("whoosh", "ui"), lib.categoryList.map { it.id })
        assertEquals(listOf("whoosh", "ui", "zzz"), lib.categories(Tab.sfx))
        val all = lib.list(Tab.sfx, null, "")
        assertEquals(listOf("w3", "w1", "w2", "u1", "z"), all.map { it.id })
        assertEquals(listOf(3, 1, 1), lib.sections(all, null).map { it.items.size })
        val sections = lib.sections(lib.list(Tab.sfx, "whoosh", ""), "whoosh")
        assertEquals(listOf(listOf("w3", "w1"), listOf("w2")), sections.map { s -> s.items.map { it.id } })
        assertNotNull(sections[0].title)
        assertEquals(listOf("w2"), lib.list(Tab.sfx, null, "airy").map { it.id })   // a tag
        assertEquals("zzz", lib.categoryName("zzz"))
        assertEquals("Swooshe a whooshe", lib.category("whoosh")!!.name["cs"])
        assertEquals("Pomalý whoosh", all[2].titles?.get("cs"))
        // icons: the subtype's, a missing symbol falls back to the category's, an unknown category to a wave
        assertEquals("hare.fill", lib.icon(all[0], SymbolIcons::has))
        assertEquals("wind", lib.icon(all[2], SymbolIcons::has))
        assertEquals("waveform", lib.icon(all[4], SymbolIcons::has))
        assertNull(lib.icon("whoosh", "slow", SymbolIcons::has))
        // the Liked filter inside a tab: only hearted sounds of that tab, in the order they were liked
        lib.toggleLike(all[3]); lib.toggleLike(all[0])
        assertEquals(listOf("w3", "u1"), lib.list(Tab.sfx, null, "", likedOnly = true).map { it.id })
        assertTrue(lib.list(Tab.music, null, "", likedOnly = true).isEmpty())
        assertEquals(listOf("u1"), lib.list(Tab.sfx, "ui", "", likedOnly = true).map { it.id })
    }

    /** A liked sound the curated library dropped shows as gone (with its title) once the full list is here, and the
     *  heart takes it away. */
    @Test fun likedSoundThatLeftTheLibrary() {
        val folder = temp(); val s = MemorySettings()
        val starter = manifest(listOf(item("a"), item("b")))
        val lib = book(starter, folder, s)
        lib.toggleLike(lib.items[0]); lib.toggleLike(lib.items[1])
        s.set("libraryLiked", (listOf("old-id") + lib.liked).joinToString("\n"))   // liked in the first library
        // no full list yet (offline, first visit): nothing is called gone
        assertTrue(book(starter, folder, s).goneLiked.isEmpty())
        // the full list arrives without "b"
        lib.keep(manifest(listOf(item("a"), item("c")), emptyList()))
        val again = book(manifest(listOf(item("a"))), folder, s)
        assertEquals(listOf("a"), again.list(Tab.liked, null, "").map { it.id })
        assertEquals(setOf("b", "old-id"), again.goneLiked.map { it.first }.toSet())
        assertEquals("Click", again.goneLiked.first { it.first == "b" }.second)
        assertNull(again.goneLiked.first { it.first == "old-id" }.second)
        again.forget("b"); again.forget("old-id")
        assertTrue(again.goneLiked.isEmpty())
        assertEquals(listOf("a"), book(starter, folder, s).liked)
    }

    /** The list of the first library (manifest.json in the cache) is not read any more. */
    @Test fun oldCachedListIsDropped() {
        val folder = temp()
        File(folder, "manifest.json").writeText(manifest(listOf(item("old"))))
        assertTrue(book(null, folder).items.isEmpty())
        assertFalse(File(folder, "manifest.json").exists())
    }

    @Test fun czech() {
        val cs = Strings.fromXcstrings(File("../../Bombocut/Localizable.xcstrings").readText(), "cs")
        assertEquals("Knihovna zvuků", cs.translate("Sound library"))
        for (k in listOf("Sound effects", "Liked", "Search sounds", "Add at the playhead", "Nothing found.", "No longer in the library", "Sounds: %lld"))
            assertNotEquals(k, cs.translate(k))
    }
}
