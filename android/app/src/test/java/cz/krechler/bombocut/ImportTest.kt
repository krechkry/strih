package cz.krechler.bombocut

import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import cz.krechler.bombocut.app.WorkSteps
import cz.krechler.bombocut.engine.ClipImport
import cz.krechler.bombocut.home.BallGame
import cz.krechler.bombocut.home.ImportTips
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.ImportedFiles
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.Paths
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder

class ImportTest {
    @get:Rule val tmp = TemporaryFolder()

    @Before fun fresh() { Defaults.store = MemorySettings(); Paths.docs = tmp.root; Paths.ensure() }

    // iOS LegacyImportTests: a file is recognised by its name, size and date
    @Test fun aFilePickedAgainUsesItsCopy() {
        val fp = ImportedFiles.fingerprint("DJI_0001.MP4", 1000, 1_700_000_000_123)!!
        assertEquals("dji_0001.mp4|1000|1700000000", fp)
        assertNull(ImportedFiles.fingerprint("empty.mp4", 0, 1))
        assertNull("nothing here yet", ImportedFiles.existing(fp))
        val copy = Paths.mediaFile("COPY.mp4").apply { writeText("video") }
        ImportedFiles.remember(fp, copy)
        assertEquals(copy, ImportedFiles.existing(fp))
        assertNull("another size is another file", ImportedFiles.existing(ImportedFiles.fingerprint("DJI_0001.MP4", 1001, 1_700_000_000_123)!!))
        copy.delete()
        assertNull("the copy was cleaned up", ImportedFiles.existing(fp))
    }

    @Test fun aCancelledImportIsForgotten() {
        val f = Paths.mediaFile("A.mp4").apply { writeText("a") }
        val g = Paths.mediaFile("B.mp4").apply { writeText("b") }
        ImportedFiles.remember("a", f); ImportedFiles.remember("b", g)
        ImportedFiles.forget(setOf("A.mp4"))
        assertNull(ImportedFiles.existing("a"))
        assertNotNull(ImportedFiles.existing("b"))
    }

    @Test fun whatDidNotComeInIsNamed() {
        assertNull(ClipImport.problems(3, emptyList(), null))
        val some = ClipImport.problems(2, listOf("notes.mp4", "broken.mov"), null)!!
        assertTrue(some, some.startsWith("2 ") && some.endsWith("notes.mp4\nbroken.mov"))
        assertEquals("None of the picked files could be opened as video or picture.", ClipImport.problems(0, listOf("a.mp4"), null))
        assertTrue(ClipImport.problems(0, listOf("a.mp4"), 80_000_000)!!.startsWith("Not enough free space."))
    }

    @Test fun theChecklist() {
        val w = WorkSteps("Importing media", listOf("a", "b", "c", "d"))
        assertEquals(0, w.focus); assertFalse(w.nearEnd)
        w.working(0, "Copying", 0.4); w.done(0, "1920 × 1080"); w.failed(1, "Couldn't open it")
        assertEquals(2, w.finished); assertEquals(2, w.focus)
        w.done(2); w.working(3)
        assertTrue("only the last one still works", w.nearEnd)
        assertNull(w.steps[2].detail)
        w.working(9)   // no such row: nothing happens
    }

    @Test fun tipsFitThisPhone() {
        assertTrue(ImportTips.all.size > 40)
        for (t in ImportTips.all) assertFalse(t, t.contains("iCloud") || t.contains("iPad"))
    }

    @Test fun theBallStaysInPlayAndLandsInTheCard() {
        val g = BallGame(kotlin.random.Random(3))
        val size = Size(360f, 780f); val island = Rect(20f, 40f, 340f, 240f)
        var landed = false; g.onLand = { landed = true }
        var t = 0.0
        fun run(seconds: Double, lit: Boolean) { val end = t + seconds; while (t < end && !landed) { t += 1.0 / 60; g.step(t, size, island, lit); g.ball?.let { g.aim(it.first.x) }
            g.ball?.let { (p, _) -> if (!lit) assertFalse("inside the card", island.contains(p)) } } }
        run(20.0, lit = false)
        assertTrue("the paddle that follows it keeps it in play", g.score > 5)
        assertEquals(g.score, g.best)
        run(20.0, lit = true)
        assertTrue(landed)
        // nobody at the paddle: the count starts again
        val h = BallGame(kotlin.random.Random(5)); h.aim(0f)
        var s = 0.0; repeat(3000) { s += 1.0 / 60; h.step(s, size, island, false) }
        assertTrue(h.best >= h.score)
    }
}
