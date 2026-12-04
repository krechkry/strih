package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.openTransitionForSelection
import cz.krechler.bombocut.editor.setClipAnim
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.editor.transitionCutForSelection
import cz.krechler.bombocut.engine.ClipAlpha
import cz.krechler.bombocut.engine.ClipPlacement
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

    @Test fun alphaFollowsOpacityAndWayIn() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 2.0, opacity = 0.5, anim = AnimPair(inAnim = MotionAnim.fade, inDur = 1.0))
        assertEquals(0.0, ClipAlpha.at(c, 1.0, 1.0, null, 0.0, 0.0), 1e-9)       // starts from nothing
        assertEquals(0.5, ClipAlpha.at(c, 1.0, 2.5, null, 0.0, 0.0), 1e-9)       // then its own opacity
        val st = ClipStack(opacity = 0.5)
        assertEquals(0.25, ClipAlpha.at(c, 1.0, 2.5, st, 1.0, 2.0), 1e-9)
        assertNull(ClipAlpha.effect(Clip(mediaFile = "b.mp4", sourceDuration = 1.0), 0.0, null, 0.0, 0.0))
        assertTrue(ClipAlpha.effect(c, 0.0, null, 0.0, 0.0) != null)
    }

    @Test fun wayInMovesOnTheCanvas() {
        val v = ClipPlacement.animValues(Pose(dx = 0.1, dy = 0.2, scale = 2.0), 100, 200)
        assertEquals(2f, v[0], 1e-6f); assertEquals(0.2f, v[2], 1e-6f); assertEquals(-0.4f, v[5], 1e-6f)
    }
}
