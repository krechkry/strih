package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.quickTransition
import cz.krechler.bombocut.editor.showCutButtons
import cz.krechler.bombocut.editor.transitionCutForSelection
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.CleanTap
import cz.krechler.bombocut.model.CutButton
import cz.krechler.bombocut.model.CutButtons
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

    // MARK: only a clean tap (Krystof, 1.5)

    @Test fun cleanTapOnly() {
        val t0 = 1_000_000L
        fun tap(after: Long = 100, moved: Float = 0f, touches: Int = 1, settled: Long? = null, busy: Boolean = false) =
            CleanTap.accepts(t0, t0 + after, moved, touches, settled, busy)
        assertTrue(tap())
        // held too long, moved (a scrub), two fingers (a pinch)
        assertFalse(tap(after = 600))
        assertFalse(tap(moved = 20f))
        // a real finger (1.5.2): rolls a few points and rests a moment, still a tap
        assertTrue(tap(after = 400, moved = 10f))
        assertFalse(tap(moved = 13f))
        assertFalse(tap(touches = 2))
        // the timeline is scrolling, flinging or zooming: the touch only stops it
        assertFalse(tap(busy = true))
        // right after the timeline moved: no; a moment later: yes
        assertFalse(tap(settled = t0 - 100))
        assertTrue(tap(settled = t0 - 1000))
        assertFalse(tap(settled = t0 + 50))
        assertTrue(tap(settled = t0 - 250))
    }

    // MARK: tap area (1.5.2)

    @Test fun tapAreaZoomedIn() {
        val r = CutButtons.reaches(listOf(100.0, 400.0, 900.0))
        assertEquals(30.0 to 30.0, r[1])
        assertEquals(30.0, r[0].first, 0.0); assertEquals(30.0, r[2].second, 0.0)
    }

    @Test fun tapAreasSplitBetweenNeighbours() {
        val xs = listOf(300.0, 0.0, 44.0, 100.0, 160.0)
        val spans = xs.zip(CutButtons.reaches(xs)).map { (x, r) -> x - r.first to x + r.second }.sortedBy { it.first }
        for (i in 1 until spans.size) assertTrue(spans[i - 1].second <= spans[i].first + 1e-9)
        assertEquals(19.0, CutButtons.reach(44.0), 0.0)
        assertEquals(20.0, CutButtons.reach(56.0), 0.0)
        assertEquals(10.0, CutButtons.reach(20.0), 0.0)
        assertEquals(30.0, CutButtons.reach(76.0), 0.0)
        assertEquals(30.0, CutButtons.reach(500.0), 0.0)
    }
}
