package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.maxCutDuration
import cz.krechler.bombocut.editor.setCutDuration
import cz.krechler.bombocut.editor.setCutTransition
import cz.krechler.bombocut.editor.setCutStyle
import org.junit.Assert.assertTrue
import cz.krechler.bombocut.editor.transitionCutForSelection
import cz.krechler.bombocut.editor.openTransitionForSelection
import cz.krechler.bombocut.editor.transitionTileOn
import cz.krechler.bombocut.editor.quickTransition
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
        m.openTransitionForSelection()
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

class CutStyleTest {
    @org.junit.Test fun looksAndCurves() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 4.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a, b)), null)
        m.setCutStyle(0, cz.krechler.bombocut.model.CutStyleKind.glitch)
        val cut = m.project.clips[1].cut!!
        assertEquals(MotionAnim.fade, cut.kind)
        assertEquals(cz.krechler.bombocut.model.CutStyleKind.glitch, cut.style!!.kind)
        assertEquals(1, cz.krechler.bombocut.engine.CutStyles.windows(m.project).size)
        // a plain kind takes the look away
        m.setCutTransition(0, MotionAnim.zoomIn)
        assertEquals(null, m.project.clips[1].cut!!.style)
        // curves: the flash peaks at its peak, the shake is strongest at the cut, glitch chaos at the switch
        assertEquals(1.0, cz.krechler.bombocut.model.CutStyleCurve.flash(0.5, 0.5), 1e-6)
        assertEquals(1.0, cz.krechler.bombocut.model.CutStyleCurve.shake(0.5), 1e-9)
        assertEquals(0.0, cz.krechler.bombocut.model.CutStyleCurve.chaos(0.0), 1e-9)
        assertEquals(1.0, cz.krechler.bombocut.model.CutStyleCurve.chaos(0.5), 1e-9)
        val r = cz.krechler.bombocut.model.CutStyleCurve.rand(1, 3)
        assertEquals(r, cz.krechler.bombocut.model.CutStyleCurve.rand(1, 3), 0.0)
        assertTrue(r in 0.0..1.0)
    }
}

/** iOS 1.4 f80f1f9c: the Transition panel as a library (Length on top, Fine-tune on the looks, no Start / End). */
class TransitionLibraryTest {
    @Test fun libraryTilesAndSelection() {
        val clips = List(3) { Clip(mediaFile = "$it.mp4", sourceDuration = 4.0) }
        val m = EditorModel(Project(name = "t", clips = clips), null)
        val tiles = cz.krechler.bombocut.editor.transitionTiles
        // the plain kinds first, then every look, Flash Mask last
        assertEquals(MotionAnim.transitions.size + cz.krechler.bombocut.model.CutStyleKind.offered.size, tiles.size)
        assertEquals(cz.krechler.bombocut.model.CutStyleKind.subjectSlideRight, tiles.last())
        // a plain cut: None is on
        assertTrue(m.transitionTileOn(0, MotionAnim.none))
        m.setCutStyle(0, cz.krechler.bombocut.model.CutStyleKind.flashMask)
        assertTrue(m.transitionTileOn(0, cz.krechler.bombocut.model.CutStyleKind.flashMask))
        // the look is over a crossfade, but the Crossfade tile is not on
        assertTrue(!m.transitionTileOn(0, MotionAnim.fade))
        // the middle clip opens on the cut after it, the round button on a cut opens that cut (no Start / End switch)
        m.tapClip(m.project.clips[1].id)
        m.openTransitionForSelection()
        assertEquals(1, m.transitionCutForSelection)
        m.quickTransition(0)
        assertEquals(0, m.transitionCutForSelection)
    }
}
