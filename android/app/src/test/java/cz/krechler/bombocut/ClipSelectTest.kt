package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Tapping clips in the timeline: pick, let go, pick another. After a split the second half is picked; tapping
 *  it lets go, tapping it again picks it (2026-12-02: it could not be picked again). */
class ClipSelectTest {
    @Test fun tapPicksAndLetsGo() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 4.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a, b)), null)
        m.tapClip(a.id); assertEquals(a.id, m.selectedClipID)
        m.tapClip(a.id); assertNull(m.selectedClipID)
        m.tapClip(a.id); m.tapClip(b.id); assertEquals(b.id, m.selectedClipID)
    }

    @Test fun secondHalfAfterSplit() {
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 4.0))), null)
        m.currentTime = 2.0
        m.split()
        val half = m.selectedClipID!!
        assertEquals(m.project.clips[1].id, half)
        m.tapClip(half); assertNull(m.selectedClipID)
        m.tapClip(half); assertEquals(half, m.selectedClipID)
    }
}

class AddClipsTest {
    @org.junit.Test fun newClipsGoIntoTheNearestCut() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 4.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a, b)), null)
        val c = Clip(mediaFile = "c.mp4", sourceDuration = 2.0)
        m.currentTime = 3.5            // nearest cut: between a and b (4 s)
        m.addClips(listOf(c))
        assertEquals(listOf("a.mp4", "c.mp4", "b.mp4"), m.project.clips.map { it.mediaFile })
        assertEquals(c.id, m.selectedClipID)
        assertEquals(4.0, m.currentTime, 1e-9)
        m.currentTime = 9.9           // the end
        m.addClips(listOf(Clip(mediaFile = "d.mp4", sourceDuration = 1.0)))
        assertEquals("d.mp4", m.project.clips.last().mediaFile)
        m.undo(); assertEquals(3, m.project.clips.size)
    }
}

class MoveClipTest {
    @org.junit.Test fun heldClipLandsInItsNewPlace() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 2.0)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 2.0)
        val c = Clip(mediaFile = "c.mp4", sourceDuration = 2.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a, b, c)), null)
        m.moveClip(0, 2)
        assertEquals(listOf("b.mp4", "c.mp4", "a.mp4"), m.project.clips.map { it.mediaFile })
        assertEquals(a.id, m.selectedClipID)
        m.undo()
        assertEquals(listOf("a.mp4", "b.mp4", "c.mp4"), m.project.clips.map { it.mediaFile })
    }
}
