package cz.krechler.bombocut

import cz.krechler.bombocut.engine.LookLut
import cz.krechler.bombocut.engine.LookMath
import cz.krechler.bombocut.model.Effects
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Adjust > Advanced is drawn: curves and HSL change the picture (iOS EffectsRenderer curves / hsl), not only the panel. */
class CurvesHslDrawnTest {
    private val gray = doubleArrayOf(0.5, 0.5, 0.5)

    @Test fun flatChangesNothing() {
        assertArrayEquals(gray, LookMath.color(gray, Effects()), 1e-9)
    }

    @Test fun aRaisedCurveBrightensTheMiddle() {
        // the middle point pulled up (x 0.5 -> y 0.75)
        val e = Effects(curve = listOf(0.0, 0.0, 0.5, 0.75, 1.0, 1.0))
        assertTrue(e.hasColor)
        val out = LookMath.color(gray, e)
        assertTrue(out[0] > 0.6)
        assertEquals(out[0], out[2], 1e-9)
        // black and white stay
        assertArrayEquals(doubleArrayOf(0.0, 0.0, 0.0), LookMath.color(doubleArrayOf(0.0, 0.0, 0.0), e), 1e-6)
        assertArrayEquals(doubleArrayOf(1.0, 1.0, 1.0), LookMath.color(doubleArrayOf(1.0, 1.0, 1.0), e), 1e-6)
        // and the preview and export draw it, through a table
        assertNotNull(LookLut.plan(e, null)!!.table)
    }

    @Test fun theRedCurveOnlyTouchesRed() {
        val e = Effects(curveR = listOf(0.0, 0.0, 0.5, 0.2, 1.0, 1.0))
        val out = LookMath.color(gray, e)
        assertTrue(out[0] < 0.4)
        assertEquals(0.5, out[1], 1e-6)
        assertEquals(0.5, out[2], 1e-6)
    }

    @Test fun hslMovesOnlyItsBand() {
        val sat = MutableList(8) { 0.0 }.also { it[0] = -1.0 }   // red: no saturation
        val e = Effects(hslSat = sat)
        val red = LookMath.color(doubleArrayOf(0.8, 0.1, 0.1), e)
        assertEquals(red[0], red[1], 0.02)                          // red goes gray
        val blue = LookMath.color(doubleArrayOf(0.1, 0.1, 0.8), e)
        assertArrayEquals(doubleArrayOf(0.1, 0.1, 0.8), blue, 1e-6) // blue stays
        assertArrayEquals(gray, LookMath.color(gray, e), 1e-9)      // grays have no hue
    }

    @Test fun hueTurnsByThirtyDegrees() {
        // a pure red turned one step (+1 = 30 degrees) becomes orange
        val out = LookMath.hsl(doubleArrayOf(1.0, 0.0, 0.0), List(8) { if (it == 0) 1.0 else 0.0 }, List(8) { 0.0 }, List(8) { 0.0 })
        assertArrayEquals(doubleArrayOf(1.0, 0.5, 0.0), out, 1e-9)
    }
}
