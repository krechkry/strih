package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.LaneDrag
import cz.krechler.bombocut.editor.Tick
import cz.krechler.bombocut.editor.copyClipAsOverlay
import cz.krechler.bombocut.editor.dragOverlay
import cz.krechler.bombocut.editor.snapEdge
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.TimelineSnap
import cz.krechler.bombocut.model.TimelineSnap.Target
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID
import kotlin.math.ceil
import kotlin.math.floor

/** Layers snap exactly onto clip edges (iOS Tests/TimelineSnapTests.swift, 1.5.2 36): a layer starting on a cut shows on
 *  every frame of the clip after it, at any frame rate. */
class TimelineSnapTest {
    /** `n` frames at `fps`, added up one frame at a time (the way clip lengths add up into a cut's time). */
    private fun cut(n: Int, fps: Double): Double { var t = 0.0; repeat(n) { t += 1 / fps }; return t }

    private fun frames(fps: Double, from: Double, to: Double): List<Double> =
        (floor(from * fps).toInt()..ceil(to * fps).toInt()).map { it / fps }

    private val rates = listOf(24.0, 25.0, 30.0, 60.0)

    @Test fun snappedStartIsTheCut() {
        for (fps in rates) {
            val c = cut(93, fps)
            val edges = listOf(0.0, c, c + 4)
            assertEquals(c, TimelineSnap.place(c + 1e-12, 2.0, edges), 0.0)
            assertEquals(c, TimelineSnap.place(c - 0.0015, 2.0, edges), 0.0)
            // moved by its end onto the cut: the end stays exactly on it
            assertEquals(c, TimelineSnap.place(c - 1, 1.0, edges) + 1, 1e-12)
            // a head trim (the end stays on the cut): the start goes to a whole frame
            assertEquals(floor((c - 1.234) * 30 + 1e-6) / 30, TimelineSnap.place(c - 1.234, null, edges), 0.0)
        }
    }

    @Test fun noFrameWithoutTheLayerAfterTheCut() {
        for (footage in rates) {
            val c = cut(93, footage)
            val start = TimelineSnap.place(c, 2.0, listOf(0.0, c))
            for (render in rates) for (f in frames(render, c - 0.2, c + 0.2))
                assertEquals("$footage $render $f", TimelineSnap.ticks(f) >= TimelineSnap.ticks(c), TimelineSnap.covers(f, start, start + 2))
        }
    }

    @Test fun oldRoundingLostAFrame() {
        val c = 93.0 / 25
        val old = ceil(c * 30 - 1e-6) / 30
        assertTrue(old > c)
        assertFalse(TimelineSnap.covers(c, old, old + 2))
        assertTrue(TimelineSnap.covers(c, TimelineSnap.place(c, 2.0, listOf(c)), c + 2))
    }

    @Test fun coversDespiteAddedUpSeconds() {
        val start = cut(93, 25.0)
        assertTrue(TimelineSnap.covers(93.0 / 25, start, start + 1))
        assertFalse(TimelineSnap.covers(93.0 / 25, 0.0, start))
    }

    @Test fun edgesAfterASpeedChange() {
        val p = Project(name = "speed", clips = listOf(
            Clip(mediaFile = "a", sourceDuration = 10.0, outPoint = 4.03, speed = 1.5),
            Clip(mediaFile = "b", sourceDuration = 10.0, inPoint = 0.37, outPoint = 5.0, speed = 0.7),
            Clip(mediaFile = "c", sourceDuration = 3.0)))
        val edges = TimelineSnap.clipEdges(p.clipStarts, p.clips.map { it.duration })
        for (k in 1 until p.clips.size) {
            val c = p.clipStarts[k]
            assertNotEquals(c, Math.round(c * 30) / 30.0, 1e-6)
            val s = TimelineSnap.place(c + 1e-9, 1.0, edges)
            assertEquals(c, s, 0.0)
            for (render in rates) for (f in frames(render, c - 0.1, c + 0.1))
                assertEquals(TimelineSnap.ticks(f) >= TimelineSnap.ticks(c), TimelineSnap.covers(f, s, s + 1))
        }
    }

    @Test fun playheadOnACutIsTheCut() {
        val c = 93.0 / 25
        val head = ceil(c * 30 - 1e-6) / 30
        val e = listOf(0.0, c, 8.0)
        assertEquals(c, TimelineSnap.playhead(head, e), 0.0)
        assertEquals(head + 1.0 / 30, TimelineSnap.playhead(head + 1.0 / 30, e), 0.0)
        assertEquals(2.0, TimelineSnap.playhead(2.0, e), 0.0)
    }

    @Test fun clipEdgesHoldHarder() {
        val px = 2000.0
        val reach = TimelineSnap.reachPoints / px; val far = TimelineSnap.clipReachPoints / px
        val t = listOf(Target(3.72, true), Target(3.80, false))
        assertEquals(3.72, TimelineSnap.nearest(3.72 + 14 / px, t, reach, far)!!.t, 0.0)
        assertNull(TimelineSnap.nearest(3.72 + 20 / px, t, reach, far))
        assertNull(TimelineSnap.nearest(3.80 + 14 / px, t, reach, far))
        // equally far: the clip edge wins
        assertEquals(3.72, TimelineSnap.nearest(3.72 + 5 / px, listOf(Target(3.72, true), Target(3.72 + 10 / px, false)), reach, far)!!.t, 0.0)
    }

    @Test fun moveSnapsEitherEndExactly() {
        val t = listOf(Target(3.72, true), Target(11.92, true))
        assertEquals(3.72, TimelineSnap.move(3.7205, 2.0, t, 0.005, 0.01)!!.start, 0.0)
        val e = TimelineSnap.move(9.9195, 2.0, t, 0.005, 0.01)!!
        assertEquals(9.92, e.start, 1e-12)
        assertEquals(11.92, e.at.t, 0.0)
        assertNull(TimelineSnap.move(5.0, 2.0, t, 0.005, 0.01))
    }

    // In the editor: three clips whose cuts are off the 30 fps grid, a text over the second one.
    private fun model(): Pair<EditorModel, UUID> {
        val clips = listOf(Clip(mediaFile = "a", sourceDuration = 4.0, outPoint = 93.0 / 25), Clip(mediaFile = "b", sourceDuration = 4.0, speed = 1.5),
                           Clip(mediaFile = "c", sourceDuration = 4.0))
        val p = Project(name = "Snap", clips = clips)
        val text = Overlay(kind = OverlayKind.Text("Hi"), start = p.clipStarts[1] + 0.5, duration = 1.0)
        return EditorModel(p.copy(overlays = listOf(text)).normalizeOverlays(), null) to text.id
    }

    private fun EditorModel.drag(id: UUID, mode: LaneDrag, dt: Double, reach: Double = 0.0) {
        laneDragBegan(); dragOverlay(id, mode, dt, reach); laneDragEnded()
    }

    @Test fun layerMovedOntoACutStaysOnIt() {
        val (m, id) = model()
        for (k in 1..2) {
            val c = m.project.clipStarts[k]
            m.drag(id, LaneDrag.move, c + 0.004 - m.project.overlays[0].start, 0.01)
            assertEquals(c, m.project.overlays[0].start, 0.0)
            m.drag(id, LaneDrag.move, c + 0.004 - m.project.overlays[0].end, 0.01)
            assertEquals(c, m.project.overlays[0].end, 1e-9)
        }
    }

    @Test fun headAndTailTrimOntoACut() {
        val (m, id) = model()
        val c1 = m.project.clipStarts[1]; val c2 = m.project.clipStarts[2]
        val end = m.project.overlays[0].end
        m.drag(id, LaneDrag.head, c1 - m.project.overlays[0].start + 0.003, 0.01)
        assertEquals(c1, m.project.overlays[0].start, 0.0)
        assertEquals(end, m.project.overlays[0].end, 1e-9)
        m.drag(id, LaneDrag.tail, c2 - end - 0.003, 0.01)
        assertEquals(c1, m.project.overlays[0].start, 0.0)
        assertEquals(c2, m.project.overlays[0].end, 1e-9)
        assertFalse(TimelineSnap.covers(c2, c1, m.project.overlays[0].end))
    }

    @Test fun edgeHoldsOnTheCutWhenZoomedIn() {
        val (m, id) = model()
        val px = 2000.0; val reach = 10 / px
        val c = m.project.clipStarts[1]
        val ticks = mutableListOf<Tick>(); m.tick = { ticks += it }
        m.laneDragBegan()
        assertEquals(c, m.snapEdge(c - 14 / px, id, m.project, reach), 0.0)
        assertEquals(c, m.snapTime!!, 0.0)
        assertEquals(c, m.snapEdge(c + 14 / px, id, m.project, reach), 0.0)
        assertEquals(listOf(Tick.light), ticks)   // one firm tick, staying on it gives no more
        assertEquals(c - 30 / px, m.snapEdge(c - 30 / px, id, m.project, reach), 0.0)
        assertNull(m.snapTime)
        m.laneDragEnded()
        // the playhead resting on the first frame after the cut: snapping to it puts the layer on the cut
        m.currentTime = ceil(c * 30 - 1e-6) / 30
        m.laneDragBegan()
        assertEquals(c, m.snapEdge(m.currentTime + 3 / px, id, m.project, reach), 0.0)
        m.laneDragEnded()
    }

    @Test fun copyAsOverlayStartsOnTheClip() {
        val (m, _) = model()
        m.selectedClipID = m.project.clips[1].id
        m.copyClipAsOverlay()
        val copy = m.project.overlays.first { it.kind.isVideo }
        assertEquals(m.project.clipStarts[1], copy.start, 0.0)
        assertEquals(m.project.clipStarts[2], copy.end, 1e-9)
    }

    @Test fun aClipSwipedUpLandsOnTheClipAgain() {
        val (m, _) = model()
        val c = m.project.clips[1]
        m.selectedClipID = c.id
        assertTrue(m.liftBegin(c.id))
        m.liftMove(0.004, 0.01)
        m.liftEnd(true)
        assertEquals(m.project.clipStarts[1], m.project.overlays.first { it.kind.isVideo }.start, 0.0)
    }
}
