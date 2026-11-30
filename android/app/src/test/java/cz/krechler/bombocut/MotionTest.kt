package cz.krechler.bombocut

import cz.krechler.bombocut.model.Affine
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.CameraMotion
import cz.krechler.bombocut.model.CameraPath
import cz.krechler.bombocut.model.ClipPlacement
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Follow
import cz.krechler.bombocut.model.FollowMode
import cz.krechler.bombocut.model.GrayImage
import cz.krechler.bombocut.model.PatchFollower
import cz.krechler.bombocut.model.Pt
import cz.krechler.bombocut.model.StabPose
import cz.krechler.bombocut.model.turned
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Test
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.sin

class MotionTest {
    /** A textured test picture: blobs and stripes, sampled at (x - dx, y - dy) so the picture moves by (dx, dy). */
    private fun scene(w: Int, h: Int, dx: Double = 0.0, dy: Double = 0.0, angle: Double = 0.0): GrayImage {
        val px = FloatArray(w * h)
        val cx = w / 2.0; val cy = h / 2.0
        for (y in 0 until h) for (x in 0 until w) {
            // undo the move: the point that lands here
            val ux = x - cx - dx; val uy = y - cy - dy
            val sx = cos(-angle) * ux - sin(-angle) * uy + cx; val sy = sin(-angle) * ux + cos(-angle) * uy + cy
            val v = 128 + 50 * sin(sx * 0.21) * cos(sy * 0.17) + 40 * sin(sx * 0.053 + sy * 0.071) +
                30 * cos(sx * 0.11 - sy * 0.13)
            px[y * w + x] = v.toFloat().coerceIn(0f, 255f)
        }
        return GrayImage(w, h, px)
    }

    @Test fun estimatesAShift() {
        val a = scene(320, 180)
        val b = scene(320, 180, dx = 3.0, dy = -2.0)
        val m = CameraMotion.estimate(a, b)
        assertNotNull(m)
        // y up: a picture moving down (dy -2 in y-down) moves +2 in y-up
        assertEquals(3.0, m!!.dx, 0.3)
        assertEquals(2.0, m.dy, 0.3)
        assertEquals(0.0, m.angle, 0.01)
    }

    @Test fun estimatesATurn() {
        val a = scene(320, 180)
        val b = scene(320, 180, angle = 0.02)
        val m = CameraMotion.estimate(a, b)!!
        // clockwise on screen (y down) is counterclockwise... in y-up it reads negative
        assertEquals(-0.02, m.angle, 0.006)
    }

    @Test fun cameraPathUndoesTheShake() {
        val path = CameraPath()
        path.add(0.0, scene(320, 180))
        path.add(1.0 / 30, scene(320, 180, dx = 4.0))
        val s = path.samples.last()
        assertEquals(-4.0 / 320, s.x, 0.002)
    }

    @Test fun followsAPatch() {
        val f = PatchFollower(doubleArrayOf(0.4, 0.4, 0.2, 0.2), 320, 180)
        f.step(scene(320, 180))
        f.step(scene(320, 180, dx = 5.0, dy = 3.0))
        val b = f.box(0.0)
        assertEquals(0.5 + 5.0 / 320, b.x, 0.003)
        assertEquals(0.5 + 3.0 / 180, b.y, 0.003)
    }

    @Test fun lumaShrinksAndTurns() {
        val luma = ByteArray(128 * 64) { (it % 128).toByte() }
        val g = GrayImage.fromLuma(luma, 128, 64, 128, 64)!!
        assertEquals(64, g.w); assertEquals(32, g.h)
        assertEquals(0.5f, g.at(0, 0), 0.01f)
        val t = g.turned(1)
        assertEquals(32, t.w); assertEquals(64, t.h)
        // the left column becomes the top row
        assertEquals(g.at(0, g.h - 1), t.at(0, 0), 0.01f)
    }

    @Test fun stabilizationMatchesTheIPhoneInYDown() {
        // a shift up in y-up (+y) moves pixels up on screen: y-down -y
        val s = ClipPlacement.stabilized(100.0, 50.0, StabPose(0.1, 0.1, 0.0, 0.0, 1.0))
        val p = s.apply(Pt(50.0, 25.0))
        assertEquals(60.0, p.x, 1e-9)
        assertEquals(20.0, p.y, 1e-9)
        // a counterclockwise turn (y up): a point right of the middle goes up on screen
        val r = ClipPlacement.stabilized(100.0, 100.0, StabPose(0.0, 0.0, PI / 2, 0.0, 1.0)).apply(Pt(60.0, 50.0))
        assertEquals(50.0, r.x, 1e-9)
        assertEquals(40.0, r.y, 1e-9)
    }

    @Test fun followingKeepsTheSubjectCentered() {
        val place = Affine.identity
        val f = Follow(0.25 to 0.25, 0.5 to 0.5, FollowMode.center, false, 0.0 to 0.0, 0.0)
        val m = ClipPlacement.following(place, Affine.identity, 100.0, 100.0, f, 100.0, 100.0)
        val p = m.apply(Pt(25.0, 25.0))
        assertEquals(50.0, p.x, 1e-9); assertEquals(50.0, p.y, 1e-9)
    }

    @Test fun autoZoomCentersTheFraming() {
        val z = AutoZoom(AutoZoom.Framing(2.0, 0.1, 0.0), AutoZoom.Framing(2.0, 0.1, 0.0))
        val t = z.apply(ClipTransform(), 0.0)
        assertEquals(2.0, t.scale, 1e-9)
        assertEquals(-0.2, t.x, 1e-9)
    }
}
