package cz.krechler.bombocut

import cz.krechler.bombocut.model.Affine
import cz.krechler.bombocut.model.around
import cz.krechler.bombocut.model.apply
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Keyframe
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.movedOnScreen
import cz.krechler.bombocut.model.snapped
import cz.krechler.bombocut.model.withTransformAt
import org.junit.Assert.assertEquals
import org.junit.Test
import kotlin.math.PI

class PreviewGestureTest {
    private val w = 1000.0
    private val h = 2000.0

    @Test fun dragMovesTheMiddle() {
        val t = ClipTransform().movedOnScreen(Affine(tx = 100.0, ty = -200.0), w, h)
        assertEquals(0.1, t.x, 1e-9)
        assertEquals(-0.1, t.y, 1e-9)
        assertEquals(1.0, t.scale, 1e-9)
    }

    @Test fun pinchAroundAPointScalesAndMoves() {
        // twice as big around the top left corner: the middle (500, 1000) goes to (1000, 2000)
        val t = ClipTransform().movedOnScreen(Affine.around(0.0, 0.0, 2.0, 0.0, 0.0, 0.0), w, h)
        assertEquals(0.5, t.x, 1e-9)
        assertEquals(0.5, t.y, 1e-9)
        assertEquals(2.0, t.scale, 1e-9)
    }

    @Test fun turnIsClockwiseOnScreen() {
        val g = Affine.around(500.0, 1000.0, 1.0, PI / 6, 0.0, 0.0)
        val t = ClipTransform(rotation = 0.1).movedOnScreen(g, w, h)
        assertEquals(0.1 + PI / 6, t.rotation, 1e-9)
        assertEquals(0.0, t.x, 1e-9)
        // a point right of the middle goes down when turning clockwise (y down)
        val (_, y) = g.apply(600.0, 1000.0)
        assertEquals(1000.0 + 100 * kotlin.math.sin(PI / 6), y, 1e-9)
    }

    @Test fun composedMapsAddUp() {
        val a = Affine.around(0.0, 0.0, 1.0, 0.0, 10.0, 0.0)
        val b = Affine.around(0.0, 0.0, 2.0, 0.0, 0.0, 0.0)
        val (x, _) = a.then(b).apply(1.0, 0.0)
        assertEquals(22.0, x, 1e-9)   // moved to 11, then doubled
    }

    @Test fun guidesPullIn() {
        val t = ClipTransform(x = 0.004, y = -0.002, scale = 1.02, rotation = PI / 2 + 0.05).snapped(w, h, 7.0, listOf(1.0))
        assertEquals(0.0, t.x, 0.0); assertEquals(0.0, t.y, 0.0); assertEquals(1.0, t.scale, 0.0); assertEquals(PI / 2, t.rotation, 1e-12)
        val u = ClipTransform(x = 0.2, scale = 1.2).snapped(w, h, 7.0, listOf(1.0))
        assertEquals(0.2, u.x, 0.0); assertEquals(1.2, u.scale, 0.0)
    }

    @Test fun clipLookGoesIntoTheKeyframeOrANewOne() {
        val c = Clip(mediaFile = "a.mov", sourceDuration = 10.0)
        val moved = ClipTransform(x = 0.3)
        assertEquals(moved, c.withTransformAt(2.0, moved).transform)
        val keyed = c.copy(keyframes = listOf(Keyframe(t = 1.0, look = Look()), Keyframe(t = 3.0, look = Look())))
        val onKey = keyed.withTransformAt(3.0, moved)
        assertEquals(2, onKey.keyframes.size)
        assertEquals(moved, onKey.keyframes[1].look.transform)
        val between = keyed.withTransformAt(2.0, moved)
        assertEquals(listOf(1.0, 2.0, 3.0), between.keyframes.map { it.t })
        assertEquals(moved, between.keyframes[1].look.transform)
    }
}
