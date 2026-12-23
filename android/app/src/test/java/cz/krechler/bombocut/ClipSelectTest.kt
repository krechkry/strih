package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Tapping clips in the timeline: pick, its quick menu, let go, pick another (iOS tapClip). After a split the second half
 *  is picked and can be let go and picked again (2026-12-02: it could not be picked again). */
class ClipSelectTest {
    @Test fun tapPicksAndLetsGo() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 4.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a, b)), null)
        m.tapClip(a.id); assertEquals(a.id, m.selectedClipID); assertNull(m.quickMenu)
        m.tapClip(a.id); assertEquals(a.id, m.selectedClipID); assertEquals(a.id, m.quickMenu)
        m.tapClip(a.id); assertNull(m.selectedClipID); assertNull(m.quickMenu)
        m.tapClip(a.id); m.tapClip(a.id); m.tapClip(b.id); assertEquals(b.id, m.selectedClipID); assertNull(m.quickMenu)
        // only exporting (the free week is over): no menu
        m.locked = true
        m.tapClip(b.id); assertNull(m.selectedClipID)
    }

    @Test fun secondHalfAfterSplit() {
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 4.0))), null)
        m.currentTime = 2.0
        m.split()
        val half = m.selectedClipID!!
        assertEquals(m.project.clips[1].id, half)
        m.tapClip(half); m.tapClip(half); assertNull(m.selectedClipID)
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

class FreezeTest {
    @org.junit.Test fun stillCutInWhereTheFrameWas() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a)), null)
        val still = Clip(mediaFile = "still.mp4", sourceDuration = 60.0, outPoint = 2.0, still = true)
        m.insertFreeze(a.id, 1.5, still)
        val c = m.project.clips
        assertEquals(listOf("a.mp4", "still.mp4", "a.mp4"), c.map { it.mediaFile })
        assertEquals(1.5, c[0].outPoint, 1e-9); assertEquals(1.5, c[2].inPoint, 1e-9)
        assertEquals(0.0, c[1].volume, 0.0)
        assertEquals(still.id, m.selectedClipID)
        assertEquals(1.5, m.currentTime, 1e-9)
        assertEquals(6.0, m.project.duration, 1e-9)
        m.undo(); assertEquals(1, m.project.clips.size)
        // at the very end: after the clip
        m.insertFreeze(a.id, 3.99, still.copy(id = java.util.UUID.randomUUID()))
        assertEquals(listOf("a.mp4", "still.mp4"), m.project.clips.map { it.mediaFile })
    }
}

class ReverseTest {
    @org.junit.Test fun frameOrderAndToggle() {
        // 30 fps, 1 s to 1.2 s: frames 35 down to 30
        assertEquals((35 downTo 30).toList(), cz.krechler.bombocut.engine.Reverser.order(300, 30.0, 1.0, 1.2))
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, inPoint = 1.0, outPoint = 3.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a)), null)
        m.setReversed(a.id, "reversed-x.mp4", 2.0)
        assertEquals("reversed-x.mp4", m.project.clips[0].mediaFile)
        assertEquals("a.mp4", m.project.clips[0].reversed!!.mediaFile)
        m.unreverse(a.id)
        assertEquals("a.mp4", m.project.clips[0].mediaFile)
        assertEquals(1.0, m.project.clips[0].inPoint, 1e-9)
    }

    /** A trimmed clip turned round: what sits on it stays where it is (it moved by the trimmed start before). */
    @org.junit.Test fun layersAndSoundsStay() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 12.0, inPoint = 2.0, outPoint = 8.0)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 10.0)
        fun text(at: Double) = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Text("x"), start = at, duration = 1.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a, b), overlays = listOf(text(1.0), text(5.0), text(7.0)),
                                    audio = listOf(cz.krechler.bombocut.model.AudioItem(file = "s.m4a", name = "s", sourceDuration = 9.0, start = 2.0, duration = 3.0))), null)
        fun starts() = m.project.overlays.map { it.start }
        m.setReversed(a.id, "r.mp4", 6.0)
        assertEquals(listOf(1.0, 5.0, 7.0), starts())
        assertEquals(2.0, m.project.audio[0].start, 1e-9)
        m.unreverse(a.id)
        assertEquals(listOf(1.0, 5.0, 7.0), starts())
        // the turned file came out a bit shorter: what sits on the next clip goes with it
        m.setReversed(a.id, "r.mp4", 5.9)
        starts().zip(listOf(1.0, 5.0, 6.9)).forEach { (x, y) -> assertEquals(y, x, 1e-6) }
    }
}
