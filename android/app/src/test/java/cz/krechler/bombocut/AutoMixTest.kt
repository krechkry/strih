package cz.krechler.bombocut

import cz.krechler.bombocut.model.AutoMixPlan
import cz.krechler.bombocut.model.AutoMixSettings
import cz.krechler.bombocut.model.AutoMixSource
import cz.krechler.bombocut.model.LoudnessMeter
import cz.krechler.bombocut.model.LoudnessTarget
import cz.krechler.bombocut.model.MasterLimiter
import cz.krechler.bombocut.model.MixCategory
import cz.krechler.bombocut.model.TimeSpan
import cz.krechler.bombocut.model.VolumeEnvelope
import cz.krechler.bombocut.editor.autoMixSettings
import cz.krechler.bombocut.editor.mixed
import cz.krechler.bombocut.editor.removeAutoMix
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID
import kotlin.math.PI
import kotlin.math.sin

/** Auto Mix (iOS AutoMix.swift): the plan, the duck envelope, the BS.1770 meter, the limiter. */
class AutoMixTest {
    private fun src(cat: MixCategory, lufs: Double, isClip: Boolean = true, speech: List<TimeSpan> = emptyList(),
                    span: TimeSpan = TimeSpan(0.0, 10.0), peak: Double? = null) =
        AutoMixSource(UUID.randomUUID(), isClip, "x", cat, cat, lufs, lufs, peak, span, speech, 1.0)

    @Test fun dialogueOnTopMusicUnder() {
        val voice = src(MixCategory.dialogue, -20.0, speech = listOf(TimeSpan(1.0, 3.0)))
        val music = src(MixCategory.music, -10.0, isClip = false)
        val v = AutoMixPlan.volumes(listOf(voice, music), AutoMixSettings())
        // voice wants +4 dB (the loudest wish: 100 %), music wants -10 dB, so 14 dB under the voice
        assertEquals(1.0, v[voice.id]!!, 1e-9)
        assertEquals(10.0.let { Math.pow(10.0, -14.0 / 20) }, v[music.id]!!, 1e-9)
        val d = AutoMixPlan.ducks(listOf(voice, music), AutoMixSettings())
        assertEquals(listOf(TimeSpan(1.0, 3.0)), d.single().spans)
        assertEquals(1.0, VolumeEnvelope.duck(0.0, d.single().spans, 10.0), 1e-9)
        assertEquals(Math.pow(10.0, -0.5), VolumeEnvelope.duck(2.0, d.single().spans, 10.0), 1e-9)
    }

    @Test fun meterReadsAToneLikeTheStandard() {
        // a 997 Hz sine at -20 dBFS (one channel) reads about -23 LUFS (BS.1770 test signal: 0 dBFS = -3.01 LUFS)
        for (fs in listOf(48_000, 44_100)) {
            val m = LoudnessMeter(1, fs)
            val a = Math.pow(10.0, -20.0 / 20)
            val x = FloatArray(fs * 3) { (a * sin(2 * PI * 997 * it / fs)).toFloat() }
            m.add(x)
            assertEquals("fs $fs", -23.0, m.integrated()!!, 0.2)
        }
    }

    @Test fun limiterKeepsUnderTheCeiling() {
        val l = MasterLimiter(12.0, -1.0, channels = 1)
        val x = FloatArray(48_000) { (0.5 * sin(2 * PI * 200 * it / 48_000.0)).toFloat() }
        l.process(x)
        val ceiling = Math.pow(10.0, -1.0 / 20).toFloat()
        assertTrue(x.all { kotlin.math.abs(it) <= ceiling + 1e-6f })
    }
}

class AutoMixApplyTest {
    @Test fun applyAndRemove() {
        val clip = cz.krechler.bombocut.model.Clip(mediaFile = "a.mp4", sourceDuration = 10.0)
        val song = cz.krechler.bombocut.model.AudioItem(file = "s.m4a", name = "song", sourceDuration = 30.0, start = 0.0, duration = 10.0)
        val m = cz.krechler.bombocut.editor.EditorModel(cz.krechler.bombocut.model.Project(name = "t", clips = listOf(clip), audio = listOf(song)), null)
        val voice = AutoMixSource(clip.id, true, "Clip 1", MixCategory.dialogue, MixCategory.dialogue, -20.0, -20.0, -14.0,
                                  TimeSpan(0.0, 10.0), listOf(TimeSpan(2.0, 4.0)), 1.0)
        val music = AutoMixSource(song.id, false, "song", MixCategory.music, MixCategory.music, -10.0, null, -6.0,
                                  TimeSpan(0.0, 10.0), emptyList(), 1.0)
        m.mixed(listOf(voice, music), cz.krechler.bombocut.model.LoudnessTarget.youtube)
        assertTrue(m.project.audio[0].volume < 0.5)
        assertEquals(1, m.project.autoMix!!.ducks.size)
        // the master stage works the mix out and aims at YouTube
        assertTrue(cz.krechler.bombocut.engine.MasterStage.of(m.project) != null)
        m.removeAutoMix()
        assertEquals(1.0, m.project.audio[0].volume, 0.0)
        assertEquals(null, m.project.autoMix)
    }

    private fun span(a: Double, b: Double) = TimeSpan(a, b)
    private val clip = cz.krechler.bombocut.model.Clip(mediaFile = "a.mp4", sourceDuration = 10.0, inPoint = 0.0, outPoint = 10.0)
    private val song = cz.krechler.bombocut.model.AudioItem(file = "s.m4a", name = "song", sourceDuration = 30.0, start = 0.0, duration = 10.0)
    private fun heard(id: UUID, cat: MixCategory, isClip: Boolean, lufs: Double) = AutoMixSource(id, isClip, "x", cat, cat, lufs, null, null, span(0.0, 10.0), emptyList(), 1.0)
    private fun editor() = cz.krechler.bombocut.editor.EditorModel(cz.krechler.bombocut.model.Project(name = "t", clips = listOf(clip), audio = listOf(song)), null)

    /** A sound switched off isn't listened to, and one switched off since keeps its volume. */
    @Test fun disabledSoundsAreLeftAlone() {
        val m = editor()
        val off = m.project.copy(audio = listOf(song.copy(disabled = true)))
        assertEquals(listOf(clip.id), cz.krechler.bombocut.engine.AutoMixAnalyzer.inputs(off).map { it.id })
        m.mixed(listOf(heard(clip.id, MixCategory.dialogue, true, -20.0), heard(song.id, MixCategory.music, false, -10.0)), LoudnessTarget.tiktok)
        val st = m.project.autoMix!!
        val p = cz.krechler.bombocut.editor.applyAutoMix(st, off)
        assertEquals(1.0, p.audio[0].volume, 0.0)
        val muted = cz.krechler.bombocut.editor.applyAutoMix(st, off.copy(audio = listOf(song.copy(volume = 0.0))))
        assertEquals(0.0, muted.audio[0].volume, 0.0)
    }

    /** The platform picked last is remembered for the next project; a mixed project shows its own. */
    @Test fun platformIsRemembered() {
        val before = cz.krechler.bombocut.model.Defaults.store
        cz.krechler.bombocut.model.Defaults.store = cz.krechler.bombocut.model.MemorySettings()
        try {
            val m = editor()
            assertEquals(LoudnessTarget.instagram, m.autoMixSettings.target)
            m.autoMixSettings = AutoMixSettings(target = LoudnessTarget.podcast)
            assertEquals(null, m.project.autoMix)                       // nothing mixed yet: only remembered
            assertEquals(LoudnessTarget.podcast, editor().autoMixSettings.target)
            m.mixed(listOf(heard(clip.id, MixCategory.dialogue, true, -20.0)), LoudnessTarget.tv)
            assertEquals(LoudnessTarget.tv, m.autoMixSettings.target)
            m.autoMixSettings = AutoMixSettings(target = LoudnessTarget.youtube)   // mixed again right away
            assertEquals(LoudnessTarget.youtube, m.project.autoMix!!.settings.target)
        } finally { cz.krechler.bombocut.model.Defaults.store = before }
    }

    /** The master stage's gain stays in iOS's range; video layers are heard in the measured mix. */
    @Test fun masterStage() {
        assertEquals(-4.0, cz.krechler.bombocut.engine.MasterStage.gain(-14.0, -10.0), 0.0)
        assertEquals(30.0, cz.krechler.bombocut.engine.MasterStage.gain(-12.0, -60.0), 0.0)
        val layer = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Video("v.mp4", 20.0, 2.0), start = 6.0, duration = 8.0, speed = 2.0, volume = 0.5)
        val p = editor().project.copy(overlays = listOf(layer, layer.copy(id = UUID.randomUUID(), volume = 0.0)))
        val s = cz.krechler.bombocut.engine.MasterStage.layerSounds(p) { true }.single()
        assertEquals(4.0, s.duration, 1e-9)       // to the end of the video
        assertEquals(2.0, s.inPoint, 0.0); assertEquals(2.0, s.speed, 0.0); assertEquals(0.5, s.volume, 0.0)
    }

    /** Effects go by their loudest moment and are never pushed up more than a little; a shout is capped (iOS). */
    @Test fun effectsByTheirLoudestMoment() {
        val d = heard(UUID.randomUUID(), MixCategory.dialogue, true, -20.0).copy(peakLUFS = -14.0)
        val e = heard(UUID.randomUUID(), MixCategory.effects, true, -35.0).copy(peakLUFS = -20.0)
        val shout = heard(UUID.randomUUID(), MixCategory.dialogue, true, -20.0).copy(peakLUFS = -6.0)
        val v = AutoMixPlan.volumes(listOf(d, e, shout), AutoMixSettings())
        assertEquals(1.0, v[d.id]!!, 1e-9)
        assertEquals(Math.pow(10.0, -2.0 / 20), v[e.id]!!, 1e-6)
        assertEquals(Math.pow(10.0, -8.0 / 20), v[shout.id]!!, 1e-6)
    }
}
