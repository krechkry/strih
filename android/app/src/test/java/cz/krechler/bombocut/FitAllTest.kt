package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.captionsMoved
import cz.krechler.bombocut.editor.fitAll
import cz.krechler.bombocut.editor.resetCaptionPlacement
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Fill's hold menu (iOS fitAll) and captions Reset (iOS resetCaptionPlacement). */
class FitAllTest {
    @Test fun fillAndFitAll() {
        val clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 2.0, aspect = 16.0 / 9), Clip(mediaFile = "b.mp4", sourceDuration = 2.0, aspect = 16.0 / 9))
        val m = EditorModel(Project(name = "t", clips = clips), null)
        m.fitAll(true)
        assertTrue(m.project.clips.all { it.transform.scale > 3 })
        m.fitAll(false)
        assertTrue(m.project.clips.all { it.transform.scale == 1.0 })
    }

    @Test fun captionsReset() {
        val caps = Captions(language = "en", words = emptyList(), cues = emptyList(), style = CaptionStyle(x = 0.2, rotation = 0.1))
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 2.0)), captionTracks = listOf(caps)), null)
        assertTrue(m.captionsMoved(0))
        m.resetCaptionPlacement(0)
        assertFalse(m.captionsMoved(0))
        assertEquals(0.0, m.project.captionTracks[0].style.x, 1e-9)
    }
}
