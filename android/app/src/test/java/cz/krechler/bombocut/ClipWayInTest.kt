package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.openTransitionForSelection
import cz.krechler.bombocut.editor.setClipAnim
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.editor.transitionCutForSelection
import cz.krechler.bombocut.model.AnimPair
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Pose
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A clip's and a Stack's own way in / out and opacity (iOS ClipAnimSheet edges, FrameCompositor anim + opacity). */
class ClipWayInTest {
    private fun clips(n: Int) = (1..n).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }

    @Test fun edgesOfTheTransitionPanel() {
        val m = EditorModel(Project(name = "t", clips = clips(3)), null)
        m.selectedClipID = m.project.clips[0].id
        m.openTransitionForSelection()
        assertEquals(0, m.transitionCutForSelection)          // the first clip opens at its end
        m.transitionAtStart = true
        assertNull(m.transitionCutForSelection)               // its start is the start of the video
        m.setClipAnim(AnimPair(inAnim = MotionAnim.fade, inDur = 0.5))
        assertEquals(MotionAnim.fade, m.project.clips[0].anim.inAnim)
        // a Stack of the last two: opens at its start, the cut into it
        m.stackClips(m.project.clips.drop(1).map { it.id }.toSet())
        m.openTransitionForSelection()
        assertEquals(0, m.transitionCutForSelection)
        m.transitionAtStart = false
        assertNull(m.transitionCutForSelection)
        m.setClipAnim(AnimPair(outAnim = MotionAnim.zoomOut))
        assertEquals(MotionAnim.zoomOut, m.project.stacks[0].anim.outAnim)
    }

}
