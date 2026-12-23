package cz.krechler.bombocut

import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Transitions on two rolls (CompositionBuilder.placeRolls): every clip sits where the timeline has it, handles widen
 * the blend window like iOS (the Stage draws the mix).
 */
class TransitionRollsTest {
    private fun clip(file: String, inP: Double, outP: Double, src: Double, cut: CutTransition? = null) =
        Clip(mediaFile = file, sourceDuration = src, inPoint = inP, outPoint = outP, cut = cut)

    @Test fun clipsKeepTheirTimelinePlaces() {
        val p = Project(name = "t", clips = listOf(
            clip("a.mp4", 0.0, 3.0, 3.0),
            clip("b.mp4", 0.5, 3.0, 3.0, CutTransition(MotionAnim.fade, 0.5, handles = false)),
            clip("c.mp4", 0.0, 2.0, 2.0),
            clip("d.mp4", 0.0, 2.0, 2.0, CutTransition(MotionAnim.slideLeft, 0.4, handles = false)),
        ))
        val placed = CompositionBuilder.placeRolls(p)
        val starts = p.clipStarts
        for (q in placed) assertEquals("clip ${q.k} start", starts[q.k], q.start, 1e-9)
        assertEquals(p.duration, placed.last().end, 1e-9)
        // a transition moves to the other roll; no transition: the chain starts again on A
        assertEquals(listOf(0, 1, 0, 1), placed.map { it.roll })
        // the sound crossfades over the window instead of the clip's own fades
        assertEquals(0.5, placed[1].fades.first, 1e-9)
        assertEquals(0.5, placed[0].fades.second, 1e-9)
    }

    @Test fun handlesWidenTheWindow() {
        // both clips have footage past their ends: the transition uses it, the clips don't move
        val p = Project(name = "t", clips = listOf(
            clip("a.mp4", 0.0, 3.0, 5.0),
            clip("b.mp4", 1.0, 4.0, 5.0, CutTransition(MotionAnim.fade, 0.6, handles = true)),
        ))
        val s = p.cutShape(1)
        assertTrue("handles used", s.head > 0 && s.tail > 0)
        val placed = CompositionBuilder.placeRolls(p)
        assertEquals(s.shrink + s.head + s.tail, placed[1].window, 1e-9)
        assertEquals(p.clipStarts[1] - s.head, placed[1].start, 1e-9)
        assertEquals(p.clips[0].duration + s.tail, placed[0].clip.duration, 1e-9)
        assertEquals(p.duration, placed.last().end, 1e-9)
    }

    @Test fun everyChainStartsOnTheFirstRoll() {
        // the second roll always begins with the filler (it has sound): a clip without sound at its start stopped the export
        val pop = CutTransition(MotionAnim.pop, 0.5, handles = false)
        val p = Project(name = "t", clips = listOf(clip("a.mp4", 0.0, 3.0, 3.0), clip("b.mp4", 0.0, 3.0, 3.0, pop), clip("c.mp4", 0.0, 3.0, 3.0), clip("d.mp4", 0.0, 3.0, 3.0, pop)))
        val placed = CompositionBuilder.placeRolls(p)
        assertEquals(listOf(0, 1, 0, 1), placed.map { it.roll })
        assertTrue(placed.filter { it.roll == 1 }.all { it.start > 0.1 })
    }
}
