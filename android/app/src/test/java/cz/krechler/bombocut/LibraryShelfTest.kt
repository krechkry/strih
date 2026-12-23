package cz.krechler.bombocut

import cz.krechler.bombocut.engine.BomboDance
import cz.krechler.bombocut.engine.GifVideo
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.LibraryShelf
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.ProjectTempo
import org.junit.Assert.assertEquals
import org.junit.Test

/** Favorites and categories (iOS LibraryShelf), the dances' beat, a GIF clip's first length. */
class LibraryShelfTest {
    @Test fun shelvesLikeIos() {
        assertEquals(listOf("a", "c"), LibraryShelf.toggling("b", listOf("a", "b", "c")))
        assertEquals(listOf("a", "b"), LibraryShelf.toggling("b", listOf("a")))
        // the old one Subject Slide stays hearted as all four
        assertEquals(4, LibraryShelf.decode("style.subjectSlide").size)
        assertEquals(LibraryShelf.ALL, LibraryShelf.opening("", emptyList(), listOf("retro")))
        assertEquals(LibraryShelf.FAVORITES, LibraryShelf.opening("", listOf("vhs"), listOf("retro")))
        assertEquals("retro", LibraryShelf.opening("retro", emptyList(), listOf("retro")))
        val retro = LibraryShelf.filter(LibraryShelf.fxLibrary, "retro", emptyList(), { LibraryShelf.favoriteID(it) }, { LibraryShelf.categories(it) })
        assertEquals(listOf(FXKind.dadcam, FXKind.lowQuality, FXKind.helios, FXKind.vhs), retro)
        // favorites in library order, Censor saved as "mosaic"
        assertEquals(listOf(FXKind.censor, FXKind.vhs), LibraryShelf.filter(LibraryShelf.fxLibrary, LibraryShelf.FAVORITES, listOf("vhs", "mosaic"),
            { LibraryShelf.favoriteID(it) }, { LibraryShelf.categories(it) }))
        assertEquals("anim.fade", LibraryShelf.transitionID(MotionAnim.fade))
        assertEquals(listOf("mask", "light"), LibraryShelf.transitionCategories(CutStyleKind.flashMask))
        assertEquals(LibraryShelf.fxLibrary.toSet(), FXKind.entries.toSet())
    }

    @Test fun dancesOnTheBeat() {
        assertEquals(1.0, BomboDance.speed(null), 0.0)
        assertEquals(1.0, BomboDance.speed(ProjectTempo(bpm = 132.0)), 1e-12)
        assertEquals(1.0, BomboDance.speed(ProjectTempo(bpm = 66.0)), 1e-12)   // a move every other beat
        assertEquals(120.0 / 132, BomboDance.speed(ProjectTempo(bpm = 120.0)), 1e-12)
        assertEquals(20.0 / 11, BomboDance.all[0].loop, 1e-12)
        assertEquals(40.0 / 11, BomboDance.all.last().loop, 1e-12)
    }

    @Test fun gifClipStartsWithWholeLoops() {
        assertEquals(2.4, GifVideo.startLength(1.2, 2.0, 30.0), 1e-9)
        assertEquals(3.0, GifVideo.startLength(3.0, 2.0, 30.0), 1e-9)
        assertEquals(1.2, GifVideo.startLength(1.2, 2.0, 1.5), 1e-9)   // the whole loop that fits (iOS)
    }
}
