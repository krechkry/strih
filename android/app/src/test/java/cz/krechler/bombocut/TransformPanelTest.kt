// Ported from Tests/TransformTests.swift (the placement math, the card, the trackball) and the Fill part of
// Tests/OverlayAutoZoomTests.swift, plus the Transform panel's writes into keyframes.
package cz.krechler.bombocut

import cz.krechler.bombocut.editor.Affine
import cz.krechler.bombocut.editor.BallRoll
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.Place
import cz.krechler.bombocut.editor.Pt
import cz.krechler.bombocut.editor.TransformTyping
import cz.krechler.bombocut.editor.TurnedCard
import cz.krechler.bombocut.editor.anchorMoved
import cz.krechler.bombocut.editor.editPlace
import cz.krechler.bombocut.editor.editedTransform
import cz.krechler.bombocut.editor.fillOverlay
import cz.krechler.bombocut.editor.setDesqueeze
import cz.krechler.bombocut.editor.setPlace
import cz.krechler.bombocut.editor.toggleKeyframe
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs

class TransformPanelTest {
    private fun model(p: Project): EditorModel = EditorModel(p, null)
    private fun layer(m: EditorModel, o: Overlay) = m.project.overlays.first { it.id == o.id }

    /** Scale and rotation go around the anchor: the anchor's own point stays where it is. */
    @Test fun scaleAndRotationGoAroundTheAnchor() {
        val t = ClipTransform(anchorX = 0.5)
        val before = Place.anchorOnCanvas(t, 800.0, 400.0, 1000.0, 1000.0)
        val p = Place.onCanvas(t.copy(scale = 2.0, rotation = 1.0), 800.0, 400.0, 1000.0, 1000.0).apply(Pt(400.0, 0.0))
        assertEquals(before.x, p.x, 0.01)
        assertEquals(before.y, p.y, 0.01)
    }

    /** Moving the anchor never moves the picture. */
    @Test fun movingTheAnchorKeepsThePicture() {
        val t = ClipTransform(0.1, 0.2, 1.7, 0.6, stretchX = 1.4)
        fun corner(t: ClipTransform) = Place.onCanvas(t, 600.0, 400.0, 1080.0, 1920.0).apply(Pt(-300.0, -200.0))
        val a = corner(t); val b = corner(Place.withAnchor(t, 0.3, -0.4, 600.0, 400.0, 1080.0, 1920.0))
        assertEquals(a.x, b.x, 0.01)
        assertEquals(a.y, b.y, 0.01)
        // dragged on screen: the pivot lands under the finger
        val q = Place.anchorOnCanvas(Place.anchoredAt(t, Pt(500.0, 800.0), 600.0, 400.0, 1080.0, 1920.0), 600.0, 400.0, 1080.0, 1920.0)
        assertEquals(500.0, q.x, 0.01)
        assertEquals(800.0, q.y, 0.01)
    }

    @Test fun fingersMoveTheAnchor() {
        val n = Place.moved(ClipTransform(), Affine.move(50.0, -20.0), 500.0, 500.0, 1000.0, 1000.0)
        assertEquals(0.05, n.x, 1e-6)
        assertEquals(-0.02, n.y, 1e-6)
        assertEquals(1.0, n.scale, 1e-6)
        // two fingers: twice as far apart around (500, 500), the picture's middle stays there
        val z = Place.moved(ClipTransform(), Affine.fingers(Pt(500.0, 500.0), Pt(500.0, 500.0), 2.0, 0.3), 500.0, 500.0, 1000.0, 1000.0)
        assertEquals(2.0, z.scale, 1e-6)
        assertEquals(0.3, z.rotation, 1e-6)
        assertEquals(0.0, z.x, 1e-6)
    }

    /** No turn = no card; a quarter turn around Y is an edge-on sliver; past it the back shows mirrored. */
    @Test fun cardTurns() {
        val mid = Pt(540.0, 960.0)
        fun card(t: ClipTransform) = TurnedCard.of(t, mid, 1080.0, 1920.0)
        assertNull(card(ClipTransform()))
        val edge = card(ClipTransform(tiltY = PI / 2 * 0.999))!!
        assertTrue(abs(edge.apply(Pt(1080.0, 960.0)).x - edge.apply(Pt(0.0, 960.0)).x) < 5)
        assertTrue(edge.front)
        val back = card(ClipTransform(tiltY = PI * 2 / 3))!!
        assertFalse(back.front)
        assertTrue("mirrored", back.apply(Pt(0.0, 960.0)).x > back.apply(Pt(1080.0, 960.0)).x)
        // tilt X: the top goes away (narrower than the bottom)
        val k = card(ClipTransform(tiltX = 0.5))!!
        assertTrue(k.apply(Pt(1080.0, 0.0)).x - k.apply(Pt(0.0, 0.0)).x < k.apply(Pt(1080.0, 1920.0)).x - k.apply(Pt(0.0, 1920.0)).x)
    }

    @Test fun anglesComeBackFromTheMatrix() {
        val (x, y, z) = TurnedCard.angles(TurnedCard.rotation(ClipTransform(tiltX = 0.4, tiltY = -0.6, roll = 1.1)))
        assertEquals(0.4, x, 1e-6)
        assertEquals(-0.6, y, 1e-6)
        assertEquals(1.1, z, 1e-6)
    }

    /** Straight across locks to Y and leaves the others alone; angles click into straight ones. */
    @Test fun theBallLocksToAnAxis() {
        val b = BallRoll(ClipTransform(), 100.0)
        assertFalse(b.move(10.0, 0.0, 0.0, 1))
        assertTrue(b.move(10.0, 1.0, 0.0, 1))
        assertEquals(BallRoll.Lock.Y, b.lock)
        assertEquals(0.2, b.out.tiltY!!, 1e-9)
        assertEquals(0.0, b.out.tiltX!!, 1e-9)
        b.move(135.0, 40.0, 0.0, 1)
        assertEquals("a quarter turn clicks in", PI / 2, b.out.tiltY!!, 1e-9)
        val z = BallRoll(ClipTransform(), 100.0)
        z.move(1.0, 0.0, 0.2, 2)
        assertEquals(BallRoll.Lock.Z, z.lock)
        assertEquals(0.2, z.out.roll!!, 1e-9)
    }

    @Test fun typedNumbers() {
        assertEquals(12.5, TransformTyping.number(" 12,5 %")!!, 1e-9)
        assertEquals(-90.0, TransformTyping.number("-90°")!!, 1e-9)
        assertNull(TransformTyping.number("abc"))
        assertEquals("50", TransformTyping.text(50.02))
        assertEquals("33.3", TransformTyping.text(33.33))
    }

    /** A layer with keyframes: the panel writes the keyframe at the playhead, or a new one there (M-12). */
    @Test fun theLayerPanelWritesTheKeyframe() {
        val o = Overlay(kind = OverlayKind.Image("pic.png"), start = 1.0, duration = 4.0, aspect = 1.0)
        val m = model(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mov", sourceDuration = 6.0)), overlays = listOf(o)))
        m.selectedOverlayID = o.id
        m.currentTime = 1.0
        m.toggleKeyframe()
        assertEquals(1, layer(m, o).keys.size)
        m.currentTime = 3.0
        m.editPlace { it.copy(scale = 2.0) }
        assertEquals("live, not saved yet", 1, layer(m, o).keys.size)
        assertEquals(2.0, m.editedTransform!!.scale, 1e-9)
        m.liveEnded()
        assertEquals(2, layer(m, o).keys.size)
        assertEquals(2.0, layer(m, o).keys[1].transform.scale, 1e-9)
        m.undo()
        assertEquals(1, layer(m, o).keys.size)
    }

    /** Defaults are left out of the project, like iOS writes them. */
    @Test fun defaultsAreNotStored() {
        val c = Clip(mediaFile = "a.mov", sourceDuration = 6.0, aspect = 1.0)
        val m = model(Project(name = "t", clips = listOf(c)))
        m.selectedClipID = c.id
        m.setPlace { it.copy(stretchX = 1.0, stretchY = 2.0, perspective = 0.5, tiltX = 0.0) }
        val t = m.project.clips[0].transform
        assertNull(t.stretchX); assertNull(t.perspective); assertNull(t.tiltX)
        assertEquals(2.0, t.stretchY!!, 1e-9)
        m.setPlace { m.anchorMoved(it, 0.25, 0.0) }
        assertNotNull(m.project.clips[0].transform.anchorX)
        // de-squeeze: the shape gets wider, Off brings it back
        m.setDesqueeze(2.0)
        assertEquals(2.0, m.project.clips[0].aspect!!, 1e-9)
        m.setDesqueeze(1.0)
        assertEquals(1.0, m.project.clips[0].aspect!!, 1e-9)
        assertNull(m.project.clips[0].desqueeze)
    }

    /** Fill: the layer covers the whole frame, centered and upright, one undo step. */
    @Test fun fillALayer() {
        val o = Overlay(kind = OverlayKind.Image("pic.png"), start = 1.0, duration = 4.0, aspect = 1.0, transform = ClipTransform(0.2, -0.1, 0.5, 0.3))
        val m = model(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mov", sourceDuration = 6.0)), overlays = listOf(o)))
        m.selectedOverlayID = o.id
        m.fillOverlay()
        val t = layer(m, o).transform
        assertEquals(0.0, t.x, 1e-9)
        assertEquals(0.0, t.rotation, 1e-9)
        val (bw, bh) = layer(m, o).baseFraction(m.project.canvas.aspect)
        assertTrue(bw * t.scale >= 0.999 && bh * t.scale >= 0.999)
        m.undo()
        assertEquals(0.5, layer(m, o).transform.scale, 1e-9)
    }
}
