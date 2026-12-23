package cz.krechler.bombocut

import cz.krechler.bombocut.engine.ClipPlacement
import cz.krechler.bombocut.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Place: a picture's pixels to the canvas, the same place the older formulas and the preview's outlines put it. */
class PlaceTest {
    private val W = 1080.0; private val H = 1920.0
    private val w = 1920.0; private val h = 1080.0

    private fun same(a: Pair<Double, Double>, b: Pair<Double, Double>, tol: Double = 1e-3) {
        assertEquals(a.first, b.first, tol); assertEquals(a.second, b.second, tol)
    }

    @Test fun fitsAndCovers() {
        val s = Place.fit(w, h, W, H, false)
        val p = Place.placed(w, h, s, ClipTransform(), W, H)!!
        same(0.0 to (H - W * 9 / 16) / 2, Place.apply(p.map, 0.0, 0.0)!!)
        same(W to (H + W * 9 / 16) / 2, Place.apply(p.map, w, h)!!)
        val c = Place.placed(w, h, Place.fit(w, h, W, H, true), ClipTransform(), W, H)!!
        assertEquals(0.0, Place.apply(c.map, 0.0, 0.0)!!.second, 1e-6)
        assertEquals(H, Place.apply(c.map, w, h)!!.second, 1e-6)
    }

    @Test fun sameAsTheClipMatrix() {
        val t = ClipTransform(x = 0.13, y = -0.07, scale = 1.4, rotation = 0.5, stretchX = 1.3, stretchY = 0.8)
        val p = Place.placed(w, h, Place.fit(w, h, W, H, false), t, W, H)!!
        val dev = Place.device(p.map, w, h, W, H)
        val old = ClipPlacement.times(ClipPlacement.values(t, W.toInt(), H.toInt()),
                                      ClipFollow.fit(w / h, W / H, false).map { it.toFloat() }.toFloatArray())
        for (i in 0 until 9) assertEquals("$i", old[i].toDouble(), dev[i], 1e-5)
    }

    @Test fun stabilizationTurnsTheSameWay() {
        val pose = StabPose(0.02, -0.03, 0.1, 0.05, 1.12)
        val dev = Place.device(Place.stab(pose, w, h), w, h, w, h)
        val old = ClipPlacement.stabValues(pose, w / h)
        for (i in 0 until 9) assertEquals("$i", old[i].toDouble(), dev[i], 1e-5)
    }

    @Test fun trackMovesTheSubjectToTheMiddle() {
        val f = Follow(now = 0.3 to 0.4, start = 0.5 to 0.5, mode = FollowMode.center, fill = false, span = 0.0 to 0.0, grow = 0.0)
        val p = Place.placed(w, h, Place.fit(w, h, W, H, false), ClipTransform(x = 0.2, scale = 2.0), W, H, follow = f)!!
        same(W / 2 to H / 2, Place.apply(p.map, 0.3 * w, 0.4 * h)!!)
    }

    @Test fun anchorAndCardLikeTheOutlines() {
        val t = ClipTransform(x = 0.1, y = 0.05, scale = 0.8, rotation = 0.3, anchorX = 0.25, anchorY = -0.1, tiltX = 0.4, tiltY = -0.6, roll = 0.2)
        val s = Place.fit(w, h, W, H, false)
        val p = Place.placed(w, h, s, t, W, H)!!
        val q = t.corners(w * s, h * s, W, H)
        same(q[0], Place.apply(p.map, 0.0, 0.0)!!); same(q[1], Place.apply(p.map, w, 0.0)!!)
        same(q[2], Place.apply(p.map, w, h)!!); same(q[3], Place.apply(p.map, 0.0, h)!!)
        // the back of the card hidden
        assertNull(Place.placed(w, h, s, ClipTransform(tiltY = Math.PI, hideBack = true), W, H))
        assertTrue(Place.placed(w, h, s, ClipTransform(tiltY = Math.PI), W, H) != null)
    }

    @Test fun mirrorKeepsThePlace() {
        val s = Place.fit(w, h, W, H, false)
        val a = Place.placed(w, h, s, ClipTransform(x = 0.2, rotation = 0.4), W, H)!!
        val b = Place.placed(w, h, s, ClipTransform(x = 0.2, rotation = 0.4), W, H, flipX = true)!!
        same(Place.apply(a.map, 0.0, 0.0)!!, Place.apply(b.map, w, 0.0)!!)
    }

    @Test fun squeezedPixelsShowWide() {
        val s = Place.fit(w, h, W, H, false, desqueeze = 1.33)
        val p = Place.placed(w, h, s, ClipTransform(), W, H, desqueeze = 1.33)!!
        val a = Place.apply(p.map, 0.0, 0.0)!!; val b = Place.apply(p.map, w, h)!!
        assertEquals(W, b.first - a.first, 1e-6)
        assertEquals(W / (w * 1.33 / h), b.second - a.second, 1e-6)
    }

    @Test fun inverseGoesBack() {
        val t = ClipTransform(x = 0.1, scale = 1.2, rotation = 0.7, tiltX = 0.5, tiltY = 0.3)
        val p = Place.placed(w, h, Place.fit(w, h, W, H, false), t, W, H, anim = Pose(0.1, -0.05, 0.9, 1.0))!!
        val inv = Place.inverse(p.map)!!
        val c = Place.apply(p.map, 400.0, 700.0)!!
        same(400.0 to 700.0, Place.apply(inv, c.first, c.second)!!, 1e-6)
    }

    @Test fun shutterHasMoreMomentsForAFasterMove() {
        assertEquals(1, Place.shutterTimes(1.0, 0.0, true) { _, _ -> 100.0 }.size)
        assertEquals(3, Place.shutterTimes(1.0, 180.0, true) { _, _ -> 0.0 }.size)
        assertEquals(16, Place.shutterTimes(1.0, 180.0, true) { _, _ -> 500.0 }.size)
        assertEquals(64, Place.shutterTimes(1.0, 180.0, false) { _, _ -> 500.0 }.size)
        val t = Place.shutterTimes(1.0, 360.0, false) { _, _ -> 1.0 }
        assertEquals(1.0 / 30, t.last() - t.first(), 1e-9)
    }
}
