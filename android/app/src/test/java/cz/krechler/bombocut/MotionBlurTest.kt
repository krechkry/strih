package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.applyMotionBlurAll
import cz.krechler.bombocut.editor.editedBlur
import cz.krechler.bombocut.editor.setBlurDirection
import cz.krechler.bombocut.editor.setMotionBlur
import cz.krechler.bombocut.editor.setMotionBlurOn
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.engine.MotionBlur
import cz.krechler.bombocut.model.BlurDirection
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Motion blur (iOS setMotionBlurOn / setMotionBlur / setBlurDirection, a Stack's blur reaching its clips). */
class MotionBlurTest {
    @Test fun clipSettingsAndApplyToAll() {
        val clips = (1..3).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
        val m = EditorModel(Project(name = "t", clips = clips), null)
        m.tapClip(clips[0].id)
        m.setMotionBlurOn(true); m.setMotionBlur(0.8); m.setBlurDirection(BlurDirection.backward)
        assertEquals(Triple(true, 0.8, BlurDirection.backward), m.editedBlur)
        assertEquals(0.8, m.project.clips[0].blurAmount, 1e-9)
        m.applyMotionBlurAll()
        assertTrue(m.project.clips.all { it.motionBlurOn && it.motionBlur == 0.8 })
        m.undo()
        assertEquals(0.0, m.project.clips[2].blurAmount, 1e-9)
    }

    @Test fun stackBlurReachesItsClips() {
        val clips = (1..2).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
        val m = EditorModel(Project(name = "t", clips = clips), null)
        m.stackClips(clips.map { it.id }.toSet())
        m.setMotionBlurOn(true)
        assertEquals(0.5, m.project.clips[1].blurAmount, 1e-9)
        assertEquals(0.62, MotionBlur.weight(1.0), 1e-9)
    }
}
