package cz.krechler.bombocut

import androidx.media3.transformer.shortened
import cz.krechler.bombocut.editor.PlayerClock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The preview starts and jumps to the picture under the playhead, also right on a cut (Media3 counts a row's items in
 *  whole milliseconds until its files are open, a cut in between threw the picture seconds ahead). */
class PlayerClockTest {
    @Test fun onACutAndBesideIt() {
        // clips of 1.6666667 and 3 s, the cut rounded down to 1666 ms
        val c = PlayerClock(listOf(listOf(1_666_000, 3_000_000)), 1)
        assertEquals(1666, c.ms(5 / 3.0))
        assertEquals(0, c.ms(0.0))
        // the next frame is at 1699.333 ms in the player: asked for at 1700 it would be over
        assertEquals(1699, c.ms(1.7))
        // the last frame before the cut, 1633.333
        assertEquals(1632, c.ms(49 / 30.0))
        assertEquals(1664, c.ms(1.6655))
    }

    @Test fun aCutThatIsNotOnAWholeMillisecond() {
        // very slow footage may end two microseconds short, another row's cut counts too, but isn't one of the clips'
        val c = PlayerClock(listOf(listOf(1_665_998, 3_000_000), listOf(2_000_500, 1_000_000)), 1)
        assertEquals(1666, c.ms(5 / 3.0))
        assertEquals(1999, c.ms(2.0005))
        assertEquals(2001, c.ms(2.0015))
    }

    @Test fun itemsAreShortenedToTheMicrosecond() {
        for (speed in listOf(1.0, 0.5, 1.5, 2.0, 3.7)) {
            val length = { e: Long -> Math.floor((e - 200_000) / speed).toLong() }
            val end = 5_123_457L; val whole = length(end); val want = whole / 1000 * 1000
            val e = shortened(end, whole, want, length)
            assertTrue("$speed", e <= end); assertEquals("$speed", want, length(e))
        }
        // 0.3x: not every length can be made, the nearest under it
        val slow = { e: Long -> Math.floor(e / 0.3).toLong() }
        val e = shortened(1_000_001, slow(1_000_001), 3_333_000, slow)
        assertTrue(slow(e) in 3_332_990..3_333_000)
    }
}
