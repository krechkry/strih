package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.canEase
import cz.krechler.bombocut.editor.currentEase
import cz.krechler.bombocut.editor.keyframeStep
import cz.krechler.bombocut.editor.setEasing
import cz.krechler.bombocut.editor.toggleKeyframe
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Ease
import cz.krechler.bombocut.model.EaseDir
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class EasingTest {
    @Test fun easingAndStepsBetweenKeyframes() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 6.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a)), null)
        m.tapClip(a.id)
        m.currentTime = 1.0; m.toggleKeyframe()
        assertFalse(m.canEase)                          // one keyframe: nothing to ease
        m.currentTime = 3.0; m.toggleKeyframe()
        m.currentTime = 5.0; m.toggleKeyframe()
        // between the 2nd and 3rd: the panel edits the 2nd; at the last one it edits the one before
        m.currentTime = 4.0
        assertEquals(Ease.smooth to EaseDir.both, m.currentEase)
        m.setEasing(Ease.quad, EaseDir.`in`)
        val keys = m.project.clips[0].keyframes
        assertEquals(listOf(Ease.smooth, Ease.quad, Ease.smooth), keys.map { it.ease })
        assertEquals(EaseDir.`in`, keys[1].easeDir)
        m.setEasing(Ease.bezier, EaseDir.both, all = true)
        assertTrue(m.project.clips[0].keyframes.all { it.ease == Ease.bezier && it.easeDir == null })
        // steps
        assertEquals(5.0, m.keyframeStep(1)!!, 1e-6)
        assertEquals(3.0, m.keyframeStep(-1)!!, 1e-6)
        m.currentTime = 5.0
        assertNull(m.keyframeStep(1))
    }
}
