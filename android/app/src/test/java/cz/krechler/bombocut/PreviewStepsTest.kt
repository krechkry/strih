package cz.krechler.bombocut

import cz.krechler.bombocut.engine.PreviewSteps
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which moments of the preview are ready and which rows may go on (PreviewGraph). */
class PreviewStepsTest {
    private fun ms(x: Int) = x * 1000L

    @Test fun aMomentWaitsForEveryRow() {
        val s = PreviewSteps(2) { 0 }
        s.frame(0, ms(0)); assertNull(s.next())
        s.frame(1, ms(0)); assertEquals(ms(0), s.next()); assertNull(s.next())
        // the second row's own frames make no moment
        s.frame(1, ms(10)); s.frame(1, ms(40)); assertNull(s.next())
        s.frame(0, ms(33)); assertEquals(ms(33), s.next())
    }

    @Test fun theLeadChangesWithTheClip() {
        val s = PreviewSteps(2) { us -> if (us < ms(100)) 0 else 1 }
        for (t in listOf(0, 50, 100, 150)) s.frame(0, ms(t))
        for (t in listOf(0, 40, 80, 120, 160)) s.frame(1, ms(t))
        assertEquals(listOf(ms(0), ms(50), ms(120)), generateSequence { s.next() }.toList())
    }

    @Test fun aRowStopsWhenItIsFarAhead() {
        val s = PreviewSteps(1) { 0 }
        repeat(PreviewSteps.AHEAD) { assertTrue(s.mayGoOn(0)); s.frame(0, ms(it * 33)); s.next() }
        assertFalse(s.mayGoOn(0))
        // one moment drawn (or late and let go of): room for one more
        assertEquals(ms(0), s.take()); assertTrue(s.mayGoOn(0))
    }

    @Test fun aFastRowGoesOnUntilTheNextMoment() {
        // 60 frames a second on the second row, one a second on the first
        val s = PreviewSteps(2) { 0 }
        s.frame(0, ms(0)); s.frame(1, ms(0)); assertEquals(ms(0), s.next()); s.take()
        s.frame(0, ms(1000))
        for (k in 1..70) { if (!s.mayGoOn(1)) break; s.frame(1, ms(k * 17)) }
        assertEquals(ms(1000), s.next())
    }

    @Test fun aClipThatEndsEarlyHoldsNobody() {
        // the first row leads until 1000 ms but its last frame came at 100: its next ones are the filler after the clip
        val s = PreviewSteps(2) { us -> if (us < ms(1000)) 0 else 1 }
        s.frame(0, ms(100)); s.frame(1, ms(100)); assertEquals(ms(100), s.next()); s.take()
        var a = 1000; var b = 110; var steps = 0
        while (s.next() == null && steps++ < 500) {
            if (s.mayGoOn(0)) { s.frame(0, ms(a)); a += 33 }
            if (s.mayGoOn(1)) { s.frame(1, ms(b)); b += 33 }
        }
        assertTrue("stuck at $a $b", steps < 500)
    }

    @Test fun theEndIsTheLastMomentOfAnyRow() {
        val s = PreviewSteps(2) { 0 }
        s.frame(0, ms(0)); s.frame(1, ms(0)); s.frame(1, ms(30)); s.next()
        s.end(0); assertNull(s.next()); assertFalse(s.over())
        s.end(1); assertEquals(ms(30), s.next()); assertTrue(s.over()); assertNull(s.next())
        assertEquals(ms(30), s.lastReady())
    }

    @Test fun aJumpForgetsEverything() {
        val s = PreviewSteps(2) { 0 }
        s.frame(0, ms(500)); s.frame(1, ms(500)); s.next(); s.end(0)
        s.clear()
        assertFalse(s.hasReady()); assertNull(s.upcoming())
        s.frame(0, ms(100)); assertNull(s.next()); s.frame(1, ms(120)); assertEquals(ms(100), s.next())
    }
}
