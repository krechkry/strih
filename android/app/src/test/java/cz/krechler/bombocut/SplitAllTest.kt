package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.mergeCaption
import cz.krechler.bombocut.editor.canMergeCaption
import cz.krechler.bombocut.editor.selectCue
import cz.krechler.bombocut.editor.splitAll
import cz.krechler.bombocut.editor.splitCaption
import cz.krechler.bombocut.editor.soundFromVideo
import cz.krechler.bombocut.editor.addVoiceTake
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
}

class VoiceTakeTest {
    @Test fun takeBecomesASoundWhereThePictureStarted() {
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 10.0))), null)
        m.addVoiceTake("voice-A.m4a", 2.0, 3.5)
        val a = m.project.audio.single()
        assertEquals(2.0, a.start, 0.0); assertEquals(3.5, a.duration, 1e-9); assertTrue(a.name.endsWith("1"))
        m.addVoiceTake("voice-B.m4a", 9.0, 3.0)   // stops at the end of the video
        assertEquals(1.0, m.project.audio[1].duration, 1e-9)
        m.addVoiceTake("voice-C.m4a", 1.0, 0.1)   // too short: nothing
        assertEquals(2, m.project.audio.size)
    }
}

class SlipTest {
    @Test fun footageSlidesInsideTheClip() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 10.0, inPoint = 2.0, outPoint = 5.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a)), null)
        m.tapClip(a.id)
        assertTrue(m.canSlip)
        m.slipTo(6.0)
        assertEquals(6.0, m.project.clips[0].inPoint, 1e-9); assertEquals(9.0, m.project.clips[0].outPoint, 1e-9)
        m.slipTo(20.0)                                   // stops at the end of the file
        assertEquals(7.0, m.project.clips[0].inPoint, 1e-9)
        assertEquals(3.0, m.project.duration, 1e-9)      // same length
    }
}
