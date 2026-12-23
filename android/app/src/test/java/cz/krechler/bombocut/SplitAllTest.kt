package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.mergeCaption
import cz.krechler.bombocut.editor.canMergeCaption
import cz.krechler.bombocut.editor.selectCue
import cz.krechler.bombocut.editor.splitAll
import cz.krechler.bombocut.editor.splitCaption
import cz.krechler.bombocut.editor.soundFromVideo
import cz.krechler.bombocut.editor.canSlip
import cz.krechler.bombocut.editor.slipTo
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS splitAll, splitCaption, mergeCaption. */
class SplitAllTest {
    @Test fun everythingUnderThePlayheadIsCut() {
        val clip = Clip(mediaFile = "a.mp4", sourceDuration = 6.0)
        val p0 = Project(name = "t", clips = listOf(clip))
        val m = EditorModel(p0, null)
        m.currentTime = 3.0
        assertTrue(m.splitAll())
        assertEquals(2, m.project.clips.size)
        m.undo(); assertEquals(1, m.project.clips.size)
    }

    @Test fun captionLineSplitAndMerge() {
        val w = listOf(CaptionWord("jedna", 0.0, 0.4), CaptionWord("dva", 0.5, 0.9), CaptionWord("tri", 1.0, 1.4))
        val cue = CaptionCue(start = 0.0, end = 1.5, text = "jedna dva tri", words = w)
        val caps = Captions("cs", w, listOf(cue), CaptionStyle())
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 3.0)), captionTracks = listOf(caps)), null)
        m.selectCue(0, cue.id)
        m.currentTime = 0.95       // nearest gap: between "dva" and "tri"
        assertTrue(m.splitCaption())
        val cues = m.project.captionTracks[0].cues
        assertEquals(listOf("jedna dva", "tri"), cues.map { it.text })
        assertEquals(cues[1].id, m.selectedCue!!.second)
        // Merge waits for the neighbour (iOS mergePick), a tap on the line before joins them
        assertTrue(m.canMergeCaption)
        assertTrue(m.mergeCaption())
        assertEquals(cues[1].id, m.mergePick)
        m.selectCue(0, cues[0].id)
        assertEquals(listOf("jedna dva tri"), m.project.captionTracks[0].cues.map { it.text })
        assertEquals(null, m.mergePick)
        // one line left: nothing to merge with, and a single word can't be split
        assertTrue(!m.canMergeCaption)
    }
}

class SoundFromVideoTest {
    @Test fun clipSoundUnderTheClip() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 6.0, inPoint = 1.0, outPoint = 5.0, volume = 0.5)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 3.0)
        val m = EditorModel(Project(name = "t", clips = listOf(b, a)), null)
        m.tapClip(a.id)
        assertTrue(m.soundFromVideo())
        val s = m.project.audio.single()
        assertEquals("a.mp4", s.file); assertEquals(1.0, s.inPoint, 0.0); assertEquals(3.0, s.start, 1e-9)
        assertEquals(4.0, s.duration, 1e-9); assertEquals(0.5, s.volume, 0.0)
        assertEquals(0.0, m.project.clips[1].volume, 0.0)
        m.undo(); assertTrue(m.project.audio.isEmpty())
    }

    /** Speech goes along, a Stack's speed counts, a speed curve needs its sound written first (iOS clipSound). */
    @Test fun whatTheSoundTakesAlong() {
        val fx = cz.krechler.bombocut.model.SpeechFX(denoise = 0.8)
        val fast = Clip(mediaFile = "a.mp4", sourceDuration = 8.0, speed = 2.0, outerSpeed = 2.0, speech = fx)
        val s = cz.krechler.bombocut.editor.clipSoundItem(fast, 1.0, 0.7, null)!!
        assertEquals(4.0, s.speed, 1e-9); assertEquals(2.0, s.duration, 1e-9); assertEquals(fx, s.speech); assertEquals(0.7, s.volume, 0.0)
        // settings that do nothing stay behind
        assertEquals(null, cz.krechler.bombocut.editor.clipSoundItem(fast.copy(speech = cz.krechler.bombocut.model.SpeechFX()), 0.0, 1.0, null)!!.speech)
        val curved = Clip(mediaFile = "a.mp4", sourceDuration = 8.0, speech = fx,
                          speedCurve = listOf(cz.krechler.bombocut.model.SpeedPoint(0.0, 1.0), cz.krechler.bombocut.model.SpeedPoint(1.0, 3.0)))
        assertEquals(null, cz.krechler.bombocut.editor.clipSoundItem(curved, 0.0, 1.0, null))
        val c = cz.krechler.bombocut.editor.clipSoundItem(curved, 2.0, 1.0, "X.wav" to curved.duration + 0.02)!!
        assertEquals("X.wav", c.file); assertEquals(1.0, c.speed, 0.0); assertEquals(curved.duration, c.duration, 1e-9)
        assertEquals(0.0, c.inPoint, 0.0); assertEquals(fx, c.speech)
        val m = EditorModel(Project(name = "t", clips = listOf(curved)), null)
        m.tapClip(curved.id)
        assertTrue(!m.soundFromVideo())
        assertTrue(m.soundFromVideo(mapOf(curved.id to ("X.wav" to 5.0))))
        assertEquals(0.0, m.project.clips[0].volume, 0.0); assertEquals(m.project.audio.single().id, m.selectedAudioID)
    }
}
