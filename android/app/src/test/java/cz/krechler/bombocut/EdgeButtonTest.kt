package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.quickEdgeTransition
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.EdgeButton
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.edgeButtons
import org.junit.Assert.assertEquals
import org.junit.Test

/** iOS 19 (CutButtonTests): half buttons on the video's ends, a fade from / to black. */
class EdgeButtonTest {
    private fun project() = Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 4.0), Clip(mediaFile = "b.mp4", sourceDuration = 4.0)))

    @Test fun twoHalvesUnlessTooNarrow() {
        assertEquals(listOf(EdgeButton(true, false), EdgeButton(false, false)), project().edgeButtons(50.0))
        assertEquals(emptyList<EdgeButton>(), project().edgeButtons(5.0))
    }

    @Test fun tapPutsAFadeAndOpensThatEdge() {
        val m = EditorModel(project(), null)
        m.quickEdgeTransition(start = false)
        assertEquals(MotionAnim.fade, m.project.clips[1].anim.outAnim)
        assertEquals(MotionAnim.none, m.project.clips[0].anim.inAnim)
        assertEquals(m.project.clips[1].id, m.selectedClipID)
        assertEquals(false, m.transitionEdge)
        assertEquals(EdgeButton(false, true), m.project.edgeButtons(50.0).last())
        // a second tap keeps what is there
        m.quickEdgeTransition(start = false)
        assertEquals(MotionAnim.fade, m.project.clips[1].anim.outAnim)
        m.undo()
        assertEquals(MotionAnim.none, m.project.clips[1].anim.outAnim)
    }
}
