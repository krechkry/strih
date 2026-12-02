package cz.krechler.bombocut

import cz.krechler.bombocut.model.ClipFollow
import cz.krechler.bombocut.model.Follow
import cz.krechler.bombocut.model.FollowMode
import cz.krechler.bombocut.model.PinSample
import cz.krechler.bombocut.model.TrackSample
import cz.krechler.bombocut.model.Tracking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class ClipFollowTest {
    private val id = doubleArrayOf(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0)
    private fun at(m: DoubleArray, x: Double, y: Double) = (m[0] * x + m[1] * y + m[2]) to (m[3] * x + m[4] * y + m[5])

    @Test fun keepCenteredPutsTheSubjectInTheMiddle() {
        val f = Follow(0.8 to 0.3, 0.5 to 0.5, FollowMode.center, false, 0.0 to 0.0, 0.0)
        val fit = ClipFollow.fit(16.0 / 9, 9.0 / 16, false)
        val c = ClipFollow.correction(f, fit, id, null)
        // the subject's point (0.8, 0.3 from the top-left) lands in the canvas middle
        val p = at(ClipFollow.times(c, fit), 2 * 0.8 - 1, 1 - 2 * 0.3)
        assertEquals(0.0, p.first, 1e-9); assertEquals(0.0, p.second, 1e-9)
    }

    @Test fun keepInPlaceHoldsItWherePicked() {
        val f = Follow(0.6 to 0.5, 0.4 to 0.5, FollowMode.inPlace, false, 0.2 to 0.0, 0.0)
        val c = ClipFollow.correction(f, id, id, null)
        val p = at(c, 2 * 0.6 - 1, 0.0)
        assertEquals(2 * 0.4 - 1, p.first, 1e-9)
    }

    @Test fun noBordersCoversTheCanvas() {
        val f = Follow(0.7 to 0.5, 0.5 to 0.5, FollowMode.center, true, 0.2 to 0.0, 0.0)
        val c = ClipFollow.correction(f, id, id, null)
        // the picture's corners stay outside the canvas
        for ((x, y) in listOf(-1.0 to -1.0, 1.0 to 1.0, -1.0 to 1.0, 1.0 to -1.0)) {
            val p = at(c, x, y)
            assertTrue(kotlin.math.abs(p.first) >= 1 - 1e-9 && kotlin.math.abs(p.second) >= 1 - 1e-9)
        }
    }

    @Test fun retainSizeZoomsAsTheSubjectShrinks() {
        val f = Follow(0.5 to 0.5, 0.5 to 0.5, FollowMode.center, false, 0.0 to 0.0, 2.0)
        val c = ClipFollow.correction(f, id, id, null)
        assertEquals(2.0, c[0], 1e-9)
    }

    @Test fun pinsBecomeBoxesThatGrow() {
        val s = ClipFollow.samples(listOf(PinSample(1.0, 0.5, 0.5, 0.0, 0.0), PinSample(2.0, 0.6, 0.5, 0.0, kotlin.math.ln(2.0))), 0.1, 0.2)
        assertEquals(TrackSample(1.0, 0.5, 0.5, 0.1, 0.2), s[0])
        assertEquals(0.2, s[1].w, 1e-9)
        // and the curve keeps the size for Retain size
        val tr = Tracking(s, retain = 1.0)
        assertEquals(0.5, tr.curve()!!.follow(2.0).grow, 0.05)
    }

    @Test fun clipMapFollowsTheTrackedSubject() {
        val samples = listOf(TrackSample(0.0, 0.7, 0.3, 0.1, 0.1), TrackSample(1.0, 0.7, 0.3, 0.1, 0.1))
        val c = cz.krechler.bombocut.model.Clip(mediaFile = "a.mov", sourceDuration = 1.0, aspect = 16.0 / 9,
                                                tracking = Tracking(samples, smooth = 0.0))
        val m = cz.krechler.bombocut.model.ClipMap.map(c, 0.5, 9.0 / 16)
        val p = cz.krechler.bombocut.model.ClipMap.apply(m, 0.7, 0.3)
        // Keep centered: the subject sits in the canvas middle
        assertEquals(0.0, p.first, 1e-6); assertEquals(0.0, p.second, 1e-6)
    }
}
