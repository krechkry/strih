package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.SnapGuide
import cz.krechler.bombocut.editor.ZoomFrames
import cz.krechler.bombocut.editor.canvasToSourceBox
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Dragging on the preview: AutoZoom's framings (iOS zoomWindow / zoomFraming / snapZoomMove) and a Track box. */
class PreviewToolsTest {
    @Test fun windowAndFramingAreInverse() {
        val t = ClipTransform(x = 0.1, y = -0.05, scale = 1.2)
        val f = AutoZoom.Framing(2.0, 0.07, 0.02)
        val r = ZoomFrames.window(f, t)
        assertEquals(0.5, r[2], 1e-9)
        val back = ZoomFrames.framing(r[0] + r[2] / 2, r[1] + r[3] / 2, 2.0, t)
        assertEquals(f.x, back.x, 1e-9)
        assertEquals(f.y, back.y, 1e-9)
        // no zoom: the whole canvas
        val whole = ZoomFrames.window(AutoZoom.Framing(), ClipTransform())
        assertEquals(0.0, whole[0], 1e-9); assertEquals(1.0, whole[2], 1e-9)
    }

    @Test fun movedFrameSnapsToTheEdgesAndMiddle() {
        val t = ClipTransform()
        // a half-size frame whose right edge is 1 % short of the canvas edge: it snaps to it
        val (f, g) = ZoomFrames.snapMove(AutoZoom.Framing(2.0, 0.24, 0.003), t, 0.02, 0.02)
        assertEquals(setOf(SnapGuide.right, SnapGuide.centerY), g)
        val r = ZoomFrames.window(f, t)
        assertEquals(1.0, r[0] + r[2], 1e-9)
        assertEquals(0.5, r[1] + r[3] / 2, 1e-9)
        // the corner dragged halfway to the edge from the middle: twice as close
        assertEquals(2.0, ZoomFrames.zoomFor(0.5, 0.5, 0.75, 0.75)!!, 1e-9)
        assertEquals(4.0, ZoomFrames.zoomFor(0.5, 0.5, 0.51, 0.51)!!, 1e-9)
    }

    /** Resized around its middle: the edge nearest to a canvas edge lands on it. */
    @Test fun sizedFrameSnapsToAnEdge() {
        val (z, g) = ZoomFrames.snapSize(1.95, 0.25, 0.5, 0.02, 0.02)
        assertEquals(2.0, z, 1e-9); assertEquals(setOf(SnapGuide.left), g)
        assertEquals(1.7 to emptySet<SnapGuide>(), ZoomFrames.snapSize(1.7, 0.4, 0.5, 0.02, 0.02))
    }

    @Test fun draggedBoxPicksThatPartOfTheSource() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 2.0, aspect = 9.0 / 16)
        val m = EditorModel(Project(name = "t", clips = listOf(c)), null)
        m.currentTime = 0.5
        val (_, box) = m.canvasToSourceBox(0.5, 0.5, listOf(0.2, 0.3, 0.6, 0.5))!!
        assertEquals(0.2, box[0], 1e-6); assertEquals(0.3, box[1], 1e-6)
        assertEquals(0.4, box[2], 1e-6); assertEquals(0.2, box[3], 1e-6)
        // a tap: the usual box around it
        val (_, tap) = m.canvasToSourceBox(0.5, 0.5)!!
        assertTrue(tap[3] > 0.14 && tap[3] < 0.16)
    }
}
