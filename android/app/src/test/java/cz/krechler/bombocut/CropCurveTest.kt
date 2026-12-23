package cz.krechler.bombocut

import cz.krechler.bombocut.model.CropCurve
import cz.krechler.bombocut.model.CropPoint
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Crop: a drawn curve (iOS CropCurve and its mask). */
class CropCurveTest {
    private val square = listOf(CropPoint(0.25, 0.25), CropPoint(0.75, 0.25), CropPoint(0.75, 0.75), CropPoint(0.25, 0.75))

    @Test fun maskKeepsTheInside() {
        val m = CropCurve.mask(square, 0.0, false, 100, 100)
        assertEquals(1f, m[50 * 100 + 50])
        assertEquals(0f, m[5 * 100 + 5])
        // the smooth line through four corners bulges past them a little, never to the frame's edge
        val inside = m.count { it > 0.5f } / 10000.0
        assertTrue(inside in 0.25..0.45)
        val inv = CropCurve.mask(square, 0.0, true, 100, 100)
        assertEquals(0f, inv[50 * 100 + 50]); assertEquals(1f, inv[5 * 100 + 5])
        // a soft edge: values between where the line was
        val soft = CropCurve.mask(square, 0.5, false, 100, 100)
        assertTrue(soft.any { it > 0.1f && it < 0.9f })
    }
}
