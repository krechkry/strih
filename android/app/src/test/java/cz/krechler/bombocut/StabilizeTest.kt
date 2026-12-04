package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.editStabilization
import cz.krechler.bombocut.editor.editedStabilization
import cz.krechler.bombocut.editor.removeStabilization
import cz.krechler.bombocut.editor.setStabilizationPath
import cz.krechler.bombocut.engine.ClipPlacement
import cz.krechler.bombocut.engine.FrameReader
import cz.krechler.bombocut.model.CameraMotion
import cz.krechler.bombocut.model.CameraPathBuilder
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.GrayImage
import cz.krechler.bombocut.model.PathSample
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.StabMode
import cz.krechler.bombocut.model.StabPose
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.cos
import kotlin.math.sin

/** Stabilize: the motion analysis (iOS Analyzer CameraMotion, GrayImage, LucasKanade), the edits and the render matrix. */
class StabilizeTest {
    /** A textured test picture: random gray rectangles (lots of corners), smooth enough for Lucas-Kanade. */
    private fun scene(w: Int, h: Int): (Double, Double) -> Float {
        val rnd = java.util.Random(7)
        val rects = List(260) { doubleArrayOf(rnd.nextDouble() * w * 1.2 - w * 0.1, rnd.nextDouble() * h * 1.2 - h * 0.1,
                                               8 + rnd.nextDouble() * 40, 8 + rnd.nextDouble() * 40, rnd.nextDouble() * 200 - 100) }
        return { x, y ->
            var v = 128.0
            for (r in rects) {
                // soft edges (about a pixel) so the picture can be sampled anywhere
                val ix = (minOf(x - r[0], r[0] + r[2] - x) + 0.5).coerceIn(0.0, 1.0)
                val iy = (minOf(y - r[1], r[1] + r[3] - y) + 0.5).coerceIn(0.0, 1.0)
                v += r[4] * ix * iy * 0.5
            }
            v.coerceIn(0.0, 255.0).toFloat()
        }
    }

    /** The scene seen by a camera turned by `angle` (y down: + = clockwise) and shifted by (dx, dy) pixels. */
    private fun frame(w: Int, h: Int, dx: Double, dy: Double, angle: Double = 0.0): GrayImage {
        val f = scene(w, h)
        val c = cos(angle); val s = sin(angle)
        return GrayImage(w, h, FloatArray(w * h) { i ->
            val x = i % w - w / 2.0 - dx; val y = i / w - h / 2.0 - dy
            // inverse of: turn around the middle, then shift
            f(c * x + s * y + w / 2.0, -s * x + c * y + h / 2.0)
        })
    }

    @Test fun estimatesAShift() {
        val a = frame(320, 180, 0.0, 0.0)
        val b = frame(320, 180, 3.0, -2.0)
        val m = CameraMotion.estimate(a, b)
        assertNotNull(m)
        // y up: the picture moving 2 px up (y down -2) is +2
        assertEquals(3.0, m!!.dx, 0.25)
        assertEquals(2.0, m.dy, 0.25)
        assertEquals(0.0, m.angle, 0.004)
        assertEquals(0.0, m.logScale, 0.004)
    }

    @Test fun estimatesATurn() {
        val a = frame(320, 180, 0.0, 0.0)
        val b = frame(320, 180, 0.0, 0.0, angle = 0.02)
        val m = CameraMotion.estimate(a, b)!!
        // turned clockwise on screen (y down) is counterclockwise negative in y-up terms
        assertEquals(-0.02, m.angle, 0.004)
        assertEquals(0.0, m.dx, 0.5)
    }

    @Test fun fitIgnoresThingsMovingInTheShot() {
        val src = mutableListOf<Pair<Double, Double>>(); val dst = mutableListOf<Pair<Double, Double>>()
        val rnd = java.util.Random(3)
        repeat(80) {
            val x = rnd.nextDouble() * 400 - 200; val y = rnd.nextDouble() * 200 - 100
            src += x to y
            // 70 % move with the camera (shift 5, 1), the rest are a rider going the other way
            dst += if (it % 10 < 7) (x + 5) to (y + 1) else (x - 20) to (y + 8)
        }
        val m = CameraMotion.fit(src, dst, 1.0)!!
        assertEquals(5.0, m.dx, 1e-6)
        assertEquals(1.0, m.dy, 1e-6)
        assertEquals(0.7, m.inliers, 0.01)
    }

    @Test fun pathAddsUpTheMotion() {
        val b = CameraPathBuilder()
        for (k in 0..3) b.add(k / 30.0, frame(320, 180, 2.0 * k, 0.0))
        val last = b.samples.last()
        // moved 6 px right over the run: the alignment moves it back 6 / 320 of the width
        assertEquals(-6.0 / 320, last.x, 0.002)
        assertEquals(4, b.samples.size)
        b.cut()
        b.add(4 / 30.0, frame(320, 180, 40.0, 0.0))
        assertEquals(last.x, b.samples.last().x, 1e-9)   // nothing measured across a cut
    }

    @Test fun rotatesFramesUpright() {
        val g = GrayImage(3, 2, floatArrayOf(1f, 2f, 3f, 4f, 5f, 6f))
        val r = FrameReader.rotate(g, 90)
        assertEquals(2, r.w); assertEquals(3, r.h)
        assertEquals(listOf(4f, 1f, 5f, 2f, 6f, 3f), r.px.toList())
        assertEquals(listOf(6f, 5f, 4f, 3f, 2f, 1f), FrameReader.rotate(g, 180).px.toList())
        assertEquals(listOf(3f, 6f, 2f, 5f, 1f, 4f), FrameReader.rotate(g, 270).px.toList())
    }

    @Test fun renderMatrix() {
        // no shake: just the zoom that hides the edges
        val v = ClipPlacement.stabValues(StabPose(0.0, 0.0, 0.0, 0.0, 1.1), 16.0 / 9)
        assertEquals(1.1f, v[0], 1e-6f); assertEquals(0f, v[1], 1e-6f); assertEquals(1.1f, v[4], 1e-6f)
        // a shift of 0.05 of the width moves 0.1 in device coordinates (2 wide)
        val s = ClipPlacement.stabValues(StabPose(0.05, -0.02, 0.0, 0.0, 1.0), 16.0 / 9)
        assertEquals(0.1f, s[2], 1e-6f); assertEquals(-0.04f, s[5], 1e-6f)
        // a turn stays a true rotation on a wide frame: a point on the x axis ends at the same distance in pixels
        val r = ClipPlacement.stabValues(StabPose(0.0, 0.0, 0.1, 0.0, 1.0), 2.0)
        // in pixels the lower-left term is divided by the frame's shape again
        assertEquals(0.1, kotlin.math.atan2(r[3] / 2.0, r[0].toDouble()), 1e-6)
    }

    @Test fun editsLikeIOS() {
        val clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 2.0), Clip(mediaFile = "b.mp4", sourceDuration = 2.0))
        val m = EditorModel(Project(name = "t", clips = clips), null)
        m.tapClip(clips[0].id)
        assertNull(m.editedStabilization)
        val path = (0..60).map { PathSample(it / 30.0, 0.01 * sin(it * 1.3), 0.008 * cos(it * 0.9), 0.002 * sin(it.toDouble()), 0.0) }
        m.setStabilizationPath(clips[0].id, path)
        assertEquals(0.6, m.editedStabilization!!.strength, 1e-9)
        m.editStabilization { it.copy(strength = 0.9, mode = StabMode.locked, maxZoom = 0.2) }
        // analyzing again keeps the settings, only the path is new
        m.setStabilizationPath(clips[0].id, path.drop(1))
        val st = m.editedStabilization!!
        assertEquals(StabMode.locked, st.mode); assertEquals(0.9, st.strength, 1e-9); assertEquals(0.2, st.maxZoom, 1e-9)
        assertTrue(st.curve()!!.crop > 1.0)
        assertNotNull(ClipPlacement.stabEffect(m.project.clips[0], 0.0))
        m.removeStabilization()
        assertNull(m.editedStabilization)
        m.undo()
        assertNotNull(m.editedStabilization)
    }
}
