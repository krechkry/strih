package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.canvasToSourceBox
import cz.krechler.bombocut.editor.removePin
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.setPin
import cz.krechler.bombocut.editor.setPinFollows
import cz.krechler.bombocut.editor.startPinPick
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipMap
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.GrayImage
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.PatchFollower
import cz.krechler.bombocut.model.PinSample
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.shownPose
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Track on a layer (iOS PatchFollower, PinPath, setPinFollows / removePin). */
class TrackTest {
    private fun blobs(w: Int, h: Int, dx: Double, dy: Double): GrayImage {
        val rnd = java.util.Random(11)
        val r = List(200) { doubleArrayOf(rnd.nextDouble() * w, rnd.nextDouble() * h, 6 + rnd.nextDouble() * 30, 6 + rnd.nextDouble() * 30, rnd.nextDouble() * 200 - 100) }
        return GrayImage(w, h, FloatArray(w * h) { i ->
            val x = i % w - dx; val y = i / w - dy
            var v = 128.0
            for (q in r) {
                val ix = (minOf(x - q[0], q[0] + q[2] - x) + 0.5).coerceIn(0.0, 1.0)
                val iy = (minOf(y - q[1], q[1] + q[3] - y) + 0.5).coerceIn(0.0, 1.0)
                v += q[4] * ix * iy * 0.5
            }
            v.coerceIn(0.0, 255.0).toFloat()
        })
    }

    @Test fun followsAPatch() {
        val f = PatchFollower(listOf(0.4, 0.4, 0.2, 0.2), 320.0, 180.0)
        for (k in 0..4) f.step(blobs(320, 180, 2.0 * k, 1.0 * k))
        val s = f.sample(0.0)
        // 8 px right and 4 px down over the run
        assertEquals(0.5 + 8.0 / 320, s.x, 0.004)
        assertEquals(0.5 + 4.0 / 180, s.y, 0.006)
        assertEquals(0.0, s.a, 0.01)
    }

    @Test fun clipMapRoundTrip() {
        // a 16:9 clip fitted into a 9:16 canvas, moved and zoomed
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, aspect = 16.0 / 9,
                     transform = ClipTransform(x = 0.1, y = -0.05, scale = 1.5, rotation = 0.2))
        val m = ClipMap.map(c, 1.0, 9.0 / 16)
        // the middle of the footage sits where the clip was moved to
        val mid = ClipMap.apply(m, 0.5, 0.5)
        assertEquals(0.1, mid.first, 1e-6); assertEquals(-0.05, mid.second, 1e-6)
        val inv = ClipMap.inverse(m)!!
        val back = ClipMap.apply(inv, 0.23, -0.31)
        val again = ClipMap.apply(m, back.first, back.second)
        assertEquals(0.23, again.first, 1e-6); assertEquals(-0.31, again.second, 1e-6)
        // without a move: the right edge of the footage is at the canvas' right edge (fit, the clip as wide as the canvas)
        val plain = ClipMap.map(c.copy(transform = ClipTransform()), 1.0, 9.0 / 16)
        assertEquals(0.5, ClipMap.apply(plain, 1.0, 0.5).first, 1e-6)
    }

    @Test fun pinnedLayerFollowsThePoint() {
        val clip = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, aspect = 9.0 / 16)
        val text = Overlay(kind = OverlayKind.Text("Hi"), start = 0.0, duration = 3.0, transform = ClipTransform(x = 0.05, y = 0.1))
        val m = EditorModel(Project(name = "t", clips = listOf(clip), overlays = listOf(text)), null)
        m.selectOverlay(text.id)
        m.currentTime = 1.0
        assertTrue(m.startPinPick())
        assertEquals(text.id, m.pinPick)
        val box = m.canvasToSourceBox(0.5, 0.5)!!
        assertEquals(0, box.first)
        assertEquals(0.5, box.second[0] + box.second[2] / 2, 1e-6)
        // the point moves 0.1 of the frame to the right between 1 s and 2 s
        val samples = (0..60).map { PinSample(1.0 + it / 60.0, 0.5 + 0.1 * it / 60.0, 0.5, 0.0, 0.0) }
        m.setPin(text.id, "a.mp4", 1.0, samples, box.second, 1.0)
        val o = m.project.overlays[0]
        assertNotNull(o.pin)
        assertEquals(0.05, m.project.shownPose(o, 1.0).first.x, 1e-6)
        // the canvas is the clip's own shape: the layer moves the same 0.1 of the width, keeping its offset
        assertEquals(0.15, m.project.shownPose(o, 2.0).first.x, 1e-3)
        assertEquals(0.1, m.project.shownPose(o, 2.0).first.y, 1e-6)
        m.setPinFollows(position = false)
        assertFalse(m.project.overlays[0].pin!!.position)
        assertEquals(0.05, m.project.shownPose(m.project.overlays[0], 2.0).first.x, 1e-6)
        m.removePin()
        assertNull(m.project.overlays[0].pin)
        m.undo()
        assertNotNull(m.project.overlays[0].pin)
    }

    @Test fun stillClipsCannotBeTracked() {
        val clip = Clip(mediaFile = "a.jpg", sourceDuration = 4.0, still = true)
        val text = Overlay(kind = OverlayKind.Text("Hi"), start = 0.0, duration = 3.0)
        val m = EditorModel(Project(name = "t", clips = listOf(clip), overlays = listOf(text)), null)
        m.selectOverlay(text.id)
        assertFalse(m.startPinPick())
    }
}
