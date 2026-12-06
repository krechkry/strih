package cz.krechler.bombocut

import cz.krechler.bombocut.engine.Autotune
import cz.krechler.bombocut.engine.KeyDetect
import cz.krechler.bombocut.engine.Robo
import cz.krechler.bombocut.engine.SpeechCleanup
import cz.krechler.bombocut.engine.SpeechSource
import cz.krechler.bombocut.engine.Vocoder
import cz.krechler.bombocut.model.AutotuneFX
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.MusicKey
import cz.krechler.bombocut.model.SpeechFX
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log2
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt
import kotlin.random.Random

/** Autotune (iOS Tests/AutotuneTests.swift, the same cases): pitch, snapping, PSOLA, Vocoder, Robo, key, settings. */
class AutotuneTest {
    private val rate = 48_000.0
    private val aMinor = MusicKey(9, true)

    /** A voice-like tone: a pulse train through two formants, at a pitch that follows `hz(t)`. */
    private fun voice(seconds: Double, r: Double = 48_000.0, hz: (Double) -> Double): FloatArray {
        val n = (seconds * r).toInt()
        val out = FloatArray(n)
        var phase = 0.0
        for (i in 0 until n) {
            val t = i / r
            val f = hz(t)
            phase += f / r
            var s = 0.0
            for (h in 1..24) {
                val fh = h * f
                if (fh >= r / 2) break
                val g = 1 / (1 + ((fh - 700) / 250).pow(2)) + 0.6 / (1 + ((fh - 1200) / 300).pow(2)) + 0.15 / h
                s += g * sin(2 * PI * h * phase)
            }
            out[i] = (s * 0.12).toFloat()
        }
        return out
    }

    private fun offNote(x: FloatArray, key: MusicKey): Pair<Double, Int> {
        val t = Autotune.pitch(x, rate)
        val d = t.f0.filter { it > 0 }.map { f -> val m = 69 + 12 * log2(f / 440); abs(m - Autotune.snap(m, key.notes, null)) * 100 }.sorted()
        return (if (d.isEmpty()) 0.0 else d[d.size / 2]) to d.size
    }

    private fun medianPitch(x: FloatArray): Double {
        val p = Autotune.pitch(x, rate).f0.filter { it > 0 }.sorted()
        return if (p.isEmpty()) 0.0 else p[p.size / 2]
    }

    private fun maxJump(x: FloatArray): Float {
        var m = 0f
        for (i in 2 until x.size) m = maxOf(m, abs(x[i] - 2 * x[i - 1] + x[i - 2]))
        return m
    }

    private fun rms(x: FloatArray): Float = sqrt(x.fold(0f) { a, v -> a + v * v } / maxOf(1, x.size))

    // Pitch

    @Test fun pitchFindsATone() {
        assertEquals(220.0, medianPitch(voice(1.0) { 220.0 }), 1.5)
        assertEquals(98.0, medianPitch(voice(1.0) { 98.0 }), 1.0)
    }

    @Test fun noPitchInSilenceAndNoise() {
        assertTrue(Autotune.pitch(FloatArray(48_000), rate).f0.all { it == 0.0 })
        val g = Random(1)
        val noise = FloatArray(48_000) { g.nextFloat() * 0.6f - 0.3f }
        assertTrue(Autotune.pitch(noise, rate).f0.count { it > 0 } < 20)
    }

    // Singing

    @Test fun sungNoteSnapsToTheKey() {
        val x = voice(2.0) { t -> 450 * 2.0.pow(0.08 / 12 * sin(2 * PI * 5 * t)) }
        val y = Autotune.process(x, rate, AutotuneFX(key = aMinor))
        assertEquals(x.size, y.size)
        assertEquals(440.0, medianPitch(y), 3.0)
        assertTrue(offNote(y, aMinor).first < 10)
        assertTrue("no clicks", maxJump(y) < maxJump(x) * 2 + 0.02f)
    }

    @Test fun sungMelodySnaps() {
        val notes = listOf(57.0, 60.0, 64.0, 62.0, 60.0, 57.0)
        val x = voice(3.0) { t -> val m = notes[minOf(notes.size - 1, (t / 0.5).toInt())] - 0.35; 440 * 2.0.pow((m - 69) / 12) }
        val before = offNote(x, aMinor)
        val y = Autotune.process(x, rate, AutotuneFX(key = aMinor))
        val after = offNote(y, aMinor)
        assertTrue(before.first > 25)
        assertTrue("after ${after.first}", after.first < 8)
        assertEquals(1.0, (rms(y) / rms(x)).toDouble(), 0.15)
    }

    @Test fun alwaysFullAndInstant() {
        val x = voice(1.0) { 450.0 }
        val old = Autotune.process(x, rate, AutotuneFX(strength = 0.3, speed = 0.0, key = aMinor))
        assertEquals(440.0, medianPitch(old), 3.0)
        assertArrayEquals(old, Autotune.process(x, rate, AutotuneFX(key = aMinor)), 0f)
        val track = Autotune.pitch(x, rate)
        val slow = Autotune.corrections(track, aMinor, 1.0, 0.0)
        val hard = Autotune.corrections(track, aMinor, 1.0, 1.0)
        val firstSlow = slow.firstOrNull { it != 1.0 } ?: 1.0; val firstHard = hard.firstOrNull { it != 1.0 } ?: 1.0
        assertTrue(abs(1 - firstSlow) < abs(1 - firstHard) + 1e-9)
    }

    // Vocoder and Robo

    @Test fun zeroLayersSoundLikeBefore() {
        val x = voice(1.0) { t -> 430 + 40 * t }
        assertArrayEquals(Autotune.process(x, rate, AutotuneFX(key = aMinor)),
                          Autotune.process(x, rate, AutotuneFX(key = aMinor, vocoder = 0.0, robo = 0.0)), 0f)
    }

    @Test fun vocoderShapeOfItselfIsItself() {
        val x = voice(0.5) { 220.0 }
        val y = Vocoder.shape(x, x, rate)
        assertEquals(x.size, y.size)
        var dot = 0f
        for (i in x.indices) dot += x[i] * y[i]
        assertTrue(dot / (rms(x) * rms(y) * x.size) > 0.95f)
        assertEquals(1.0, (rms(y) / rms(x)).toDouble(), 0.1)
    }

    @Test fun vocoderPlaysTheTunedNote() {
        val x = voice(1.5) { 450.0 }
        val y = Autotune.process(x, rate, AutotuneFX(key = aMinor, vocoder = 1.0))
        assertEquals(x.size, y.size)
        assertTrue(y.all { it.isFinite() && abs(it) <= 1 })
        assertEquals(440.0, medianPitch(y), 4.0)
        assertEquals(1.0, (rms(y) / rms(x)).toDouble(), 0.5)
        val plain = Autotune.process(x, rate, AutotuneFX(key = aMinor))
        var diff = 0f
        for (i in y.indices) diff += (y[i] - plain[i]) * (y[i] - plain[i])
        assertTrue("the synth is clearly there", sqrt(diff / y.size) > rms(plain) * 0.2f)
    }

    @Test fun robo() {
        val x = voice(1.0) { 220.0 }
        assertArrayEquals(x, Robo.apply(x, rate, 0.0), 0f)
        val y = Robo.apply(x, rate, 1.0)
        assertEquals(x.size, y.size)
        assertEquals(1.0, (rms(y) / rms(x)).toDouble(), 0.01)
        var diff = 0f
        for (i in y.indices) diff += (y[i] - x[i]) * (y[i] - x[i])
        assertTrue(sqrt(diff / y.size) > rms(x) * 0.3f)
        val both = Autotune.process(x, rate, AutotuneFX(key = aMinor, vocoder = 0.5, robo = 1.0))
        assertTrue(both.all { it.isFinite() && abs(it) <= 1 })
    }

    @Test fun layersOnOddInput() {
        val fx = AutotuneFX(vocoder = 1.0, robo = 1.0)
        val g = Random(2)
        for (x in listOf(FloatArray(48_000), FloatArray(48_000) { g.nextFloat() * 0.6f - 0.3f }, FloatArray(3000) { 0.1f }, FloatArray(0))) {
            val y = Autotune.process(x, rate, fx)
            assertEquals(x.size, y.size)
            assertTrue(y.all { it.isFinite() })
        }
        assertTrue(Vocoder.layer(FloatArray(0), rate, Autotune.PitchTrack(240, DoubleArray(0))).isEmpty())
    }

    @Test fun glideBecomesSteps() {
        val x = voice(2.2) { t -> 220 * 2.0.pow(minOf(t, 2.0) / 2 * 7 / 12) }
        val y = Autotune.process(x, rate, AutotuneFX(key = aMinor))
        var on = 0; var all = 0; var between = 0
        for (f in Autotune.pitch(y, rate).f0) if (f > 0) {
            val m = 69 + 12 * log2(f / 440)
            all++
            val d = abs(m - m.roundToInt())
            if (d < 0.12 && ((m.roundToInt() % 12) + 12) % 12 in aMinor.notes) on++
            if (d > 0.3) between++
        }
        assertTrue(all > 300)
        assertTrue("on $on of $all", on.toDouble() / all > 0.9)
        assertTrue("between $between of $all", between.toDouble() / all < 0.03)
        val inOff = Autotune.pitch(x, rate).f0.filter { it > 0 }.count { f -> val m = 69 + 12 * log2(f / 440); abs(m - m.roundToInt()) > 0.15 }
        assertTrue(inOff > all / 3)
    }

    @Test fun retuneSpeedInMilliseconds() {
        assertEquals(0.0, AutotuneFX().retuneMs, 0.0)
        assertEquals(Autotune.slowestRetuneMs, AutotuneFX(speed = 0.0).retuneMs, 0.0)
        val x = voice(1.0) { 450.0 }
        val track = Autotune.pitch(x, rate)
        val fast = Autotune.corrections(track, aMinor, 1.0, 1.0)
        val slow = Autotune.corrections(track, aMinor, 1.0, 1 - 100 / Autotune.slowestRetuneMs)
        val first = track.f0.indexOfFirst { it > 0 }
        fun want(i: Int) = 12 * log2(440 / track.f0[i])
        assertEquals(want(first), 12 * log2(fast[first]), 0.01)
        assertEquals(0.63, 12 * log2(slow[first + 20]) / want(first + 20), 0.1)
    }

    // Speech

    @Test fun speechLikeSound() {
        val x = voice(3.0) { t -> 120 + 40 * sin(2 * PI * 0.7 * t) }
        val g = Random(3)
        for (i in x.indices) if ((i / rate) % 0.6 > 0.45) x[i] = g.nextFloat() * 0.04f - 0.02f
        val c = MusicKey(0, false)
        val y = Autotune.process(x, rate, AutotuneFX(key = c))
        assertEquals(x.size, y.size)
        assertTrue(y.all { it.isFinite() })
        assertTrue(offNote(y, c).first < offNote(x, c).first)
        assertTrue(y.maxOf { abs(it) } <= x.maxOf { abs(it) } * 1.05f)
    }

    // Odd input

    @Test fun oddInputDoesNotCrash() {
        for (x in listOf(FloatArray(0), floatArrayOf(0.5f), FloatArray(10), FloatArray(100_000), FloatArray(30_000) { 1f },
                         FloatArray(5_000) { sin(it.toDouble()).toFloat() })) {
            val y = Autotune.process(x, rate, AutotuneFX())
            assertEquals(x.size, y.size)
            assertTrue(y.all { it.isFinite() })
        }
        val (l, r) = Autotune.process(floatArrayOf(0.1f, 0.2f), floatArrayOf(0.3f), rate, AutotuneFX())
        assertEquals(2, l.size)
        assertEquals(1, r.size)
    }

    // Key

    @Test fun keyOfMusic() {
        val chords = listOf(listOf(57.0, 60.0, 64.0), listOf(62.0, 65.0, 69.0), listOf(64.0, 68.0, 71.0), listOf(57.0, 60.0, 64.0))
        val r = 16_000.0
        val x = FloatArray(chords.size * r.toInt())
        for ((n, c) in chords.withIndex()) for (i in 0 until r.toInt()) {
            val t = i / r
            var s = 0.0
            for (m in c + (c[0] - 12)) s += sin(2 * PI * 440 * 2.0.pow((m - 69) / 12) * t)
            x[n * r.toInt() + i] = (s * 0.1).toFloat()
        }
        assertEquals(MusicKey(9, true), KeyDetect.key(ofMusic = x, rate = r))
    }

    @Test fun keyOfAVoice() {
        val notes = listOf(60.0, 64.0, 67.0, 65.0, 64.0, 62.0, 60.0, 67.0, 64.0, 60.0, 62.0, 59.0, 60.0)
        val x = voice(notes.size * 0.3) { t -> 440 * 2.0.pow((notes[minOf(notes.size - 1, (t / 0.3).toInt())] - 69) / 12) }
        assertEquals(MusicKey(0, false), KeyDetect.key(fromPitch = Autotune.pitch(x, rate)))
    }

    @Test fun snapStaysOnTheLastNote() {
        val c = MusicKey(0, false).notes
        assertEquals(62.0, Autotune.snap(61.4, c, null), 0.0)
        assertEquals(60.0, Autotune.snap(60.4, c, null), 0.0)
        assertEquals(60.0, Autotune.snap(60.6, c, 60.0), 0.0)
        assertEquals(62.0, Autotune.snap(61.8, c, 60.0), 0.0)
    }

    @Test fun keyNames() {
        assertEquals("A minor", MusicKey(9, true).title(false))
        assertEquals("a moll", MusicKey(9, true).title(true))
        assertEquals("H dur", MusicKey(11, false).title(true))
        assertEquals("B dur", MusicKey(10, false).title(true))
        assertEquals(24, MusicKey.all.size)
    }

    // Settings

    @Test fun settingsAreKeptAndMakeTheirOwnSound() {
        val plainFx = SpeechFX()
        assertFalse(plainFx.isActive)
        val fx = SpeechFX(autotune = AutotuneFX(strength = 0.8, speed = 0.5, key = MusicKey(2, true), vocoder = 0.4, robo = 0.7))
        assertTrue(fx.isActive)
        val back = BomboJson.decodeFromString(SpeechFX.serializer(), BomboJson.encodeToString(SpeechFX.serializer(), fx))
        assertEquals(fx.autotune, back.autotune)
        assertNull(BomboJson.decodeFromString(SpeechFX.serializer(), """{"denoise":0.5}""").autotune)

        val a = SpeechCleanup.key(SpeechSource("x.mov", fx))
        assertNotEquals(a, SpeechCleanup.key(SpeechSource("x.mov", fx.copy(autotune = fx.autotune!!.copy(key = MusicKey(3, true))))))
        assertNotEquals(a, SpeechCleanup.key(SpeechSource("x.mov", fx.copy(autotune = fx.autotune!!.copy(vocoder = 0.5)))))
        assertNotEquals(a, SpeechCleanup.key(SpeechSource("x.mov", fx.copy(autotune = fx.autotune!!.copy(robo = 0.5)))))
        // a project saved before Vocoder and Robo: they start at 0, the rest stays
        val older = BomboJson.decodeFromString(AutotuneFX.serializer(), """{"strength":1,"speed":0.5,"key":{"tonic":2,"minor":true}}""")
        assertEquals(0.0, older.vocoder, 0.0)
        assertEquals(0.0, older.robo, 0.0)
        assertEquals(MusicKey(2, true), older.key)
        // without autotune the key is the same as before (sounds already made stay)
        val denoise = SpeechFX(denoise = 1.0)
        assertNotEquals(SpeechCleanup.key(SpeechSource("x.mov", denoise)), SpeechCleanup.key(SpeechSource("x.mov", denoise.copy(autotune = AutotuneFX()))))
    }

    @Test fun vocoderAndRoboSurviveAnAndroidSave() {
        val raw = """{"denoise":0,"mixIntensity":0.6,"autotune":{"strength":1,"speed":1,"key":{"tonic":9,"minor":true},"vocoder":0.35,"robo":0.8}}"""
        val fx = BomboJson.decodeFromString(SpeechFX.serializer(), raw)
        assertEquals(0.35, fx.autotune!!.vocoder, 1e-9)
        assertEquals(0.8, fx.autotune!!.robo, 1e-9)
        val again = BomboJson.encodeToString(SpeechFX.serializer(), fx)
        assertTrue(again, again.contains("\"vocoder\":0.35") && again.contains("\"robo\":0.8"))
    }

    @Test fun speechApplyKeepsEachOnesAutotune() {
        val out = SpeechFX.voiceCopy(SpeechFX(denoise = 1.0), SpeechFX(autotune = AutotuneFX(strength = 0.3)))
        assertEquals(1.0, out!!.denoise, 0.0)
        assertEquals(0.3, out.autotune!!.strength, 0.0)
        assertNull(SpeechFX.voiceCopy(null, null))
        assertNotNull(SpeechFX.voiceCopy(null, SpeechFX(autotune = AutotuneFX(strength = 0.3))))
    }
}
