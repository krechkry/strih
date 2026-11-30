package cz.krechler.bombocut

import cz.krechler.bombocut.editor.AutoMixEdits
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.AutoMixPlan
import cz.krechler.bombocut.model.AutoMixSettings
import cz.krechler.bombocut.model.AutoMixSource
import cz.krechler.bombocut.model.AutoMixState
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.LoudnessMeter
import cz.krechler.bombocut.model.LoudnessTarget
import cz.krechler.bombocut.model.MasterLimiter
import cz.krechler.bombocut.model.MixCategory
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.TimeSpan
import cz.krechler.bombocut.model.VoiceoverTiming
import cz.krechler.bombocut.model.VolumeEnvelope
import cz.krechler.bombocut.model.WaveformMath
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.pow
import kotlin.math.sin

/** Auto Mix (AUD-05), voiceover timing (AUD-02) and the clip waveform (AUD-03): iOS 1.4's tests with the same numbers. */
class AutoMixTest {
    private fun sine(amp: Float, seconds: Double, hz: Double = 997.0, rate: Int = 48_000): FloatArray {
        val n = (seconds * rate).toInt()
        return FloatArray(n * 2) { i -> amp * sin(2 * PI * hz * (i / 2) / rate).toFloat() }
    }

    /** EBU Tech 3341: a 1 kHz stereo sine at -20 dBFS reads -20 LUFS; silence is gated away. */
    @Test fun meterReadsSine() {
        val m = LoudnessMeter(2); m.add(sine(0.1f, 5.0))
        assertEquals(-20.0, m.integrated()!!, 0.3)
        val quiet = LoudnessMeter(2); quiet.add(FloatArray(48_000 * 2 * 2))
        assertNull(quiet.integrated())
        // Android also measures 44.1 kHz files at their own rate
        val cd = LoudnessMeter(2, 44_100); cd.add(sine(0.1f, 5.0, rate = 44_100))
        assertEquals(-20.0, cd.integrated()!!, 0.3)
    }

    @Test fun meterWindow() {
        val m = LoudnessMeter(2); m.add(sine(0.1f, 3.0) + sine(0.01f, 3.0))
        assertEquals(-20.0, m.integrated { it < 2.8 }!!, 0.5)
    }

    private fun source(c: MixCategory, lufs: Double, clip: Boolean = true, span: TimeSpan = TimeSpan(0.0, 20.0),
                       speech: List<TimeSpan> = emptyList(), peak: Double? = null) =
        AutoMixSource(UUID.randomUUID(), clip, "x", c, c, lufs, null, peak, span, speech, 1.0)

    @Test fun volumes() {
        val d = source(MixCategory.dialogue, -30.0); val m = source(MixCategory.music, -10.0, clip = false)
        val v = AutoMixPlan.volumes(listOf(d, m), AutoMixSettings())
        assertEquals(1.0, v[d.id]!!, 1e-9)
        assertEquals(10.0.pow(-24.0 / 20), v[m.id]!!, 1e-6)
    }

    @Test fun effectsByTheirLoudestMoment() {
        val d = source(MixCategory.dialogue, -20.0, peak = -14.0)
        val e = source(MixCategory.effects, -35.0, peak = -20.0)
        val shout = source(MixCategory.dialogue, -20.0, peak = -6.0)
        val v = AutoMixPlan.volumes(listOf(d, e, shout), AutoMixSettings())
        assertEquals(1.0, v[d.id]!!, 1e-9)
        assertEquals(10.0.pow(-2.0 / 20), v[e.id]!!, 1e-6)
        assertEquals(10.0.pow(-8.0 / 20), v[shout.id]!!, 1e-6)
    }

    @Test fun momentaryMax() {
        val m = LoudnessMeter(2); m.add(sine(0.01f, 3.0) + sine(0.1f, 1.0) + sine(0.01f, 3.0))
        assertEquals(-20.0, m.momentaryMax()!!, 0.6)
    }

    @Test fun ducks() {
        val d = source(MixCategory.dialogue, -20.0, speech = listOf(TimeSpan(2.0, 5.0), TimeSpan(5.5, 8.0)))
        val m = source(MixCategory.music, -14.0, clip = false)
        val ducks = AutoMixPlan.ducks(listOf(d, m), AutoMixSettings())
        assertEquals(1, ducks.size)
        assertEquals(m.id, ducks[0].audioID)
        assertEquals(listOf(TimeSpan(2.0, 8.0)), ducks[0].spans)
        assertTrue(AutoMixPlan.ducks(listOf(d, m), AutoMixSettings(duckMusic = false)).isEmpty())
    }

    @Test fun envelope() {
        val pts = VolumeEnvelope.points(0.0, 20.0, 1.0, 0.0, 0.0, listOf(TimeSpan(2.0, 8.0)), 10.0)
        fun at(t: Double) = pts.first { abs(it.first - t) < 1e-9 }.second
        assertEquals(1.0, at(0.0), 1e-9)
        assertEquals(1.0, at(1.75), 1e-9)
        assertEquals(10.0.pow(-0.5), at(2.0), 1e-9)
        assertEquals(10.0.pow(-0.5), at(8.0), 1e-9)
        assertEquals(1.0, at(8.6), 1e-9)
        assertEquals(pts.map { it.first }.sorted(), pts.map { it.first })
        // between points: linear (halfway down the attack)
        assertEquals((1 + 10.0.pow(-0.5)) / 2, VolumeEnvelope.at(pts, 1.875), 1e-9)
    }

    @Test fun limiterCeiling() {
        val lim = MasterLimiter(20.0, -1.5)
        val x = sine(0.5f, 1.0)
        lim.process(x)
        val ceiling = 10.0.pow(-1.5 / 20).toFloat()
        val top = x.maxOf { abs(it) }
        assertTrue(top <= ceiling + 1e-6f)
        assertTrue(top > ceiling * 0.9f)
    }

    @Test fun guess() {
        assertEquals(MixCategory.dialogue, AutoMixPlan.guess(0.7, 0.1, 30.0, false))
        assertEquals(MixCategory.music, AutoMixPlan.guess(0.1, 0.8, 60.0, false))
        assertEquals(MixCategory.effects, AutoMixPlan.guess(0.0, 0.0, 2.0, false))
        assertEquals(MixCategory.ambience, AutoMixPlan.guess(0.0, 0.1, 40.0, false))
        assertEquals(MixCategory.dialogue, AutoMixPlan.guess(0.0, 0.9, 40.0, true))
    }

    /** Apply sets volumes (not on a muted sound), Remove puts the old ones back; the state reads as iOS writes it. */
    @Test fun applyAndRemove() {
        val c = Clip.new("a.mov", 10.0)
        val muted = Clip.new("b.mov", 10.0).copy(volume = 0.0)
        val a = AudioItem(file = "m.m4a", name = "m", sourceDuration = 20.0, start = 0.0, duration = 20.0, volume = 0.8)
        val p = Project(name = "t", clips = listOf(c, muted), audio = listOf(a))
        val st = AutoMixState(AutoMixSettings(target = LoudnessTarget.youtube), listOf(
            AutoMixSource(c.id, true, "Clip 1", MixCategory.dialogue, MixCategory.dialogue, -30.0, -28.0, null, TimeSpan(0.0, 10.0), listOf(TimeSpan(1.0, 4.0)), 1.0),
            AutoMixSource(muted.id, true, "Clip 2", MixCategory.dialogue, MixCategory.dialogue, -20.0, null, null, TimeSpan(10.0, 20.0), emptyList(), 0.0),
            AutoMixSource(a.id, false, "m", MixCategory.music, MixCategory.music, -10.0, null, null, TimeSpan(0.0, 20.0), emptyList(), 0.8)))
        val mixed = AutoMixEdits.apply(st, p)
        assertEquals(0.0, mixed.clips[1].volume, 1e-9)
        assertTrue(mixed.audio[0].volume < 0.2)
        assertEquals(1, mixed.autoMix!!.ducks.size)
        val json = BomboJson.encodeToString(Project.serializer(), mixed)
        assertTrue(json, json.contains("\"autoMix\"") && json.contains("\"target\":\"youtube\"") && json.contains("\"audioID\""))
        val back = AutoMixEdits.remove(BomboJson.decodeFromString(Project.serializer(), json))
        assertNull(back.autoMix)
        assertEquals(0.8, back.audio[0].volume, 1e-9)
        assertEquals(1.0, back.clips[0].volume, 1e-9)
        // a project without Auto Mix doesn't write the key
        assertTrue(!BomboJson.encodeToString(Project.serializer(), p).contains("autoMix"))
    }

    @Test fun voiceoverPlacement() {
        val p = VoiceoverTiming.place(4.9, 5.0, 3.0, 20.0)!!
        assertEquals(5.0, p.start, 1e-9); assertEquals(0.1, p.inPoint, 1e-9); assertEquals(2.9, p.duration, 1e-9)
        val late = VoiceoverTiming.place(5.2, 5.0, 3.0, 20.0)!!
        assertEquals(5.2, late.start, 1e-9); assertEquals(0.0, late.inPoint, 1e-9); assertEquals(3.0, late.duration, 1e-9)
        assertEquals(1.0, VoiceoverTiming.place(18.95, 19.0, 3.0, 20.0)!!.duration, 1e-9)
        val zero = VoiceoverTiming.place(-0.1, 0.0, 2.0, 20.0)!!
        assertEquals(0.0, zero.start, 1e-9); assertEquals(0.1, zero.inPoint, 1e-9)
        assertNull(VoiceoverTiming.place(5.0, 5.0, 0.2, 20.0))
        assertEquals(3.5, VoiceoverTiming.timeline(100.5, 3.0, 100.0), 1e-9)
        assertEquals(2.5, VoiceoverTiming.timeline(99.5, 3.0, 100.0), 1e-9)
    }

    @Test fun voiceoverLevel() {
        assertEquals(0f, VoiceoverTiming.level(ShortArray(1024)), 1e-6f)
        val s = ShortArray(1024) { (sin(it * 2 * PI * 440 / 48_000) * 32767).toInt().toShort() }
        assertTrue(VoiceoverTiming.level(s) > 0.9f)
        assertEquals("1:05", VoiceoverTiming.clock(65.4))
    }

    /** AUD-03: at 2x the tile shows twice as much file per column; a reversed mapping reads the same peaks. */
    @Test fun clipWaveformFollowsSpeed() {
        val peaks = FloatArray(400) { if (it in 100 until 200) 1f else 0.1f }   // loud from 1 s to 2 s of the file
        // a clip at 2x: 2 s on the timeline shows 4 s of the file; the loud part is the second quarter
        val cols = WaveformMath.columns(peaks, 0.0, 0.0, 8, source = { it * 2 }, local = 2.0)
        assertEquals(0.66f, cols[2], 1e-5f)
        assertTrue(cols[5] < 0.2f)
        val rev = WaveformMath.columns(peaks, 0.0, 0.0, 8, source = { 4 - it * 2 }, local = 2.0)
        assertEquals(0.66f, rev[5], 1e-5f)
        assertNotNull(rev)
    }
}
