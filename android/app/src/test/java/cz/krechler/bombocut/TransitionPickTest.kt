package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.maxCutDuration
import cz.krechler.bombocut.editor.setCutDuration
import cz.krechler.bombocut.editor.setCutTransition
import cz.krechler.bombocut.editor.transitionCutForSelection
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Picking a transition between two clips (iOS setCutTransition, maxCutDuration). */
class TransitionPickTest {
    private fun model(): EditorModel {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 4.0)
        return EditorModel(Project(name = "t", clips = listOf(a, b)), null)
    }

    @Test fun pickChangeAndTakeAway() {
        val m = model()
        m.tapClip(m.project.clips[1].id)
        assertEquals(0, m.transitionCutForSelection)   // the last clip: the cut before it
        m.setCutTransition(0, MotionAnim.fade)
        assertEquals(MotionAnim.fade, m.project.clips[1].cut?.kind)
        m.setCutTransition(0, MotionAnim.smooth)
        assertEquals(0.2, m.project.clips[1].cut!!.duration, 1e-9)
        m.setCutTransition(0, MotionAnim.zoomIn)
        m.setCutDuration(0, 0.8)
        assertEquals(0.8, m.project.clips[1].cut!!.duration, 1e-9)
        m.setCutTransition(0, MotionAnim.none)
        assertNull(m.project.clips[1].cut)
        m.undo()
        assertEquals(MotionAnim.zoomIn, m.project.clips[1].cut?.kind)
    }

    @Test fun longestCut() {
        // two 4 s clips with no footage past their ends: 45 % of 4 s
        assertEquals(1.8, model().maxCutDuration(0), 1e-9)
    }
}
