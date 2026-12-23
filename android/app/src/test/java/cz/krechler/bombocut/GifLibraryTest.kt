package cz.krechler.bombocut

import cz.krechler.bombocut.model.GifItem
import cz.krechler.bombocut.model.GifLibrary
import cz.krechler.bombocut.model.LibraryShelf
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The GIFs library in categories (iOS GifLibraryTests): Mine, Favorites, Bombo, Basic. */
class GifLibraryTest {
    private fun shelf(items: List<GifItem>, id: String, favorites: List<String> = emptyList()) =
        LibraryShelf.filter(items, id, favorites, { it.id }, { it.categories })

    @Test fun everyGifHasAKnownCategory() {
        val known = (listOf(GifLibrary.mine) + GifLibrary.categories).map { it.id }.toSet()
        val items = GifLibrary.items(listOf("gif-a.gif", "made-b.png"))
        assertEquals("favorite ids must be unique", items.size, items.map { it.id }.toSet().size)
        for (i in items) assertTrue("$i", i.categories.isNotEmpty() && known.containsAll(i.categories))
        // the ids iOS keeps in favorites.gif
        assertEquals(listOf("mine.gif-a.gif", "mine.made-b.png", "dance.bombo-deadpan-wave"), items.take(3).map { it.id })
        assertTrue(items.any { it.id == "sticker.basic.squareRays" })
        assertEquals("favorites.gif", LibraryShelf.Library.gifs.favoritesKey)
        assertEquals("libraryShelf.gif", LibraryShelf.Library.gifs.shelfKey)
    }

    @Test fun shelves() {
        val items = GifLibrary.items(listOf("gif-a.gif"))
        assertEquals(listOf(GifItem.Mine("gif-a.gif")), shelf(items, GifLibrary.mine.id))
        val bombo = shelf(items, GifLibrary.BOMBO)
        assertTrue(bombo.first() is GifItem.Dance)
        assertTrue(GifItem.Sticker("bombo") in bombo)
        // favorites from every category, in library order
        assertEquals(listOf(GifItem.Mine("gif-a.gif"), GifItem.Sticker("cinema")),
                     shelf(items, LibraryShelf.FAVORITES, listOf("sticker.cinema", "mine.gif-a.gif", "mine.gone.gif")))
    }

    @Test fun opensWithoutAll() {
        val cats = (listOf(GifLibrary.mine) + GifLibrary.categories).map { it.id }
        fun open(last: String, fav: List<String> = emptyList()) = LibraryShelf.opening(last, fav, cats, GifLibrary.FALLBACK)
        assertEquals(GifLibrary.BOMBO, open(""))
        assertEquals(GifLibrary.BOMBO, open(LibraryShelf.ALL))
        assertEquals(LibraryShelf.FAVORITES, open("", listOf("sticker.bombo")))
        assertEquals("mine", open("mine"))
        // the Effects library still has All
        assertEquals(LibraryShelf.ALL, LibraryShelf.opening(LibraryShelf.ALL, emptyList(), listOf("retro")))
    }
}
