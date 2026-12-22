package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.beatWindow
import cz.krechler.bombocut.editor.bpmText
import cz.krechler.bombocut.editor.musicTempo
import cz.krechler.bombocut.editor.nudgeTempo
import cz.krechler.bombocut.editor.selectAudio
import cz.krechler.bombocut.editor.selectedAudio
import cz.krechler.bombocut.editor.setBeatNote
import cz.krechler.bombocut.editor.setBeats
import cz.krechler.bombocut.editor.setBeatsPerBar
import cz.krechler.bombocut.editor.setTempo
import cz.krechler.bombocut.editor.setTempoNote
import cz.krechler.bombocut.editor.setTempoOn
import cz.krechler.bombocut.editor.tempoFirstBeatHere
import cz.krechler.bombocut.editor.typedBPM
import cz.krechler.bombocut.engine.BeatCache
import cz.krechler.bombocut.engine.BeatGrid
import cz.krechler.bombocut.engine.timelineBeats
import cz.krechler.bombocut.engine.timelineMarks
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Which beats are marked (iOS BeatGridTests), the note value on the sound and Project BPM from the music. */
class BeatsTest {
    private val beats = (0 until 9).map { it * 0.5 }   // 120 BPM, 2 bars and a beat

    private fun song(file: String = "song.m4a") = AudioItem(file = file, name = "Song", sourceDuration = 20.0, inPoint = 1.0, start = 2.0, duration = 3.0)
    private fun model(a: AudioItem) = EditorModel(Project(name = "P", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 10.0, inPoint = 0.0, outPoint = 10.0)),
                                                          audio = listOf(a)), null).also { it.selectAudio(a.id) }

    @Test fun noteValues() {
        assertEquals(9, BeatGrid.marks(beats, 4).size)
        assertEquals(listOf(0.0, 2.0, 4.0), BeatGrid.marks(beats, 1).map { it.s })
        assertEquals(listOf(0.0, 1.0, 2.0, 3.0, 4.0), BeatGrid.marks(beats, 2).map { it.s })
        // halves: a mark between every two beats (not after the last)
        assertEquals(17, BeatGrid.marks(beats, 8).size)
        assertEquals(33, BeatGrid.marks(beats, 16).size)
        assertEquals(0.25, BeatGrid.marks(beats, 8)[1].s, 1e-9)
        assertEquals(0, BeatGrid.marks(beats, 8)[1].level)
        assertEquals(2, BeatGrid.marks(beats, 4)[4].level)   // a bar
    }

    @Test fun marksOnTheTimeline() {
        BeatCache.seed(beats, "marks.m4a")
        val a = song("marks.m4a").copy(beatsOn = true, speed = 2.0, duration = 1.5)
        // the file from 1 s to 4 s, twice as fast, from 2 s on the timeline
        assertEquals(listOf(2.0, 2.25, 2.5, 2.75, 3.0, 3.25, 3.5), a.timelineBeats)
        assertEquals(listOf(2.5, 3.5), a.copy(beatNote = 1).timelineBeats)
        assertEquals(13, a.copy(beatNote = 8).timelineBeats.size)
        assertTrue(a.copy(beatsOn = null).timelineBeats.isEmpty())
        // far out only the bars are drawn, all of them still snap
        assertEquals(2, a.copy(beatNote = 8).timelineMarks(4f).size)
    }

    @Test fun noteIsStoredLikeOnTheIPhone() {
        val a = song().copy(beatsOn = true, beatNote = 8)
        val text = BomboJson.encodeToString(AudioItem.serializer(), a)
        assertTrue(text.contains("\"beatNote\":8"))
        assertEquals(a, BomboJson.decodeFromString(AudioItem.serializer(), text))
        assertFalse(BomboJson.encodeToString(AudioItem.serializer(), song()).contains("beatNote"))
    }

    @Test fun pickingANoteTurnsBeatsOn() {
        BeatCache.seed(beats, "pick.m4a")
        val m = model(song("pick.m4a"))
        m.setBeatNote(16)
        assertEquals(true, m.selectedAudio!!.beatsOn)
        assertEquals(16, m.selectedAudio!!.beatNote)
        m.setBeatNote(4)
        assertNull(m.selectedAudio!!.beatNote)
        m.setBeats(false)
        assertNull(m.selectedAudio!!.beatsOn)
    }

    @Test fun theStripShowsFourBarsFromTheBarAtThePlayhead() {
        val long = (0 until 40).map { 0.2 + it * 0.5 }
        val a = song().copy(inPoint = 0.0, duration = 20.0)
        val (from, length) = beatWindow(a, long, 5.0)
        assertEquals(4.2, from, 1e-9); assertEquals(8.0, length, 1e-9)
        assertEquals(0.0 to 8.0, beatWindow(a, emptyList(), 5.0))   // no beats: from the sound's start
    }

    @Test fun projectTempoFromTheMusic() {
        BeatCache.seed((0 until 12).map { 0.3 + it * 60 / 128.02 }, "tempo.m4a")
        val m = model(song("tempo.m4a").copy(inPoint = 0.0))
        assertEquals(128.02, m.musicTempo!!.first, 1e-6)
        assertEquals(2.3, m.musicTempo!!.second, 1e-9)
        m.setTempoOn(true)
        val t = m.project.tempo!!
        assertEquals(128.0, t.bpm, 0.0)                       // the nearest whole number is what was meant
        assertEquals(2.3 % (4 * 60 / 128.0), t.offset, 1e-9)  // a bar starts on the music's first beat
        m.setTempoOn(false)
        assertFalse(m.project.tempo!!.on)
        assertEquals(128.0, m.project.tempo!!.bpm, 0.0)       // off keeps the numbers
    }

    @Test fun typedTempoNoteNudgeAndBar() {
        val m = model(song("none.m4a"))
        m.setTempo(typedBPM("128,5")!!)
        assertEquals(128.5, m.project.tempo!!.bpm, 0.0)
        assertTrue(m.project.tempo!!.on)
        m.setTempo(9000.0); assertEquals(400.0, m.project.tempo!!.bpm, 0.0)
        m.setTempo(120.0)
        m.nudgeTempo(-m.project.tempo!!.beat / 8)
        assertEquals(2.0 - 0.0625, m.project.tempo!!.offset, 1e-9)   // back past the start: the same grid
        m.setTempoNote(16); assertEquals(16, m.project.tempo!!.note)
        m.setTempoNote(4); assertNull(m.project.tempo!!.note)
        m.setBeatsPerBar(3); assertEquals(3, m.project.tempo!!.beatsPerBar)
        m.currentTime = 2.2; m.tempoFirstBeatHere()
        assertEquals(0.7, m.project.tempo!!.offset, 1e-9)
        assertEquals("128.5", bpmText(128.5)); assertEquals("120", bpmText(120.0)); assertEquals("", bpmText(null))
        assertNull(typedBPM("abc")); assertNull(typedBPM("0"))
    }
}
