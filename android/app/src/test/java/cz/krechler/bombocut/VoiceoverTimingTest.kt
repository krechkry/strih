// Ported from Tests/VoiceoverTimingTests.swift: where a voiceover take lands, and the live meter.
package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.addVoiceTake
import cz.krechler.bombocut.editor.voiceoverClock
import cz.krechler.bombocut.editor.voiceoverCountdown
import cz.krechler.bombocut.engine.VoiceRecorder
import cz.krechler.bombocut.engine.VoiceoverTiming
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.sin

class VoiceoverTimingTest {
    /** The mic starts a moment before the picture: the pre-roll is skipped with the in point. */
    @Test fun preRollBecomesInPoint() {
        val p = VoiceoverTiming.place(4.9, 5.0, 3.0, 20.0)!!
        assertEquals(5.0, p.start, 1e-9); assertEquals(0.1, p.inPoint, 1e-9); assertEquals(2.9, p.duration, 1e-9)
    }

    /** The first sample came after the picture started (a slow mic): the take starts where it was heard. */
    @Test fun lateStart() {
        val p = VoiceoverTiming.place(5.2, 5.0, 3.0, 20.0)!!
        assertEquals(5.2, p.start, 1e-9); assertEquals(0.0, p.inPoint, 1e-9); assertEquals(3.0, p.duration, 1e-9)
    }

    /** Nothing reaches past the video's end, nothing before 0, a blip is no take. */
    @Test fun limits() {
        assertEquals(1.0, VoiceoverTiming.place(18.95, 19.0, 3.0, 20.0)!!.duration, 1e-9)
        val zero = VoiceoverTiming.place(-0.1, 0.0, 2.0, 20.0)!!
        assertEquals(0.0, zero.start, 1e-9); assertEquals(0.1, zero.inPoint, 1e-9)
        assertNull(VoiceoverTiming.place(5.0, 5.0, 0.2, 20.0))
    }

    /** The mic's clock to timeline time from one reading of the player's clock. */
    @Test fun clockMapping() {
        val a = VoiceoverTiming.Anchor(3.0, 100.0)
        assertEquals(3.5, VoiceoverTiming.timeline(100.5, a), 1e-9)
        assertEquals(2.5, VoiceoverTiming.timeline(99.5, a), 1e-9)
        // the mic's own clock: frame 48000 was heard at 10 s, so frame 24000 half a second earlier
        assertEquals(9.5, VoiceRecorder.heardAt(24_000, 48_000, 10.0), 1e-9)
    }

    /** The live meter: silence is 0, a loud sine is near the top. */
    @Test fun level() {
        assertEquals(0f, VoiceRecorder.level(ShortArray(1024), 1024), 1e-6f)
        val s = ShortArray(1024) { (32767 * sin(it * 2 * PI * 440 / 48_000)).toInt().toShort() }
        assertTrue(VoiceRecorder.level(s, 1024) > 0.9f)
    }

    /** One take is one undo step, takes are numbered (older ones named "voice-" too), a blip is thrown away. */
    @Test fun takesBecomeSounds() {
        Defaults.store = MemorySettings()
        val old = AudioItem(file = "voice-OLD.m4a", name = "Voice 1", sourceDuration = 1.0, start = 0.0, duration = 1.0)
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 20.0)), audio = listOf(old)), null)
        assertTrue(m.addVoiceTake("voiceover-A.m4a", 3.0, firstTimeline = 4.9, from = 5.0))
        val a = m.project.audio.last()
        assertEquals("Voice 2", a.name); assertEquals(5.0, a.start, 1e-9); assertEquals(0.1, a.inPoint, 1e-9); assertEquals(2.9, a.duration, 1e-9)
        assertFalse(m.addVoiceTake("voiceover-B.m4a", 0.25, firstTimeline = 5.0, from = 5.0))
        assertEquals(2, m.project.audio.size)
        m.undo()
        assertEquals(listOf(old), m.project.audio)
    }

    @Test fun countdownIsRemembered() {
        Defaults.store = MemorySettings()
        assertTrue(voiceoverCountdown)
        voiceoverCountdown = false
        assertFalse(voiceoverCountdown)
        assertEquals("1:05", voiceoverClock(65.4))
    }
}
