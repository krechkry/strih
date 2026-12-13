package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionScope
import cz.krechler.bombocut.model.CaptionFit
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Captions for picked clips only (iOS startCaptions with captionClips, startCaptionPick). */
class CaptionScopeTest {
    private val clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 3.0), Clip(mediaFile = "b.mp4", sourceDuration = 3.0),
                               Clip(mediaFile = "c.mp4", sourceDuration = 3.0))

    @Test fun keepsTheOtherClipsCaptions() {
        val p = Project(name = "t", clips = clips)
        val ranges = CaptionScope.ranges(setOf(clips[1].id), p)
        assertEquals(listOf(3.0..6.0), ranges)
        val heard = listOf(CaptionWord("a", 1.0, 1.4), CaptionWord("b", 3.5, 3.9), CaptionWord("c", 7.0, 7.3))
        assertEquals(listOf("b"), CaptionFit.words(heard, ranges).map { it.text })
        val style = CaptionTemplate.builtIns[0].style
        val old = Captions("cs", listOf(CaptionWord("old1", 1.0, 1.5), CaptionWord("old2", 4.0, 4.5), CaptionWord("old3", 7.0, 7.5)),
                           listOf(CaptionCue(text = "old1", start = 1.0, end = 1.5, words = emptyList()),
                                  CaptionCue(text = "old2", start = 4.0, end = 4.5, words = emptyList()),
                                  CaptionCue(text = "old3", start = 7.0, end = 7.5, words = emptyList())), style)
        val fresh = Captions("cs", listOf(CaptionWord("new", 3.5, 3.9)), listOf(CaptionCue(text = "new", start = 3.5, end = 3.9, words = emptyList())), style)
        val m = CaptionScope.merged(old, fresh, ranges)
        assertEquals(listOf("old1", "new", "old3"), m.cues.map { it.text })
        assertEquals(listOf("old1", "new", "old3"), m.words.map { it.text })
    }

    @Test fun pickingClips() {
        val m = EditorModel(Project(name = "t", clips = clips), null)
        m.captionPick = emptySet()
        m.tapClip(clips[0].id); m.tapClip(clips[2].id); m.tapClip(clips[0].id)
        assertEquals(setOf(clips[2].id), m.captionPick)
        // picking for captions doesn't select the clip
        assertNull(m.selectedClipID)
        m.captionClips = m.captionPick
        m.mutate { it.copy(clips = it.clips.dropLast(1)) }
        // a picked clip that is gone: all clips again
        assertNull(m.captionClipsLive)
    }
}
