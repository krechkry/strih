package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.mergeCaption
import cz.krechler.bombocut.editor.selectCue
import cz.krechler.bombocut.editor.splitAll
import cz.krechler.bombocut.editor.splitCaption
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
        // the last line merges with the one before it
        assertTrue(m.mergeCaption())
        assertEquals(listOf("jedna dva tri"), m.project.captionTracks[0].cues.map { it.text })
    }
}
