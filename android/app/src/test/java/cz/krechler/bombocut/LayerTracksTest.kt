package cz.krechler.bombocut

import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.LayerEdits
import cz.krechler.bombocut.model.LayerFreeze
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKey
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.changingEffects
import cz.krechler.bombocut.model.effectsAt
import cz.krechler.bombocut.model.reversing
import cz.krechler.bombocut.model.unreversed
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** iOS 1.4: a video in an upper track does what a clip does (TrackMoveTests on the iPhone). */
class LayerTracksTest {
    private fun clip(file: String, len: Double = 4.0) = Clip(mediaFile = file, sourceDuration = 10.0, inPoint = 1.0, outPoint = 1.0 + len, aspect = 9.0 / 16)
    private val a = clip("a.mp4"); private val b = clip("b.mp4", 3.0); private val c = clip("c.mp4", 2.0)
    private val p = Project(name = "t", clips = listOf(a, b, c))

    @Test fun clipUpAndBackDown() {
        val (up, id) = LayerEdits.toLayer(p, b.id)!!
        assertEquals(listOf(a.id, c.id), up.clips.map { it.id })
        val o = up.overlays.single { it.id == id }
        assertEquals(4.0, o.start, 1e-9)
        assertEquals(3.0, o.duration, 1e-9)
        assertEquals(OverlayKind.Video("b.mp4", 10.0, 1.0), o.kind)
        // down again: same file and part, at the cut nearest to where it starts (the end of a), same size
        val (down, cid) = LayerEdits.toMainTrack(up, id)!!
        assertEquals(listOf(a.id, cid, c.id), down.clips.map { it.id })
        val back = down.clips[1]
        assertEquals("b.mp4", back.mediaFile)
        assertEquals(1.0, back.inPoint, 1e-9); assertEquals(4.0, back.outPoint, 1e-9)
        assertEquals(1.0, back.transform.scale, 1e-9)
        assertEquals(0, down.overlays.size)
        // a single clip can't go up (the main track would be empty)
        assertNull(LayerEdits.toLayer(Project(name = "one", clips = listOf(a)), a.id))
    }

    @Test fun fitAndFill() {
        val o = Overlay(kind = OverlayKind.Video("v.mp4", 5.0, 0.0), aspect = 16.0 / 9)
        // a wide video on a 9:16 canvas: Fit = the canvas width (70 % at scale 1), Fill = the canvas height
        assertEquals(1 / 0.7, LayerEdits.fitTransform(o, false, 9.0 / 16).scale, 1e-9)
        assertEquals((16.0 / 9) / (9.0 / 16) / 0.7, LayerEdits.fitTransform(o, true, 9.0 / 16).scale, 1e-6)
    }

    @Test fun reverseAndBack() {
        val o = Overlay(kind = OverlayKind.Video("v.mp4", 10.0, 2.0), start = 1.0, duration = 3.0)
        val r = o.reversing("rev.mp4", 3.0)
        assertEquals(OverlayKind.Video("rev.mp4", 3.0, 0.0), r.kind)
        assertEquals("v.mp4", r.reversed!!.mediaFile)
        val f = r.unreversed()
        assertEquals(o.kind, f.kind)
        assertNull(f.reversed)
    }

    @Test fun adjustOnKeyframes() {
        val o = Overlay(kind = OverlayKind.Image("p.jpg"), start = 0.0, duration = 4.0,
                        keys = listOf(OverlayKey(t = 0.0, transform = ClipTransform(), opacity = 1.0),
                                      OverlayKey(t = 2.0, transform = ClipTransform(), opacity = 1.0)))
        // the keyframe at 2 s gets its own exposure: between the keyframes the exposure moves, after it stays
        val n = o.changingEffects(2.0) { it.copy(exposure = 0.5) }
        assertEquals(0.5, n.effectsAt(3.0).exposure, 1e-9)
        assertEquals(0.0, n.effectsAt(0.0).exposure, 1e-9)
        val mid = n.effectsAt(1.0).exposure
        assert(mid > 0.0 && mid < 0.5)
        // without keyframes: the fixed values
        assertEquals(0.3, Overlay(kind = OverlayKind.Text("x")).changingEffects(1.0) { it.copy(exposure = 0.3) }.effects.exposure, 1e-9)
        assertEquals(Effects(), o.effectsAt(1.0))
    }

    @Test fun freezeInTheMiddleOfALayer() {
        val v = Overlay(kind = OverlayKind.Video("v.mp4", 10.0, 0.0), start = 1.0, duration = 4.0, track = 0)
        val after = Overlay(kind = OverlayKind.Text("later"), start = 6.0, duration = 1.0, track = 0)
        val other = Overlay(kind = OverlayKind.Text("other row"), start = 6.0, duration = 1.0, track = 1)
        val q = Project(name = "f", clips = listOf(a), overlays = listOf(v, after, other))
        val still = LayerFreeze.still(v, 3.0, 3.0, "freeze.jpg")
        val halves = cz.krechler.bombocut.editor.overlayHalves(v, 3.0)
        assertNotNull(halves)
        val r = LayerFreeze.place(q, v.id, 3.0, still, halves)
        assertEquals(listOf(1.0, 3.0, 5.0, 8.0, 6.0), r.overlays.map { it.start })
        assertEquals(OverlayKind.Image("freeze.jpg"), r.overlays[1].kind)
        assertEquals(2.0, r.overlays[0].duration, 1e-9)
        assertEquals(OverlayKind.Video("v.mp4", 10.0, 2.0), r.overlays[2].kind)
    }
}
