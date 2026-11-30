package cz.krechler.bombocut

import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.AudioReverse
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SpatialMixStyle
import cz.krechler.bombocut.model.SpeechEdits
import cz.krechler.bombocut.model.SpeechFX
import cz.krechler.bombocut.model.SpeechMath
import cz.krechler.bombocut.model.WaveformMath
import cz.krechler.bombocut.model.speechSource
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayOutputStream
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.sin
import kotlin.math.sqrt

/** Speech (Remove noise), Reverse for sounds and waveforms: the plain math (SpeechMath, SpeechEdits, WaveformMath). */
class SpeechTest {
    private val e = 1e-9

    @Test fun onlyRemoveNoiseRendersOnAndroid() {
        val c = Clip.new("a.mov", 10.0)
        assertNull(c.copy(speech = SpeechFX(restore = 1.0)).speechSource)
        assertNull(c.copy(speech = SpeechFX(mix = SpatialMixStyle.studio)).speechSource)
        assertEquals("a.mov", c.copy(speech = SpeechFX(denoise = 0.5)).speechSource?.file)
        // a reversed sound is cleaned from its forward file and turned round
        val a = AudioItem(file = "rev.wav", name = "s", sourceDuration = 4.0, start = 0.0, duration = 2.0,
                          speech = SpeechFX(denoise = 1.0), reverse = AudioReverse("fwd.m4a", 4.0))
        assertEquals("fwd.m4a", a.speechSource?.file)
        assertTrue(a.speechSource!!.reversed)
    }

    @Test fun keyFollowsSettings() {
        val c = Clip.new("a.mov", 10.0)
        val k1 = SpeechMath.key(c.copy(speech = SpeechFX(denoise = 1.0)).speechSource)
        val k2 = SpeechMath.key(c.copy(speech = SpeechFX(denoise = 0.5)).speechSource)
        assertEquals(24, k1!!.length)
        assertNotEquals(k1, k2)
        // the same settings: the same file (Enhance voice is not made here, so it doesn't change the key)
        assertEquals(k1, SpeechMath.key(c.copy(speech = SpeechFX(denoise = 1.0, restore = 1.0)).speechSource))
        assertEquals("a.mov|1.00|-|0.60|0.00|-|a1", SpeechMath.keyText(c.copy(speech = SpeechFX(denoise = 1.0)).speechSource!!))
    }

    @Test fun mixInByStrength() {
        val l = floatArrayOf(1f, 1f); val r = floatArrayOf(0f, 0f)
        SpeechMath.mixIn(floatArrayOf(0f, 0.5f), 0.25, l, r)
        assertEquals(0.75f, l[0], 1e-6f); assertEquals(0.875f, l[1], 1e-6f)
        assertEquals(0f, r[0], 1e-6f); assertEquals(0.125f, r[1], 1e-6f)
    }

    @Test fun softEndsFadeToTheRealEnd() {
        val x = FloatArray(48_000) { if (it < 40_000) 1f else 0f }
        SpeechMath.softEnds(x)
        assertEquals(0f, x[0], 1e-6f)
        assertEquals(1f, x[20_000], 1e-6f)
        // the fade ends where the sound does, not at the padding's end
        assertTrue(x[39_999] < 0.01f)
        assertEquals(0f, x[45_000], 1e-6f)
    }

    @Test fun wavFile() {
        val o = ByteArrayOutputStream()
        SpeechMath.writeWav(floatArrayOf(0.5f, -1f), floatArrayOf(0f, 1f), o)
        val b = ByteBuffer.wrap(o.toByteArray()).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(44 + 8, o.size())
        assertEquals("RIFF", String(o.toByteArray(), 0, 4))
        assertEquals(48_000, b.getInt(24))
        assertEquals(2.toShort(), b.getShort(22))
        assertEquals(8, b.getInt(40))
        assertEquals(16384.toShort(), b.getShort(44))   // 0.5
        assertEquals((-32767).toShort(), b.getShort(48))
        assertEquals(32767.toShort(), b.getShort(50))
    }

    @Test fun resampleKeepsToneAndLength() {
        val from = 44_100
        val x = FloatArray(from) { sin(2 * PI * 1000 * it / from).toFloat() * 0.5f }
        val y = SpeechMath.resample(x, from, 48_000)
        assertEquals(48_000, y.size)
        // the same 1 kHz tone at the new rate (away from the edges)
        var err = 0.0
        for (i in 1000 until 47_000) err = maxOf(err, abs(y[i] - 0.5 * sin(2 * PI * 1000 * i / 48_000)))
        assertTrue("error $err", err < 0.01)
        // a steady level stays the same
        val flat = SpeechMath.resample(FloatArray(4410) { 0.3f }, from, 48_000)
        assertEquals(0.3f, flat[2400], 1e-4f)
        assertTrue(SpeechMath.resample(x, 48_000, 48_000) === x)
    }

    @Test fun chunksOverlapAndBlend() {
        assertEquals(listOf(0 to 10), SpeechMath.chunks(10, 20, 2))
        val c = SpeechMath.chunks(50, 20, 5)
        assertEquals(listOf(0 to 20, 15 to 35, 30 to 50), c)
        // the same signal in every piece: blending gives it back unchanged
        val x = FloatArray(50) { it.toFloat() }
        val out = FloatArray(50)
        for ((a, b) in c) SpeechMath.blendIn(out, x.copyOfRange(a, b), a, 5)
        for (i in x.indices) assertEquals(x[i], out[i], 1e-4f)
    }

    @Test fun storedOnlyWhenSet() {
        val c = Clip.new("a.mov", 10.0)
        val p = Project(name = "t", clips = listOf(c))
        assertNull(SpeechEdits.setClip(p, c.id, SpeechFX()).clips[0].speech)
        assertEquals(0.4, SpeechEdits.setClip(p, c.id, SpeechFX(denoise = 0.4)).clips[0].speech!!.denoise, e)
        // the JSON the iPhone reads: denoise and mixIntensity always, restore only when set
        val json = BomboJson.encodeToString(SpeechFX.serializer(), SpeechFX(denoise = 0.4))
        assertTrue(json, json.contains("\"denoise\":0.4") && !json.contains("restore"))
    }

    @Test fun applyToAll() {
        val a = Clip.new("a.mov", 10.0).copy(speech = SpeechFX(denoise = 0.7))
        val b = Clip.new("b.mov", 10.0)
        val still = Clip.new("s.mov", 60.0).copy(still = true)
        val p = SpeechEdits.clipToAll(Project(name = "t", clips = listOf(a, b, still)), a.id, setOf(a.id, b.id, still.id))
        assertEquals(0.7, p.clips[1].speech!!.denoise, e)
        assertNull(p.clips[2].speech)
        val s1 = AudioItem(file = "1.m4a", name = "1", sourceDuration = 5.0, start = 0.0, duration = 5.0, speech = SpeechFX(denoise = 1.0))
        val s2 = AudioItem(file = "2.m4a", name = "2", sourceDuration = 5.0, start = 5.0, duration = 5.0)
        val q = SpeechEdits.soundToAll(Project(name = "t", audio = listOf(s1, s2)), s1.id, setOf(s1.id, s2.id))
        assertEquals(1.0, q.audio[1].speech!!.denoise, e)
    }

    @Test fun reverseMirrorsThePlayedStretch() {
        // 10 s file, plays 2...5 s at 1x
        val a = AudioItem(file = "f.m4a", name = "s", sourceDuration = 10.0, inPoint = 2.0, start = 1.0, duration = 3.0)
        val r = SpeechEdits.reversed(a, "r.wav", 10.0)
        assertEquals("r.wav", r.file)
        assertEquals(5.0, r.inPoint, e)              // 10 - (2 + 3)
        assertEquals(AudioReverse("f.m4a", 10.0), r.reverse)
        assertEquals(1.0, r.start, e); assertEquals(3.0, r.duration, e)
        // and back to the same stretch
        val f = SpeechEdits.forward(r)
        assertEquals(a, f)
        // at 2x the stretch is twice as long in the file
        val fast = a.copy(speed = 2.0, duration = 1.5)
        assertEquals(5.0, SpeechEdits.reversed(fast, "r.wav", 10.0).inPoint, e)
    }

    @Test fun waveformPeaksAndColumns() {
        val raw = WaveformMath.peaks(floatArrayOf(0.1f, -0.5f, 0.2f, 0.05f, -0.01f), 2)
        assertArrayEquals(floatArrayOf(0.5f, 0.2f, 0.01f), raw, 1e-6f)
        val shaped = WaveformMath.shaped(raw)
        assertEquals(1f, shaped[0], 1e-6f)
        assertEquals(sqrt(0.4f), shaped[1], 1e-6f)
        assertArrayEquals(shaped, WaveformMath.fromBytes(WaveformMath.toBytes(shaped)), 1f / 255)
        // 2 s of peaks: the loudest column reaches 0.66, a fade bends the ends down to nothing
        val peaks = FloatArray(200) { if (it < 100) 0.5f else 1f }
        val cols = WaveformMath.columns(peaks, 0.0, 2.0, 20)
        assertEquals(0.66f, cols[19], 1e-5f)
        assertTrue(cols[0] < cols[19])
        val faded = WaveformMath.columns(peaks, 0.0, 2.0, 20, fadeIn = 0.5)
        assertTrue(faded[0] < cols[0] * 0.2f)
        assertEquals(cols[15], faded[15], 1e-6f)
        assertTrue(WaveformMath.columns(FloatArray(0), 0.0, 1.0, 10).all { it == 0f })
    }
}
