package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.drawCropCurve
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CropCurve
import cz.krechler.bombocut.model.CropKind
import cz.krechler.bombocut.model.CropPoint
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

    @Test fun drawnOnThePreview() {
        val clip = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, aspect = 9.0 / 16)
        val m = EditorModel(Project(name = "t", clips = listOf(clip)), null)
        m.tapClip(clip.id)
        m.cropDraw = true
        // a circle drawn by a finger, 200 samples
        val path = (0 until 200).map { k -> val a = k * 2 * Math.PI / 200; 0.5 + 0.3 * Math.cos(a) to 0.5 + 0.3 * Math.sin(a) }
        m.drawCropCurve(path)
        assertFalse(m.cropDraw)
        val c = m.project.clips[0].crop!!
        assertEquals(CropKind.curve, c.kind)
        assertTrue(c.points.size in 3..60)
        // the canvas is the clip's own shape: the points sit where they were drawn
        assertEquals(0.8, c.points[0].x, 1e-6); assertEquals(0.5, c.points[0].y, 1e-6)
    }
}
