package cz.krechler.bombocut

import cz.krechler.bombocut.engine.FrameTicks
import org.junit.Assert.assertEquals
import org.junit.Test

/** The export's even row of frames (FrameGrid), whatever rate the footage has. */
class FrameGridTest {
    /** The frames drawn for footage frames at `come` (seconds), of a video `end` long. */
    private fun row(fps: Double, come: List<Double>, end: Double): List<Long> {
        val t = FrameTicks(fps); val out = ArrayList<Long>()
        fun upTo(us: Long) { while (t.due(us)) { out.add(t.us); t.next() } }
        for (c in come) upTo((c * 1e6).toLong())
        upTo(FrameTicks.before(end))
        return out
    }

    @Test fun everyFrameOfTheVideoIsThere() {
        val want = (0 until 60).map { Math.round(it * 1e6 / 30) }
        assertEquals("30 as 30", want, row(30.0, (0 until 60).map { it / 30.0 }, 2.0))
        assertEquals("24 as 30: some twice", want, row(30.0, (0 until 48).map { it / 24.0 }, 2.0))
        assertEquals("60 as 30: every second one", want, row(30.0, (0 until 120).map { it / 60.0 }, 2.0))
        assertEquals("a clip that starts late", want, row(30.0, (1 until 60).map { it / 30.0 }, 2.0))
        assertEquals(50, row(25.0, (0 until 60).map { it / 30.0 }, 2.0).size)
        assertEquals("a video that ends between two frames", 32, row(30.0, (0 until 31).map { it / 30.0 }, 1.04).size)
    }
}
