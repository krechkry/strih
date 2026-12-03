package cz.krechler.bombocut

import cz.krechler.bombocut.editor.ApplyKind
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.applyToAll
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
}
