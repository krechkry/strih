// The fingers on the preview: the view's zoom (ported from Tests/CurveMaskTests.swift, ViewZoom), what a moved picture
// snaps to (iOS transformChanged), the scrub inside a panel, before / after, the track box.
package cz.krechler.bombocut

import cz.krechler.bombocut.editor.Affine
import cz.krechler.bombocut.editor.Dim
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.FingerMove
import cz.krechler.bombocut.editor.PickRect
import cz.krechler.bombocut.editor.PreviewMove
import cz.krechler.bombocut.editor.PreviewScrub
import cz.krechler.bombocut.editor.PreviewStage
import cz.krechler.bombocut.editor.Pt
import cz.krechler.bombocut.editor.SnapGuide
import cz.krechler.bombocut.editor.SnapRules
import cz.krechler.bombocut.editor.ViewZoom
import cz.krechler.bombocut.editor.hasAnyEffects
import cz.krechler.bombocut.editor.loopSpan
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.transformTarget
import cz.krechler.bombocut.editor.withoutEffects
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SafeZone
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI

class PreviewFingersTest {
    private val canvas = Dim(300.0, 400.0)
    private val none = Pt(0.0, 0.0)

    @Test fun pinchZoomsAroundTheFingers() {
        val at = Pt(75.0, 100.0)
        val (z, o) = ViewZoom.pinch(1.0, none, at, at, 2.0, canvas, canvas)
        assertEquals(2.0, z, 0.001)
        val q = ViewZoom.content(at, z, o, canvas)
        assertEquals(75.0, q.x, 0.001); assertEquals(100.0, q.y, 0.001)
    }

    @Test fun twoFingersMoveTheZoomedPicture() {
        val (z, o) = ViewZoom.pinch(2.0, none, Pt(150.0, 200.0), Pt(190.0, 200.0), 1.0, canvas, canvas)
        assertEquals(2.0, z, 0.001); assertEquals(40.0, o.x, 0.001); assertEquals(0.0, o.y, 0.001)
    }

    @Test fun zoomAndMoveTogether() {
        val from = Pt(100.0, 120.0); val to = Pt(140.0, 150.0); val o0 = Pt(10.0, -20.0)
        val (z, o) = ViewZoom.pinch(1.5, o0, from, to, 1.6, canvas, canvas)
        assertEquals(2.4, z, 0.001)
        val s = ViewZoom.screen(ViewZoom.content(from, 1.5, o0, canvas), z, o, canvas)
        assertEquals(to.x, s.x, 0.001); assertEquals(to.y, s.y, 0.001)
    }

    @Test fun theMoveStopsAtThePicturesEdges() {
        val (_, far) = ViewZoom.pinch(2.0, none, Pt(150.0, 200.0), Pt(900.0, -900.0), 1.0, canvas, canvas)
        assertEquals(150.0, far.x, 0.001); assertEquals(-200.0, far.y, 0.001)
        assertEquals(0.0, ViewZoom.screen(Pt(0.0, 0.0), 2.0, far, canvas).x, 0.001)
        assertEquals(400.0, ViewZoom.screen(Pt(0.0, 400.0), 2.0, far, canvas).y, 0.001)
        assertEquals(none, ViewZoom.clamp(Pt(50.0, 50.0), 1.0, canvas, canvas))
        // a narrow picture in a wide preview: no sideways move until it is wider than the preview
        val wide = Dim(600.0, 400.0)
        assertEquals(0.0, ViewZoom.clamp(Pt(80.0, 0.0), 1.5, canvas, wide).x, 0.0)
        assertEquals(80.0, ViewZoom.clamp(Pt(80.0, 0.0), 3.0, canvas, wide).x, 0.0)
    }

    @Test fun zoomStaysBetweenFitAndEight() {
        val m = Pt(150.0, 200.0)
        assertEquals(1.0 to none, ViewZoom.pinch(1.0, none, m, m, 0.3, canvas, canvas))
        assertEquals(ViewZoom.most, ViewZoom.pinch(6.0, none, m, m, 3.0, canvas, canvas).first, 0.0)
    }

    @Test fun aSelectedClipFollowsTheFingersWhileZoomed() {
        val p = ViewZoom.onPicture(Affine.move(30.0, 0.0), 3.0, Pt(20.0, 10.0), canvas)
        assertEquals(10.0, p.tx, 0.001); assertEquals(0.0, p.ty, 0.001)
        val f = Pt(120.0, 160.0)
        val pinch = Affine.fingers(f, f, 1.5, 0.0)
        val q = ViewZoom.onPicture(pinch, 3.0, Pt(20.0, 10.0), canvas)
        assertEquals(1.5, q.zoom, 0.001)
        val under = ViewZoom.content(f, 3.0, Pt(20.0, 10.0), canvas)
        val moved = q.apply(under)
        assertEquals(under.x, moved.x, 0.001); assertEquals(under.y, moved.y, 0.001)
    }

    /** The stage works with points of the whole preview: the canvas sits in the middle of it. */
    @Test fun stagePointsAreOnTheCanvas() {
        val s = PreviewStage().apply { aspect = 0.75; area = Dim(500.0, 400.0) }
        assertEquals(300.0, s.canvas.w, 1e-9)
        assertEquals(Pt(0.0, 0.0), s.content(Pt(100.0, 0.0)))
        s.moved(Affine.fingers(Pt(250.0, 200.0), Pt(250.0, 200.0), 3.0, 0.0), 1.0, none)
        assertEquals(3.0, s.zoom, 1e-9)
        assertEquals(150.0, s.content(Pt(250.0, 200.0)).x, 1e-6)
        s.zoom = 1.03; s.settle(); assertEquals(1.0, s.zoom, 0.0)
    }

    /** A finger that comes or goes carries on from where it was: nothing jumps. */
    @Test fun aSecondFingerCarriesOn() {
        val f = FingerMove()
        f.update(listOf(1L to Pt(0.0, 0.0)))
        assertEquals(10.0, f.update(listOf(1L to Pt(10.0, 0.0))).tx, 1e-9)
        assertEquals(10.0, f.update(listOf(1L to Pt(10.0, 0.0), 2L to Pt(110.0, 0.0))).tx, 1e-9)
        val g = f.update(listOf(1L to Pt(10.0, 0.0), 2L to Pt(210.0, 0.0)))
        assertEquals(2.0, g.zoom, 1e-9)
        // the point under the first finger stays under it (it was moved 10 to the right first)
        assertEquals(10.0, g.apply(Pt(0.0, 0.0)).x, 1e-9)
        // one lifts: the other alone moves it on, the size stays
        f.update(listOf(2L to Pt(210.0, 0.0)))
        val h = f.update(listOf(2L to Pt(215.0, 0.0)))
        assertEquals(2.0, h.zoom, 1e-9); assertEquals(15.0, h.apply(Pt(0.0, 0.0)).x, 1e-9)
    }

    @Test fun snapsToTheMiddleTheAngleAndTheSize() {
        val (t, g) = SnapRules.layer(ClipTransform(x = 0.01, y = -0.4, scale = 1.02, rotation = 0.05), 300.0, 400.0, 7.0)
        assertEquals(0.0, t.x, 0.0); assertEquals(1.0, t.scale, 0.0); assertEquals(0.0, t.rotation, 0.0)
        assertEquals(setOf(SnapGuide.centerX, SnapGuide.angle, SnapGuide.scale), g)
        // free of them: exactly where the fingers put it
        val free = ClipTransform(x = 0.2, y = 0.1, scale = 1.3, rotation = 0.3)
        assertEquals(free to emptySet<SnapGuide>(), SnapRules.layer(free, 300.0, 400.0, 7.0))
    }

    @Test fun clipsSnapToTheEdgesAndToFill() {
        // half as big, its left edge 5 points off the canvas edge
        val (t, g) = SnapRules.clip(ClipTransform(x = -0.25 + 5 / 300.0, y = 0.2, scale = 0.5), 300.0, 400.0, 1.7778, 300.0, 400.0, 7.0)
        assertTrue(SnapGuide.left in g); assertEquals(-0.25, t.x, 1e-9)
        // the size that just fills
        assertEquals(1.7778, SnapRules.clip(ClipTransform(y = 0.3, scale = 1.75), 300.0, 170.0, 1.7778, 300.0, 400.0, 7.0).first.scale, 1e-9)
        // turned by a quarter its sides swap
        val q = SnapRules.clip(ClipTransform(x = 0.2, y = 0.0, scale = 1.0, rotation = PI / 2), 200.0, 180.0, 3.0, 300.0, 400.0, 7.0)
        assertTrue(SnapGuide.right in q.second); assertEquals((150.0 - 90.0) / 300, q.first.x, 1e-9)
        // around its own anchor: no edges
        assertFalse(SnapGuide.left in SnapRules.clip(ClipTransform(x = -0.25, y = 0.2, scale = 0.5, anchorX = 0.3), 300.0, 400.0, 2.0, 300.0, 400.0, 7.0).second)
    }

    private fun project() = Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 4.0, outPoint = 4.0, aspect = 0.5625),
                                                   Clip(mediaFile = "b.mp4", sourceDuration = 4.0, outPoint = 4.0, aspect = 0.5625)),
                                    overlays = listOf(Overlay(kind = OverlayKind.Image("x.jpg"), start = 1.0, duration = 2.0, aspect = 1.0)))

    /** The fingers move only what is picked, when the playhead is on it; a gesture is one undo step. */
    @Test fun fingersMoveWhatIsPicked() {
        val m = EditorModel(project(), null)
        assertFalse(m.transformTarget)
        m.selectedClipID = m.project.clips[1].id
        assertFalse("the playhead is on the other clip", m.transformTarget)
        m.selectOverlay(m.project.overlays[0].id)
        val mv = PreviewMove(m)
        m.currentTime = 0.2
        assertFalse(mv.begin())
        m.currentTime = 1.5
        assertTrue(mv.begin())
        val c = Dim(300.0, 533.0)
        mv.change(Affine.move(60.0, 100.0), c, 7.0)
        assertEquals("nothing saved yet", 0.0, m.project.overlays[0].transform.x, 0.0)
        assertTrue(mv.change(Affine.move(90.0, 2.0), c, 7.0))
        assertEquals(setOf(SnapGuide.centerY, SnapGuide.scale, SnapGuide.angle), mv.guides)
        mv.end()
        assertEquals(0.3, m.project.overlays[0].transform.x, 1e-9)
        assertTrue(m.canUndo); m.undo(); assertFalse(m.canUndo)
        assertEquals(0.0, m.project.overlays[0].transform.x, 0.0)
    }

    /** With keyframes the fingers write into the one at the playhead (a new one when there is none). */
    @Test fun fingersWriteTheKeyframe() {
        val o = project().overlays[0]
        val keyed = o.changePose(1.0) { t, op -> t to op }.let { it.copy(keys = listOf(it.cutKey(1.0), it.cutKey(2.5))) }
        val m = EditorModel(project().copy(overlays = listOf(keyed)), null)
        m.selectOverlay(o.id); m.currentTime = 1.8
        val mv = PreviewMove(m); mv.begin()
        for (dx in 1..5) mv.change(Affine.move(20.0 * dx, 150.0), Dim(300.0, 533.0), 7.0)
        mv.end()
        val keys = m.project.overlays[0].keys
        assertEquals(3, keys.size); assertEquals(100.0 / 300, keys[1].transform.x, 1e-9)
    }

    @Test fun captionsMoveSizeAndTurn() {
        val cue = CaptionCue(text = "ahoj", words = emptyList(), start = 0.0, end = 2.0)
        val caps = Captions("cs", listOf(CaptionWord("ahoj", 0.0, 2.0)), listOf(cue), CaptionStyle(y = 0.7, size = 0.06))
        val m = EditorModel(project().copy(captionTracks = listOf(caps)), null)
        m.selectedCue = 0 to cue.id
        m.currentTime = 1.0
        val mv = PreviewMove(m)
        assertTrue(mv.begin()); assertTrue(mv.captions)
        val c = Dim(300.0, 400.0)
        mv.change(Affine.fingers(Pt(150.0, 280.0), Pt(200.0, 205.0), 2.0, 0.5), c, 7.0)
        mv.end()
        val st = m.project.captionTracks[0].style
        assertEquals(50.0 / 300, st.x, 1e-6)
        assertEquals("caught on the middle", 0.5, st.y, 1e-9)
        assertEquals(0.12, st.size, 1e-9); assertEquals(0.5, st.rotation, 1e-9)
    }

    @Test fun theAppsAreaWarns() {
        val c = Dim(1080.0, 1920.0)
        assertFalse(PreviewMove.reaches(SafeZone.off, Pt(0.0, 0.0), 500.0, 500.0, 0.0, c))
        assertFalse(PreviewMove.reaches(SafeZone.reels, Pt(500.0, 900.0), 300.0, 100.0, 0.0, c))
        assertTrue(PreviewMove.reaches(SafeZone.reels, Pt(500.0, 1600.0), 300.0, 100.0, 0.0, c))
        assertTrue("turned upright it is too tall", PreviewMove.reaches(SafeZone.reels, Pt(500.0, 400.0), 500.0, 100.0, PI / 2, c))
    }

    @Test fun scrubbingStaysInsideTheItem() {
        // the picture's whole width is the whole item, on frames, never past its last one
        assertEquals(3.0, PreviewScrub.time(2.0, 150.0, 300.0, 2.0, 4.0), 1e-9)
        assertEquals(4.0 - 1.0 / 30, PreviewScrub.time(2.0, 900.0, 300.0, 2.0, 4.0), 1e-9)
        assertEquals(2.0, PreviewScrub.time(2.0, -900.0, 300.0, 2.0, 4.0), 1e-9)
    }

    @Test fun playLoopsWhatThePanelIsOn() {
        val m = EditorModel(project(), null)
        assertNull(m.loopSpan("adjust"))
        m.selectedClipID = m.project.clips[1].id
        assertEquals(4.0 to 8.0, m.loopSpan("adjust"))
        m.transitionAtStart = true
        assertEquals(3.6, m.loopSpan("transition")!!.first, 1e-9)
        assertEquals(4.4, m.loopSpan("transition")!!.second, 1e-9)
        m.selectOverlay(m.project.overlays[0].id)
        assertNull(m.loopSpan("adjust")); assertEquals(1.0 to 3.0, m.loopSpan("autozoom"))
    }

    @Test fun beforeAfterTakesOnlyTheLooks() {
        val p = project()
        assertFalse(p.hasAnyEffects)
        val q = p.copy(clips = p.clips.map { it.copy(effects = Effects(exposure = 0.5), speed = 2.0) })
        assertTrue(q.hasAnyEffects)
        val off = q.withoutEffects()
        assertFalse(off.hasAnyEffects); assertEquals(2.0, off.clips[0].speed, 0.0)
        assertEquals(q.duration, off.duration, 0.0)
    }

    @Test fun theTrackBoxIsFixedByItsCorners() {
        val b = PickRect(0.2, 0.2, 0.6, 0.6)
        val s = b.sized(2, 0.1, -0.1, 0.05, 0.05)
        assertEquals(PickRect(0.2, 0.2, 0.7, 0.5).r, s.r, 1e-9); assertEquals(0.5, s.b, 1e-9); assertEquals(0.2, s.l, 1e-9)
        assertEquals("never gone", 0.05, b.sized(0, 0.4, 0.4, 0.05, 0.05).w, 1e-9)
        val a = PickRect.around(Pt(0.5, 0.5), 0.3, 0.5625)
        assertEquals(0.3, a.w, 1e-9); assertEquals(0.3 * 0.5625, a.h, 1e-9)
    }
}
