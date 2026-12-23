// Around a panel: undo only for its own steps (iOS panelOpened), pulling it down, what the clipboard offers.
package cz.krechler.bombocut

import cz.krechler.bombocut.editor.ClipboardWatch
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.PanelPull
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class PanelExtrasTest {
    @Test fun undoStaysInThePanel() {
        val m = EditorModel(Project(name = "0", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 4.0, aspect = 1.0))), null)
        fun step(n: String) = m.mutate { it.copy(name = n) }
        step("before")
        m.panelOpened()
        assertTrue(m.canUndo); assertFalse(m.panelCanUndo); m.panelUndo(); assertEquals("before", m.project.name)
        step("1"); step("2")
        m.panelUndo(); m.panelUndo(); m.panelUndo()
        assertEquals("before", m.project.name); assertFalse(m.panelCanUndo); assertTrue(m.panelCanRedo)
        m.panelRedo(); m.panelRedo(); m.panelRedo()
        assertEquals("2", m.project.name); assertFalse(m.panelCanRedo)
        m.panelClosed()
        assertFalse(m.panelCanUndo); assertTrue(m.canUndo)
        // a step undone before the panel opened isn't its redo
        m.undo(); m.panelOpened(); assertTrue(m.canRedo); assertFalse(m.panelCanRedo)
    }

    /** More steps than the undo keeps (200): the panel's part shrinks with it, never past it. */
    @Test fun aLongPanel() {
        val m = EditorModel(Project(name = "0", clips = emptyList()), null)
        repeat(150) { k -> m.mutate { it.copy(name = "$k") } }
        m.panelOpened()
        repeat(120) { k -> m.mutate { it.copy(name = "p$k") } }
        var n = 0
        while (m.panelCanUndo) { m.panelUndo(); n++ }
        assertEquals(120, n); assertEquals("149", m.project.name)
    }

    @Test fun pulledDown() {
        assertFalse(PanelPull.closes(30f, 0f)); assertTrue(PanelPull.closes(61f, 0f))
        assertTrue("thrown", PanelPull.closes(30f, 900f)); assertFalse(PanelPull.closes(20f, -500f))
    }

    @Test fun onlySomethingJustCopied() {
        val now = 1_000_000_000_000L; val text = listOf("text/plain")
        assertTrue(ClipboardWatch.usable(now - 1000, now, 0, text))
        assertFalse("pasted already", ClipboardWatch.usable(now - 1000, now, now - 1000, text))
        assertFalse("long ago", ClipboardWatch.usable(now - ClipboardWatch.fresh, now, 0, text))
        assertTrue(ClipboardWatch.usable(now, now, 0, listOf("image/png"))); assertFalse(ClipboardWatch.usable(now, now, 0, listOf("application/zip")))
        assertFalse("nothing on it", ClipboardWatch.usable(0, now, 0, text))
    }

    /** A change that saves itself, under a finger: shown only, one undo step when it lifts. */
    @Test fun aSliderShowsItsChange() {
        val m = EditorModel(Project(name = "0", clips = emptyList()), null)
        for (n in listOf("1", "2")) m.tryLive { m.mutate { it.copy(name = it.name + n) } }
        assertEquals("each one from the project, they don't add up", "02", m.shown.name)
        assertEquals("0", m.project.name); assertFalse(m.canUndo)
        m.tryLive { }   // back where it was: nothing to show
        assertEquals("0", m.shown.name)
        m.tryEnded(); m.mutate { it.copy(name = "3") }
        assertEquals("3", m.shown.name); m.undo(); assertEquals("0", m.project.name); assertFalse(m.canUndo)
    }
}
