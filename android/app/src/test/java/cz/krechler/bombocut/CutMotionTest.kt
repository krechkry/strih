package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.applyCutToAll
import cz.krechler.bombocut.editor.setCutMotion
import cz.krechler.bombocut.editor.setCutStyle
import cz.krechler.bombocut.editor.setCutTransition
import cz.krechler.bombocut.engine.CutStyles
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** iOS TRANS-00 (snappiness, motion blur, Same on every cut) and the iOS 25 transitions on Android. */
class CutMotionTest {
    private fun model(n: Int = 3) = EditorModel(Project(name = "t", clips = (0 until n).map { Clip(mediaFile = "$it.mp4", sourceDuration = 4.0) }), null)

    @Test fun snappyMovesLikeTheIPhone() {
        val soft = CutTransition(kind = MotionAnim.slideLeft, snap = 0.0)
        val snappy = CutTransition(kind = MotionAnim.slideLeft, snap = 1.0)
        // both start and land in place, the snappy one moves less at the start and more in the middle
        assertEquals(1.0, soft.poses(0.0, 1.0).second.dx, 1e-9)
        assertEquals(0.0, snappy.poses(1.0, 1.0).second.dx, 1e-6)
        assertTrue(snappy.poses(0.2, 1.0).second.dx > soft.poses(0.2, 1.0).second.dx)
        assertEquals(0.5, snappy.poses(0.5, 1.0).second.dx, 1e-6)
        // symmetric bezier: same as iOS CutTransition.snappy
        assertEquals(1 - CutTransition.snappy(0.3, 0.65), CutTransition(kind = MotionAnim.slideLeft).poses(0.3, 1.0).second.dx, 1e-12)
    }

    @Test fun fineTuneAndSameOnEveryCut() {
        val m = model()
        m.setCutTransition(0, MotionAnim.zoomIn)
        m.setCutMotion(0, snap = 0.2)
        m.setCutMotion(0, shutter = 90.0)
        val c = m.project.clips[1].cut!!
        assertEquals(0.2, c.snapAmount, 1e-9)
        assertEquals(90.0, c.shutterAngle, 1e-9)
        assertTrue(c.moves)
        m.applyCutToAll(0)
        assertEquals(c, m.project.clips[2].cut)
        // the blur follows the shutter: none at 0 degrees
        assertEquals(1, CutStyles.moves(m.project).size.coerceAtMost(1))
        m.setCutMotion(0, shutter = 0.0)
        val (bx, by, bz) = CutStyles.blurOf(m.project.clips[1].cut!!, 0.25, 0.5)
        assertEquals(0.0, abs(bx) + abs(by) + abs(bz), 1e-12)
    }

    @Test fun invertedFrameSwitchesAtItsNegative() {
        val m = model(2)
        m.setCutStyle(0, CutStyleKind.invertFrame)
        val c = m.project.clips[1].cut!!
        val (ws, _) = c.style!!.invertSettings.window(c.duration)
        assertEquals(0.0, c.poses(ws - 0.01, c.duration).second.opacity, 1e-9)
        assertEquals(1.0, c.poses(ws + 0.01, c.duration).second.opacity, 1e-9)
    }

    @Test fun subjectSlideComesInFromItsEdge() {
        val m = model(2)
        m.setCutStyle(0, CutStyleKind.subjectSlide)
        val c = m.project.clips[1].cut!!
        val start = c.poses(0.0, c.duration).second
        assertEquals(1.0, start.dx, 1e-9)    // from the right, a whole canvas away
        assertEquals(0.0, c.poses(c.duration, c.duration).second.dx, 1e-6)
        assertTrue(abs(c.motion(c.duration * 0.3, c.duration).first) > 0.1)
    }
}
