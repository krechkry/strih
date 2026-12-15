package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.quickTransition
import cz.krechler.bombocut.editor.showCutButtons
import cz.krechler.bombocut.editor.transitionCutForSelection
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.CutButton
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.cutButtonTime
import cz.krechler.bombocut.model.cutButtons
import cz.krechler.bombocut.model.withDefaultTransition
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The round transition buttons on the cuts of the main track (iOS Tests/CutButtonTests.swift, b661718d). */
class CutButtonTest {
    private fun project(d: List<Double>) = Project(name = "Cuts", clips = d.mapIndexed { i, s -> Clip(mediaFile = "c$i.mp4", sourceDuration = s) })
    private fun Project.cut(k: Int, t: CutTransition?) = copy(clips = clips.toMutableList().also { it[k] = it[k].copy(cut = t) })

    @Test fun oneButtonPerPairOfNeighbours() {
        assertEquals(emptyList<CutButton>(), project(emptyList()).cutButtons(50.0))
        assertEquals(emptyList<CutButton>(), project(listOf(3.0)).cutButtons(50.0))
        assertEquals(listOf(0, 1, 2), project(listOf(3.0, 3.0, 3.0, 3.0)).cutButtons(50.0).map { it.cut })
    }

    @Test fun greyWithoutTransitionWhiteWithOne() {
        val p = project(listOf(3.0, 3.0, 3.0)).cut(2, CutTransition(MotionAnim.slideLeft, 0.4))
        assertEquals(listOf(CutButton(0, false), CutButton(1, true)), p.cutButtons(50.0))
    }

    @Test fun addsDefaultCrossfadeOnlyOnPlainCut() {
        val p = project(listOf(3.0, 3.0)).withDefaultTransition(0, 0.7)!!
        assertEquals(MotionAnim.fade, p.clips[1].cut?.kind)
        assertEquals(0.7, p.clips[1].cut!!.duration, 0.0)
        assertNull(p.clips[0].cut)
        assertTrue(p.cutButtons(50.0)[0].hasTransition)
        assertNull(p.cut(1, CutTransition(MotionAnim.zoomIn, 0.3)).withDefaultTransition(0, 0.7))
        assertNull(p.withDefaultTransition(1, 0.7))
        assertNull(p.withDefaultTransition(-1, 0.7))
    }

    @Test fun narrowClipsGetNoButtons() {
        val p = project(listOf(3.0, 0.5, 3.0, 3.0))
        assertEquals(listOf(2), p.cutButtons(50.0).map { it.cut })
        assertEquals(listOf(0, 1, 2), p.cutButtons(200.0).map { it.cut })
        assertEquals(emptyList<Int>(), p.cutButtons(5.0).map { it.cut })
    }

    @Test fun closedStackIsOneClip() {
        val base = project(listOf(3.0, 3.0, 3.0, 3.0))
        val p = base.copy(stacks = listOf(ClipStack(clipIDs = listOf(base.clips[1].id, base.clips[2].id))))
        assertEquals(listOf(0, 2), p.cutButtons(50.0).map { it.cut })
        val open = p.copy(stacks = p.stacks.map { it.copy(open = true) })
        assertEquals(listOf(0, 1, 2), open.cutButtons(50.0).map { it.cut })
    }

    @Test fun theButtonSitsOnTheCutOrTheTransitionsMiddle() {
        val p = project(listOf(3.0, 3.0))
        assertEquals(3.0, p.cutButtonTime(0), 1e-9)
        // a crossfade with no footage past the ends: it overlaps the clips, the middle of the overlap
        val f = p.cut(1, CutTransition(MotionAnim.fade, 1.0))
        val s = f.cutShape(1)
        assertEquals(f.clipStarts[1] - s.head + (s.head + s.shrink + s.tail) / 2, f.cutButtonTime(0), 1e-9)
    }

    @Test fun aTapOpensItsPanelOnNone() {
        val m = EditorModel(project(listOf(3.0, 3.0, 3.0)), null)
        assertTrue(m.showCutButtons)
        m.quickTransition(1)
        // iOS 1.5 10: nothing is added until a transition is picked
        assertEquals(null, m.project.clips[2].cut)
        assertFalse(m.canUndo)
        // the Transition panel is on that cut: clip 2 picked at its start, no buttons while it is
        assertEquals(m.project.clips[2].id, m.selectedClipID)
        assertEquals(1, m.transitionCutForSelection)
        assertFalse(m.showCutButtons)
        // a white one only opens it (the transition stays as it is)
        m.selectedClipID = null
        m.transitionCount().let { before -> m.quickTransition(1); assertEquals(before, m.transitionCount()) }
    }

    private fun EditorModel.transitionCount(): Int = project.clips.count { it.cut != null }
}
