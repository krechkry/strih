// Sound fades (iOS FadeSliders, setAudioFade, Fade): up to 5 s, never over half, a Stack's on its outer clips.
package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.longestFade
import cz.krechler.bombocut.editor.setAudioFade
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class SoundFadeTest {
    @Test fun upToFiveSecondsNeverOverHalf() {
        assertEquals(5.0, longestFade(30.0), 1e-9)
        assertEquals(2.0, longestFade(4.0), 1e-9)
        assertEquals(0.1, longestFade(0.1), 1e-9)
    }

    @Test fun aFadeIsOneUndoStep() {
        val a = AudioItem(file = "a.m4a", name = "a", sourceDuration = 20.0, start = 0.0, duration = 20.0, fadeOut = 1.0)
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 20.0)), audio = listOf(a)), null)
        m.setAudioFade(a.id, fadeIn = 4.5)
        assertEquals(4.5, m.project.audio[0].fadeIn!!, 1e-9); assertEquals(1.0, m.project.audio[0].fadeOut!!, 1e-9)
        m.setAudioFade(a.id, fadeOut = 0.03)   // next to nothing: no fade
        assertNull(m.project.audio[0].fadeOut)
        m.undo(); m.undo()
        assertEquals(a, m.project.audio[0])
    }

    @Test fun aStackFadesOnItsOuterClips() {
        val c = (0..2).map { Clip(mediaFile = "$it.mp4", sourceDuration = 10.0) }
        val st = ClipStack(clipIDs = c.map { it.id }, fadeIn = 3.0, fadeOut = 6.0)
        assertEquals(3.0 to 0.0, st.fades(c[0]))
        assertEquals(0.0 to 0.0, st.fades(c[1]))
        assertEquals(0.0 to 5.0, st.fades(c[2]))
        assertEquals(4.0 to 0.0, st.fades(c[0].copy(fadeIn = 4.0)))
    }
}
