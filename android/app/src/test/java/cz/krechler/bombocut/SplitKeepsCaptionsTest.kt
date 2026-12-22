package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Test

/** Found in the night test: splitting a clip under a caption line cut the line to 0.04 s (it ended at the split). */
class SplitKeepsCaptionsTest {
    @Test fun aLineOverANewSplitKeepsItsLength() {
        val w = listOf(CaptionWord("ale", 4.96, 5.2), CaptionWord("cesta", 5.3, 5.7), CaptionWord("trvala", 5.8, 6.2))
        val cue = CaptionCue(start = 4.96, end = 6.2, text = "ale cesta trvala", words = w)
        val caps = Captions("cs", w, listOf(cue), CaptionStyle())
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 9.8)), captionTracks = listOf(caps)), null)
        m.currentTime = 5.0
        m.split()
        assertEquals(2, m.project.clips.size)
        val c = m.project.captionTracks[0].cues.single()
        assertEquals(4.96, c.start, 1e-6)
        assertEquals(6.2, c.end, 1e-3)
        assertEquals(listOf("ale", "cesta", "trvala"), c.words.map { it.text })
    }
}
