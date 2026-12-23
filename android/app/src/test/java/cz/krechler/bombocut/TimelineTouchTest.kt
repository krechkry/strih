package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EdgeScroll
import cz.krechler.bombocut.editor.EditorKey
import cz.krechler.bombocut.editor.EditorKeys
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.Hit
import cz.krechler.bombocut.editor.Lane
import cz.krechler.bombocut.editor.LaneLayout
import cz.krechler.bombocut.editor.LaneTops
import cz.krechler.bombocut.editor.PaintPick
import cz.krechler.bombocut.editor.Picked
import cz.krechler.bombocut.editor.TimelineMap
import cz.krechler.bombocut.editor.TimelinePlaces
import cz.krechler.bombocut.editor.canRoll
import cz.krechler.bombocut.editor.cutFrom
import cz.krechler.bombocut.editor.finishSlip
import cz.krechler.bombocut.editor.hundredths
import cz.krechler.bombocut.editor.pickAll
import cz.krechler.bombocut.editor.pickedIDs
import cz.krechler.bombocut.editor.reorderBlock
import cz.krechler.bombocut.editor.reorderEnded
import cz.krechler.bombocut.editor.ClipMove
import cz.krechler.bombocut.editor.reorderTarget
import cz.krechler.bombocut.editor.reordered
import cz.krechler.bombocut.editor.rollBegan
import cz.krechler.bombocut.editor.rollChanged
import cz.krechler.bombocut.editor.rollEnded
import cz.krechler.bombocut.editor.rulerLabel
import cz.krechler.bombocut.editor.rulerStep
import cz.krechler.bombocut.editor.setPicked
import cz.krechler.bombocut.editor.slipDrag
import cz.krechler.bombocut.editor.startSlip
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.QuickAction
import cz.krechler.bombocut.model.trimLengthRange
import cz.krechler.bombocut.model.trimmedTo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What a finger on the timeline hits, and what the holds do (iOS TimelineView). */
class TimelineTouchTest {
    private val clips = (0 until 4).map { Clip(mediaFile = "c$it.mp4", sourceDuration = 10.0, inPoint = 2.0, outPoint = 6.0) }
    private val text = Overlay(kind = OverlayKind.Text("hi"), start = 1.0, duration = 2.0)
    private val p = Project(name = "t", clips = clips, overlays = listOf(text))
    private val tops = LaneTops(20f, 40f, 80f, 150f)
    private fun map(p: Project = this.p) = TimelineMap(p, TimelinePlaces(p), p.overlayRows(), LaneLayout.soundRows(p.audio), tops)
    private val mid = 80f + LaneLayout.strip.value / 2

    @Test fun whatIsUnderTheFinger() {
        val m = map()
        val px = 50f
        assertEquals(clips[1].id, (m.hit(5.0, mid, px, Picked()) as Hit.OnClip).id)
        assertEquals(Hit.OnLayer(text.id, 0), m.hit(1.5, 45f, px, Picked()))
        assertEquals(Hit.Nothing, m.hit(8.0, 45f, px, Picked()))
        assertEquals(Hit.Nothing, m.hit(-1.0, mid, px, Picked()))
        // a cut's round button: 30 to each side, only while nothing is picked
        assertEquals(Hit.Cut(0), m.hit(4.0 + 25 / px, mid, px, Picked(cutButtons = true)))
        assertEquals(1, (m.hit(4.0 + 25 / px, mid, px, Picked()) as Hit.OnClip).index)
        assertEquals(Hit.End(true), m.hit(0.1, mid, px, Picked(cutButtons = true)))
        // the picked clip's handles sit outside it
        assertEquals(Hit.Edge(Lane.clip, clips[1].id, true), m.hit(4.0 - 20 / px, mid, px, Picked(clip = clips[1].id)))
        assertEquals(Hit.Edge(Lane.clip, clips[1].id, false), m.hit(8.0 + 20 / px, mid, px, Picked(clip = clips[1].id)))
        assertEquals(clips[1].id, (m.hit(6.0, mid, px, Picked(clip = clips[1].id)) as Hit.OnClip).id)
        assertEquals(Hit.Edge(Lane.layer, text.id, false), m.hit(3.0 + 8 / px, 45f, px, Picked(layer = text.id)))
    }

    @Test fun aClosedStacksOuterEnds() {
        val st = ClipStack(clipIDs = listOf(clips[1].id, clips[2].id))
        val q = p.copy(stacks = listOf(st))
        val m = map(q)
        assertEquals(Hit.Edge(Lane.clip, clips[1].id, true), m.hit(4.0 - 0.2, mid, 50f, Picked(stack = st.id)))
        assertEquals(Hit.Edge(Lane.clip, clips[2].id, false), m.hit(12.0 + 0.2, mid, 50f, Picked(stack = st.id)))
        // its lock hangs in the last clip's top corner
        assertEquals(Hit.Lock(st.id), m.hit(12.0 - 0.3, 85f, 50f, Picked()))
    }

    @Test fun aHeldClipLandsBeforeOrAfterAClosedStackNeverInside() {
        val st = ClipStack(clipIDs = listOf(clips[1].id, clips[2].id))
        val q = p.copy(stacks = listOf(st))
        assertEquals(listOf(clips[1].id, clips[2].id), q.reorderBlock(clips[2].id))
        assertEquals(listOf(clips[0].id), q.reorderBlock(clips[0].id))
        // wherever it is held, only the Stack's two sides
        val ways = (0..160).map { q.reordered(listOf(clips[0].id), q.reorderTarget(listOf(clips[0].id), it / 10.0)).map { c -> c.mediaFile } }.toSet()
        assertEquals(setOf(listOf("c0.mp4", "c1.mp4", "c2.mp4", "c3.mp4"), listOf("c1.mp4", "c2.mp4", "c0.mp4", "c3.mp4"), listOf("c1.mp4", "c2.mp4", "c3.mp4", "c0.mp4")), ways)
        // the whole Stack to the end
        val m = EditorModel(q, null)
        val to = q.reorderTarget(q.reorderBlock(clips[1].id), 11.0)
        m.reorderEnded(q.reorderBlock(clips[1].id), clips[1].id, 1, to)
        assertEquals(listOf("c0.mp4", "c3.mp4", "c1.mp4", "c2.mp4"), m.project.clips.map { it.mediaFile })
        assertEquals(st.id, m.selectedStackID)
        assertEquals(8.0, m.currentTime, 1e-9)
        m.undo()
        assertEquals(clips.map { it.id }, m.project.clips.map { it.id })
    }

    /** Where the first, second or third of clips this wide lands after moving by `dx` (iOS TimelineMovesTests). */
    private fun slot(widths: List<Double>, held: Int, dx: Double) =
        ClipMove.slot(widths.take(held).sum() + dx, widths.filterIndexed { k, _ -> k != held }.map { 1 to it })

    @Test fun aHeldClipSwapsAtTheNeighboursMiddle() {
        for (widths in listOf(listOf(100.0, 100.0, 100.0), listOf(300.0, 40.0, 100.0), listOf(40.0, 300.0, 40.0))) for (k in 0..2) {
            // held still or trembling: it stays
            for (dx in listOf(-3.0, 0.0, 3.0)) assertEquals("$widths $k $dx", k, slot(widths, k, dx))
            if (k < 2) {
                assertEquals(k, slot(widths, k, widths[k + 1] / 2 - 1))
                assertEquals(k + 1, slot(widths, k, widths[k + 1] / 2 + 1))
            }
            if (k > 0) {
                assertEquals(k, slot(widths, k, -widths[k - 1] / 2 + 1))
                assertEquals(k - 1, slot(widths, k, -widths[k - 1] / 2 - 1))
            }
        }
        // a closed Stack of two is passed as one
        val units = listOf(2 to 200.0, 1 to 100.0)
        assertEquals(listOf(0, 2, 3), listOf(90.0, 110.0, 260.0).map { ClipMove.slot(it, units) })
    }

    @Test fun rollingMovesTheCutOnly() {
        val m = EditorModel(p, null)
        assertTrue(m.canRoll(clips[1].id, true))
        assertFalse(m.canRoll(clips[0].id, true))
        assertTrue(m.rollBegan(clips[1].id, true))
        m.rollChanged(1.5)
        assertEquals(16.0, m.project.duration, 1e-6)
        assertEquals(7.5, m.project.clips[0].outPoint, 1e-6)
        assertEquals(3.5, m.project.clips[1].inPoint, 1e-6)
        // no further than the footage goes
        m.rollChanged(100.0)
        assertTrue(m.roll!!.atLimit)
        assertTrue(m.project.clips[0].outPoint <= 10.0 + 1e-6)
        m.rollEnded()
        m.undo()
        assertEquals(p.clips, m.project.clips)
    }

    @Test fun preciseLengths() {
        val o = clips[0]
        assertEquals(3.0, o.trimmedTo(3.0, false).duration, 1e-4)
        assertEquals(2.0, o.trimmedTo(3.0, false).inPoint, 1e-9)
        assertEquals(6.0, o.trimmedTo(3.0, true).outPoint, 1e-9)
        assertEquals(8.0, o.trimLengthRange(false).endInclusive, 1e-4)
        assertEquals(6.0, o.trimLengthRange(true).endInclusive, 1e-4)
        assertEquals(10..800, hundredths(0.1, 8.0))
        val fast = o.copy(speed = 2.0).trimmedTo(1.5, false)
        assertEquals(3.0, fast.outPoint - fast.inPoint, 1e-3)
    }

    @Test fun slippingKeepsTheLengthAndStopsAtTheFootage() {
        val m = EditorModel(p, null)
        m.selectedClipID = clips[1].id
        assertTrue(m.startSlip())
        m.slipDrag(-1.0, false)            // left brings later footage in
        assertEquals(3.0, m.project.clips[1].inPoint, 1e-9); assertEquals(7.0, m.project.clips[1].outPoint, 1e-9)
        m.slipDrag(5.0, true)
        assertEquals(0.0, m.project.clips[1].inPoint, 1e-9); assertTrue(m.slip!!.atLimit)
        m.finishSlip(apply = false)
        assertEquals(p.normalizeOverlays(), m.project); assertFalse(m.canUndo)
        m.startSlip(); m.slipDrag(-1.0, true); m.finishSlip(apply = true)
        assertEquals(3.0, m.project.clips[1].inPoint, 1e-9)
        m.undo(); assertEquals(2.0, m.project.clips[1].inPoint, 1e-9)
        // a clip that plays all of its file has nothing to slide
        val full = EditorModel(Project(name = "f", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 4.0))), null)
        full.selectedClipID = full.project.clips[0].id
        assertFalse(full.startSlip())
    }

    @Test fun paintingPicksWhatTheFingerPasses() {
        val ids = clips.map { it.id }
        val down = PaintPick.across(ids, emptySet(), 1) { true }!!
        assertEquals(setOf(ids[1], ids[2], ids[3]), down.upTo(3))
        assertEquals(setOf(ids[1]), down.upTo(1))                 // back again: they let go
        // starting on a picked one takes away
        val away = PaintPick.across(ids, ids.toSet(), 0) { true }!!
        assertEquals(setOf(ids[2], ids[3]), away.upTo(1))
        // a hold only adds
        assertEquals(ids.toSet(), PaintPick.held(ids, setOf(ids[0]), 0) { true }.upTo(3))
        val m = EditorModel(p, null)
        m.stackPick = emptySet()
        m.setPicked(setOf(ids[0], ids[1]))
        assertEquals(setOf(ids[0], ids[1]), m.pickedIDs)
        m.pickAll()
        assertTrue(m.pickedIDs.containsAll(ids))
    }

    @Test fun nearTheEdgeTheStripSlides() {
        assertEquals(0f, EdgeScroll.push(200f, 400f), 0f)
        assertTrue(EdgeScroll.push(10f, 400f) < EdgeScroll.push(40f, 400f))
        assertEquals(1f, EdgeScroll.push(400f, 400f), 1e-6f)
    }

    @Test fun anEdgeHeldNearTheSideDoesNotRunAway() {
        assertTrue(EdgeScroll.heads(200f, 200f, 400f))
        // grabbed near the side: standing still or going to the middle doesn't push, heading out does
        assertFalse(EdgeScroll.heads(380f, 380f, 400f))
        assertFalse(EdgeScroll.heads(380f, 370f, 400f))
        assertTrue(EdgeScroll.heads(380f, 385f, 400f))
        assertTrue(EdgeScroll.heads(399f, 399f, 400f))
        assertFalse(EdgeScroll.heads(20f, 25f, 400f))
        assertTrue(EdgeScroll.heads(20f, 15f, 400f))
    }

    @Test fun rulerSteps() {
        assertEquals(1.0, rulerStep(70f), 0.0)
        assertEquals(0.1, rulerStep(800f), 0.0)
        assertEquals(600.0, rulerStep(0.1f), 0.0)
        assertEquals("0.3", rulerLabel(0.3, 0.1)); assertEquals("5s", rulerLabel(5.0, 1.0)); assertEquals("1:05", rulerLabel(65.0, 5.0))
    }

    @Test fun theFirstKeyAfterATouchCounts() {
        val left = android.view.KeyEvent.KEYCODE_DPAD_LEFT
        assertTrue(EditorKeys.swallowed(left, 1000, 0, 1004))
        // its press came, or the touch mode ended before this key, or never
        assertFalse(EditorKeys.swallowed(left, 1000, left, 1004))
        assertFalse(EditorKeys.swallowed(left, 1000, 0, 900))
        assertFalse(EditorKeys.swallowed(left, 1000, 0, null))
    }

    @Test fun keysAndCuts() {
        assertEquals(EditorKey.Redo, EditorKey.of(android.view.KeyEvent.KEYCODE_Z, true, true))
        assertEquals(EditorKey.Undo, EditorKey.of(android.view.KeyEvent.KEYCODE_Z, true, false))
        assertNull(EditorKey.of(android.view.KeyEvent.KEYCODE_Z, false, false))
        assertEquals(EditorKey.Fullscreen, EditorKey.of(android.view.KeyEvent.KEYCODE_F, false, false))
        assertNull(EditorKey.of(android.view.KeyEvent.KEYCODE_F, true, false))
        assertEquals(EditorKey.Second(-1), EditorKey.of(android.view.KeyEvent.KEYCODE_DPAD_LEFT, false, true))
        assertEquals(4.0, cutFrom(p, 5.0, -1, 15.9)!!, 1e-9)
        assertEquals(8.0, cutFrom(p, 4.0, 1, 15.9)!!, 1e-9)
        assertEquals(15.9, cutFrom(p, 13.0, 1, 15.9)!!, 1e-9)
        assertNull(cutFrom(p, 15.9, 1, 15.9))
    }

    @Test fun quickMenuSpots() {
        val s = QuickAction.standard
        assertEquals(5, s.size)
        // onto a taken spot: a new tool replaces it, one from the menu swaps
        assertEquals(QuickAction.split, QuickAction.placed(s, QuickAction.split, 1)!![1])
        assertEquals(listOf(s[2], s[1], s[0], s[3], s[4]), QuickAction.placed(s, s[0], 2))
        // onto an empty one: the end
        assertEquals(listOf(s[1], s[2], s[0]), QuickAction.placed(s.take(3), s[0], 4))
        assertEquals(s.take(3) + QuickAction.mask, QuickAction.placed(s.take(3), QuickAction.mask, 4))
        assertNull(QuickAction.placed(s, QuickAction.mask, 5))
    }
}
