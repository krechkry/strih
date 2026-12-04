package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.selectAudio
import cz.krechler.bombocut.editor.selectionOff
import cz.krechler.bombocut.editor.toggleDisabled
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Disable / Enable (iOS selectionOff, toggleDisabled, `disabled` in the JSON). */
class DisableTest {
    @Test fun clipOffAndOnAgain() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 2.0)
        val a = AudioItem(file = "s.m4a", name = "S", sourceDuration = 5.0, start = 0.0, duration = 2.0)
        val m = EditorModel(Project(name = "t", clips = listOf(c), audio = listOf(a)), null)
        assertNull(m.selectionOff)
        m.tapClip(c.id)
        assertEquals(false, m.selectionOff)
        m.toggleDisabled()
        assertTrue(m.project.clips[0].isOff)
        m.toggleDisabled()
        assertNull(m.project.clips[0].disabled)
        m.selectAudio(a.id)
        m.toggleDisabled()
        assertTrue(m.project.audio[0].isOff)
        m.undo()
        assertFalse(m.project.audio[0].isOff)
    }

    @Test fun jsonLikeIOS() {
        val off = BomboJson.encodeToString(Clip.serializer(), Clip(mediaFile = "a.mp4", sourceDuration = 2.0, disabled = true))
        assertTrue("\"disabled\":true" in off)
        // on: the key is left out, like Swift's nil
        assertFalse("disabled" in BomboJson.encodeToString(Clip.serializer(), Clip(mediaFile = "a.mp4", sourceDuration = 2.0)))
    }
}
