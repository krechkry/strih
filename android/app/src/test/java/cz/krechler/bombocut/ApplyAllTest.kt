package cz.krechler.bombocut

import cz.krechler.bombocut.editor.ApplyKind
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.applyToAll
import cz.krechler.bombocut.editor.applyTextStyleAll
import cz.krechler.bombocut.editor.applySoundFadesAll
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.model.AnimPair
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Apply to all in Speed, Volume, Transition, Crop and Filters (iOS ApplyRow .speed .volume .animation .crop .filter). */
class ApplyAllTest {
    @Test fun clips() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, speed = 2.0, volume = 0.5, crop = CropRect(left = 0.1),
                     filter = LookFilter("bw"), anim = AnimPair(inAnim = MotionAnim.fade))
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 4.0)
        val pic = Clip(mediaFile = "p.jpg", sourceDuration = 3.0, still = true)
        val m = EditorModel(Project(name = "t", clips = listOf(a, b, pic)), null)
        m.selectedClipID = a.id
        for (k in ApplyKind.entries) m.applyToAll(k)
        val n = m.project.clips[1]
        assertEquals(2.0, n.speed, 1e-9); assertEquals(0.5, n.volume, 1e-9)
        assertEquals(0.1, n.crop!!.left, 1e-9); assertEquals("bw", n.filter!!.id); assertEquals(MotionAnim.fade, n.anim.inAnim)
        // a picture keeps its speed
        assertEquals(1.0, m.project.clips[2].speed, 1e-9)
        // one undo step each
        m.undo()
        assertNull(m.project.clips[1].filter)
    }

    @Test fun layerFilters() {
        val p1 = Overlay(kind = OverlayKind.Image("1.jpg"), filter = LookFilter("bw"))
        val p2 = Overlay(kind = OverlayKind.Image("2.jpg"))
        val t = Overlay(kind = OverlayKind.Text("hi"))
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 4.0)), overlays = listOf(p1, p2, t)), null)
        m.selectOverlay(p1.id)
        m.applyToAll(ApplyKind.filter)
        assertEquals("bw", m.project.overlays.first { it.id == p2.id }.filter?.id)
        assertNull(m.project.overlays.first { it.id == t.id }.filter)
        assertTrue(m.canUndo)
    }

    @Test fun textsAndSounds() {
        val a = Overlay(kind = OverlayKind.Text("a"), style = cz.krechler.bombocut.model.CaptionStyle(size = 0.2, x = 0.1, caps = true))
        val b = Overlay(kind = OverlayKind.Text("b"), style = cz.krechler.bombocut.model.CaptionStyle(x = -0.3))
        val s1 = cz.krechler.bombocut.model.AudioItem(file = "1.m4a", name = "1", sourceDuration = 5.0, start = 0.0, duration = 5.0, fadeIn = 1.0)
        val s2 = cz.krechler.bombocut.model.AudioItem(file = "2.m4a", name = "2", sourceDuration = 5.0, start = 0.0, duration = 5.0)
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 6.0)), overlays = listOf(a, b), audio = listOf(s1, s2)), null)
        m.selectOverlay(a.id)
        m.applyTextStyleAll()
        val nb = m.project.overlays.first { it.id == b.id }.style
        assertEquals(0.2, nb.size, 1e-9); assertTrue(nb.caps); assertEquals(-0.3, nb.x, 1e-9)
        m.selectedAudioID = s1.id; m.selectedOverlayID = null
        m.applySoundFadesAll()
        assertEquals(1.0, m.project.audio.first { it.id == s2.id }.fadeIn!!, 1e-9)
    }
}
