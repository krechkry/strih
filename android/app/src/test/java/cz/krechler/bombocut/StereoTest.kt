package cz.krechler.bombocut

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor.AudioFormat
import cz.krechler.bombocut.engine.Stereo
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Every sound goes into the mix in two channels, whatever it was recorded in. */
class StereoTest {
    private fun run(channels: Int, vararg v: Short): ShortArray {
        val s = Stereo()
        assertEquals(AudioFormat(48_000, 2, C.ENCODING_PCM_16BIT), s.configure(AudioFormat(48_000, channels, C.ENCODING_PCM_16BIT)))
        s.flush(androidx.media3.common.audio.AudioProcessor.StreamMetadata.DEFAULT)
        val b = ByteBuffer.allocateDirect(v.size * 2).order(ByteOrder.nativeOrder())
        v.forEach { b.putShort(it) }; b.flip()
        s.queueInput(b)
        val o = s.output.asShortBuffer()
        return ShortArray(o.remaining()) { o.get() }
    }

    @Test fun oneChannelPlaysFromBothSidesAtFullLevel() =
        assertArrayEquals(shortArrayOf(100, 100, -32768, -32768, 32767, 32767), run(1, 100, -32768, 32767))

    @Test fun twoChannelsStayAsTheyAre() {
        val s = Stereo()
        s.configure(AudioFormat(44_100, 2, C.ENCODING_PCM_16BIT))
        assertFalse(s.isActive)
    }

    @Test fun surroundFoldsDownWithoutGettingLouder() {
        for (n in 3..8) for (side in 0..1) assertEquals("$n channels", 1f, Stereo.side(n, side).sum(), 1e-5f)
        // the left front one only on the left, the middle on both, the bass nowhere
        val l = Stereo.side(6, 0); val r = Stereo.side(6, 1)
        assertEquals(0f, r[0], 0f); assertEquals(l[2], r[2], 0f); assertEquals(0f, l[3] + r[3], 0f)
        assertEquals(0f, l[5], 0f); assertEquals(0f, r[4], 0f)
        for (n in 3..8) for (c in 0 until n) assertEquals("$n: channel $c", c != 3 || n < 6, Stereo.side(n, 0)[c] + Stereo.side(n, 1)[c] > 0f)
    }
}
