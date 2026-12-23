// The Speed panel: a finger on its graph and its own undo (iOS SpeedSheet.swift handleDrag, record / undoSpeed).
package cz.krechler.bombocut

import cz.krechler.bombocut.editor.SpeedHistory
import cz.krechler.bombocut.editor.SpeedScale
import cz.krechler.bombocut.editor.SpeedSnap
import cz.krechler.bombocut.editor.SpeedTouch
import cz.krechler.bombocut.model.SpeedPoint
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class SpeedTouchTest {
    private val w = 300.0
    private val h = 190.0
    private fun y(v: Double) = SpeedScale.graphY(v) * h
    private val flat = listOf(SpeedPoint(0.0, 1.0), SpeedPoint(1.0, 1.0))

    @Test fun aTapOnTheLineAddsAPoint() {
        val t = SpeedTouch(flat, w, h, null)
        t.down(75.0, y(1.0) + 5); assertTrue(t.edits); assertTrue(t.tap())
        assertEquals(flat.size + 1, t.points.size); assertEquals(0.25, t.points[t.index].t, 1e-9); assertEquals(1.0, t.points[t.index].v, 1e-9)
        // right beside a point (3 % of the clip) none is added
        val again = SpeedTouch(listOf(SpeedPoint(0.0, 1.0), SpeedPoint(0.5, 15.0), SpeedPoint(1.0, 1.0)), w, h, null)
        again.down(150.0, y(15.0)); assertFalse(again.tap()); assertEquals(0.5, again.seek!!, 1e-9)
    }

    @Test fun aPointFollowsTheFinger() {
        val pts = listOf(SpeedPoint(0.0, 1.0), SpeedPoint(0.5, 1.0), SpeedPoint(1.0, 1.0))
        val t = SpeedTouch(pts, w, h, 0.6)
        t.down(152.0, y(1.0)); assertEquals(1, t.index)
        t.move(154.0, y(1.0)); assertFalse("a little shake is no move", t.moved)
        t.move(120.0, y(4.0)); assertEquals(0.4, t.points[1].t, 1e-9); assertEquals(4.0, t.points[1].v, 0.01); assertEquals(0.4, t.seek!!, 1e-9)
        // near where the playhead was, and near 1x: it snaps
        t.move(175.0, y(1.05)); assertTrue(t.onHead); assertTrue(t.at1x); assertEquals(0.6, t.points[1].t, 1e-9); assertEquals(1.0, t.points[1].v, 1e-9)
        // never past its neighbours
        t.move(400.0, y(1.0)); assertEquals(0.98, t.points[1].t, 1e-9)
        // the ends stay at the ends
        val e = SpeedTouch(pts, w, h, null); e.down(3.0, y(1.0)); e.move(90.0, y(2.0))
        assertEquals(0.0, e.points[0].t, 1e-9); assertEquals(2.0, e.points[0].v, 0.01); assertEquals(0.0, e.seek!!, 1e-9)
    }

    @Test fun draggingTheLineCarriesANewPoint() {
        val t = SpeedTouch(flat, w, h, null)
        t.down(75.0, y(1.0)); t.move(75.0, y(3.0))
        assertEquals(flat.size + 1, t.points.size); assertEquals(3.0, t.points[t.index].v, 0.01); assertEquals(0.25, t.points[t.index].t, 1e-9)
    }

    @Test fun besideTheCurveItScrubs() {
        val t = SpeedTouch(flat, w, h, null)
        t.down(75.0, h - 5); assertFalse(t.edits)
        t.move(150.0, h - 5); assertEquals(0.5, t.seek!!, 1e-9); assertEquals(flat, t.points)
        t.move(500.0, h - 5); assertEquals(1.0, t.seek!!, 1e-9)
    }

    @Test fun addingAtThePlayhead() {
        val (pts, k) = SpeedTouch.addAt(flat, 0.3)!!
        assertEquals(0.3, pts[k].t, 1e-9); assertEquals(flat.size + 1, pts.size)
        assertEquals("already one there: it is picked", pts to k, SpeedTouch.addAt(pts, 0.31))
        assertNull(SpeedTouch.addAt(flat, 0.005)); assertNull(SpeedTouch.addAt(flat, null))
    }

    @Test fun itsOwnUndo() {
        val a = SpeedSnap(0, 1.0, flat); val b = a.copy(speed = 2.0); val c = b.copy(tab = 1)
        val past = SpeedHistory(a)
        assertFalse(past.canUndo); past.record(a); assertFalse(past.canUndo)
        past.record(b); past.record(c)
        assertEquals(b, past.undo()); assertEquals(a, past.undo()); assertNull(past.undo())
        assertEquals(b, past.redo()); past.record(a); assertFalse(past.canRedo); assertEquals(b, past.undo())
    }
}
