// Track where the subject gets lost (iOS SubjectTrackerTests ColorPrint, runTrackPasses, stepFixFrame).
package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.PickRect
import cz.krechler.bombocut.editor.TrackPick
import cz.krechler.bombocut.editor.canvasToSourceBox
import cz.krechler.bombocut.editor.mergedTrack
import cz.krechler.bombocut.editor.sourceBoxToCanvas
import cz.krechler.bombocut.editor.stepFixFrame
import cz.krechler.bombocut.engine.ColorPrint
import cz.krechler.bombocut.engine.LostWatch
import cz.krechler.bombocut.engine.RgbImage
import cz.krechler.bombocut.engine.TrackFix
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.FollowMode
import cz.krechler.bombocut.model.GrayImage
import cz.krechler.bombocut.model.PatchFollower
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.TrackSample
import cz.krechler.bombocut.model.Tracking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class TrackRunTest {
    private val box = listOf(0.25, 0.25, 0.5, 0.5)
    private fun filled(r: Double, g: Double, b: Double): RgbImage {
        val c = (255 shl 24) or ((r * 255).toInt() shl 16) or ((g * 255).toInt() shl 8) or (b * 255).toInt()
        return RgbImage(64, 64, IntArray(64 * 64) { c })
    }

    /** The colors tell a yellow carton from a white ceiling, and don't mind it getting darker. */
    @Test fun colorsNoticeAnotherThing() {
        val yellow = ColorPrint.of(filled(0.95, 0.85, 0.2), box)!!
        val darker = ColorPrint.of(filled(0.8, 0.7, 0.15), box)!!
        val white = ColorPrint.of(filled(0.93, 0.93, 0.92), box)!!
        assertTrue(yellow.likeness(darker) > 0.9f)
        assertTrue(yellow.likeness(white) < 0.2f)
    }

    /** Lost: 8 frames it could not follow, or 6 with another color; those frames are dropped, a moment is forgiven. */
    @Test fun lostAfterAFewFrames() {
        val yellow = ColorPrint.of(filled(0.95, 0.85, 0.2), box)!!; val white = ColorPrint.of(filled(0.93, 0.93, 0.92), box)!!
        val w = LostWatch()
        repeat(5) { assertEquals(0, w.step(0, yellow)) }
        repeat(5) { assertEquals(0, w.step(0, white)) }
        assertEquals("back again", 0, w.step(0, yellow))
        repeat(5) { assertEquals(0, w.step(0, white)) }
        assertEquals(6, w.step(0, white))
        val v = LostWatch()
        for (k in 1..7) assertEquals(0, v.step(k, yellow))
        assertEquals(8, v.step(8, yellow))
    }

    /** Nothing to hold on to counts up, a picture that can be followed starts over. */
    @Test fun theFollowerSaysWhenItCanNot() {
        val dots = GrayImage(160, 120, FloatArray(160 * 120) { i -> val x = i % 160; val y = i / 160; if ((x / 7 + y / 5 * 3) % 4 == 0) 220f else 40f + (x * 31 + y * 17) % 60 })
        val flat = GrayImage(160, 120, FloatArray(160 * 120) { 90f })
        val f = PatchFollower(box, 160.0, 120.0)
        f.step(dots); f.step(dots)
        assertEquals(0, f.missed)
        repeat(4) { f.step(flat) }
        assertTrue(f.missed >= 3)
    }

    private fun s(t: Double, x: Double = 0.5) = TrackSample(t, x, 0.5, 0.2, 0.2)

    @Test fun aNewPassReplacesOnlyItsStretch() {
        val old = listOf(s(0.0), s(1.0), s(2.0), s(3.0))
        val n = mergedTrack(old, listOf(s(2.0, 0.6), s(2.5, 0.6)), 1.5..4.0, fresh = false)
        assertEquals(listOf(0.0, 1.0, 2.0, 2.5), n.map { it.t }); assertEquals(0.6, n[2].x, 0.0)
        assertEquals(listOf(2.0, 2.5), mergedTrack(old, listOf(s(2.0), s(2.0), s(2.5)), 1.5..4.0, fresh = true).map { it.t })
    }

    /** The box on the canvas and the box in the footage are the same one. */
    @Test fun boxesGoBothWays() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 3.0, outPoint = 3.0, aspect = 1.0, transform = ClipTransform(x = 0.1, y = -0.05, scale = 1.4))
        val m = EditorModel(Project(name = "t", clips = listOf(c)), null)
        m.currentTime = 1.0
        val r = m.sourceBoxToCanvas(c, TrackSample(1.0, 0.45, 0.55, 0.2, 0.3))
        val b = m.canvasToSourceBox((r.l + r.r) / 2, (r.t + r.b) / 2, r.list)!!.second
        assertEquals(0.35, b[0], 1e-6); assertEquals(0.40, b[1], 1e-6); assertEquals(0.2, b[2], 1e-6); assertEquals(0.3, b[3], 1e-6)
    }

    /** Fixing frame by frame: this frame's box is kept as its sample, the playhead goes one frame on. */
    @Test fun aFixedFrameIsKept() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 3.0, outPoint = 3.0, aspect = 9.0 / 16, tracking = Tracking(listOf(s(0.0), s(1.0), s(2.0))))
        val m = EditorModel(Project(name = "t", clips = listOf(c)), null)
        m.currentTime = 1.0
        TrackPick.fix = TrackFix(c.id, true, emptyList(), TrackFix.Settings(FollowMode.center, 0.5, null))
        TrackPick.rect = PickRect(0.6, 0.6, 0.8, 0.8)
        m.stepFixFrame(1)
        val at = m.project.clips[0].tracking!!.samples
        assertEquals(3, at.size); assertEquals(0.7, at[1].x, 1e-6); assertEquals(0.2, at[1].w, 1e-6)
        assertEquals(1.0 + 1.0 / 30, m.currentTime, 1e-9)
        TrackPick.fix = null; TrackPick.again()
    }
}
