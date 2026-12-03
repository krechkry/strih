package cz.krechler.bombocut

import androidx.media3.common.C
import androidx.media3.common.audio.AudioProcessor
import androidx.media3.common.audio.GainProcessor
import cz.krechler.bombocut.engine.BoostProcessor
import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Gain
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Volume in dB (iOS Tests/GainTests.swift): the conversion, the slider, old projects, and sound past 0 dB
 *  really getting louder through the same GainProcessor the preview and the export use. */
class GainDbTest {
    @Test fun decibels() {
        assertEquals(1.0, Gain.gain(db = 0.0), 1e-9)
        assertEquals(0.501, Gain.gain(db = -6.0), 0.001)
        assertEquals(39.81, Gain.gain(db = 32.0), 0.01)
        assertEquals(39.81, Gain.max, 0.01)
        assertEquals(0.0, Gain.gain(db = Double.NEGATIVE_INFINITY), 0.0)
        assertEquals(0.0, Gain.db(1.0), 1e-9)
        assertEquals(Double.NEGATIVE_INFINITY, Gain.db(0.0), 0.0)
        var d = -32.0
        while (d <= 32) { assertEquals(d, Gain.db(Gain.gain(db = d)), 1e-9); d += 0.5 }
    }

    @Test fun labels() {
        assertEquals("0 dB", Gain.label(1.0))
        assertEquals("-6 dB", Gain.label(0.5))
        assertEquals("+6 dB", Gain.label(Gain.gain(db = 6.0)))
        assertEquals("-3.5 dB", Gain.label(Gain.gain(db = -3.5)))
        assertEquals("+32 dB", Gain.label(Gain.gain(db = 32.0)))
        assertEquals("-∞ dB", Gain.label(0.0))
    }

    @Test fun slider() {
        // left end silent, middle 0 dB, right end +32 dB
        assertEquals(0.0, Gain.fromPosition(0.0), 0.0)
        assertEquals(Gain.max, Gain.fromPosition(1.0), 0.01)
        assertEquals(1.0, Gain.fromPosition(Gain.position(1.0)), 0.0)
        assertEquals(0.0, Gain.position(0.0), 0.0)
        assertEquals(1.0, Gain.position(Gain.max), 1e-9)
        assertEquals(Gain.gain(db = -32.0), Gain.fromPosition(Gain.silentEnd + 1e-6), 1e-4)
        // finer near 0 dB: the middle tenth of the slider covers only a few dB
        assertTrue(Gain.db(Gain.fromPosition(Gain.position(1.0) + 0.05)) < 4)
        // going up the slider never gets quieter
        var last = -1.0
        for (i in 0..200) {
            val g = Gain.fromPosition(i / 200.0)
            assertTrue(g >= last); last = g
        }
        // every step round-trips through its own position
        for (d in listOf(-32.0, -12.0, -6.0, -1.5, -0.5, 0.5, 3.0, 6.0, 12.0, 24.0, 32.0)) {
            assertEquals("$d dB", d, Gain.db(Gain.fromPosition(Gain.position(Gain.gain(db = d)))), 1e-6)
        }
    }

    /** Projects keep a plain gain: an old project with volume 0.5 opens as it was, shown as -6 dB. */
    @Test fun oldProjectKeepsItsVolume() {
        val c = Clip(mediaFile = "x.mp4", sourceDuration = 3.0, volume = 0.5)
        val back = BomboJson.decodeFromString(Clip.serializer(), BomboJson.encodeToString(Clip.serializer(), c))
        assertEquals(0.5, back.volume, 0.0)
        assertEquals("-6 dB", Gain.label(back.volume))
        val loud = BomboJson.decodeFromString(Clip.serializer(),
            BomboJson.encodeToString(Clip.serializer(), c.copy(volume = Gain.gain(db = 12.0))))
        assertEquals(12.0, Gain.db(loud.volume), 1e-9)
    }

    /** Runs a steady 16-bit signal through the clip's gain and gives back the last sample. */
    /** Runs a steady 16-bit signal through the clip's sound chain (boost, then volume and fades) and gives back
     *  the last sample. */
    private fun through(volume: Double, level: Short): Int {
        val rate = 48_000
        val chain = CompositionBuilder.gain(volume, 0.0 to 0.0, 1.0)
        var fmt = AudioProcessor.AudioFormat(rate, 1, C.ENCODING_PCM_16BIT)
        for (p in chain) { fmt = p.configure(fmt); p.flush() }
        var buf: ByteBuffer = ByteBuffer.allocateDirect(rate / 10 * 2).order(ByteOrder.nativeOrder())
        repeat(rate / 10) { buf.putShort(level) }
        buf.flip()
        for (p in chain) {
            val collected = ByteBuffer.allocateDirect(buf.remaining()).order(ByteOrder.nativeOrder())
            while (buf.hasRemaining()) {
                p.queueInput(buf)
                collected.put(p.output)
            }
            collected.flip(); buf = collected
        }
        var last = 0
        while (buf.hasRemaining()) last = buf.short.toInt()
        return last
    }

    @Test fun split() {
        // iOS GainTap.split: the mix keeps at most 1, the rest is the boost
        assertTrue(CompositionBuilder.gain(1.0, 0.0 to 0.0, 1.0).isEmpty())
        assertEquals(listOf(GainProcessor::class), CompositionBuilder.gain(0.5, 0.0 to 0.0, 1.0).map { it::class })
        assertEquals(4f, (CompositionBuilder.gain(4.0, 0.0 to 0.0, 1.0).single() as BoostProcessor).boost)
        assertEquals(2, CompositionBuilder.gain(4.0, 0.5 to 0.0, 1.0).size)
    }

    @Test(timeout = 10_000) fun past0dBIsLouder() {
        // +12 dB is about 4 times the level, -6 dB half
        assertEquals(4000.0 * 3.98, through(Gain.gain(db = 12.0), 4000).toDouble(), 40.0)
        assertEquals(2000.0, through(0.5, 4000).toDouble(), 10.0)
        // all the way up: cut off at full scale, never wrapped round to the other side
        assertEquals(Short.MAX_VALUE.toInt(), through(Gain.max, 4000))
        assertEquals(Short.MIN_VALUE.toInt(), through(Gain.max, -4000))
    }
}
