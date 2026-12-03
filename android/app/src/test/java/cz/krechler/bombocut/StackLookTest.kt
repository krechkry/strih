package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.editedCrop
import cz.krechler.bombocut.editor.setCrop
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.editor.stackPoint
import cz.krechler.bombocut.editor.selectedStack
import cz.krechler.bombocut.engine.PictureFX
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Effects
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A Stack's crop (iOS stack.crop) and film effects on pictures drawn on the CPU (iOS OverlayRenderer). */
class StackLookTest {
    @Test fun stackCrop() {
        val clips = (1..2).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
        val m = EditorModel(cz.krechler.bombocut.model.Project(name = "t", clips = clips), null)
        m.stackClips(clips.map { it.id }.toSet())
        m.setCrop { it.copy(left = 0.2) }
        assertEquals(0.2, m.selectedStack!!.crop!!.left, 1e-9)
        assertEquals(0.2, m.editedCrop!!.left, 1e-9)
        assertTrue(m.project.clips.all { it.crop == null })
        m.setCrop { it.copy(left = 0.0) }
        assertNull(m.selectedStack!!.crop)
        // a spot on the preview back through the Stack's placement: unmoved = the same spot
        val (x, y) = m.stackPoint(m.selectedStack!!, 0.3, 0.7)
        assertEquals(0.3, x, 1e-9); assertEquals(0.7, y, 1e-9)
        val moved = m.selectedStack!!.copy(transform = ClipTransform(x = 0.1, scale = 2.0))
        val (x2, y2) = m.stackPoint(moved, 0.7, 0.5)
        assertEquals(0.55, x2, 1e-9); assertEquals(0.5, y2, 1e-9)
    }

    private fun gray(w: Int, h: Int, v: Int = 128, a: Int = 255) = IntArray(w * h) { (a shl 24) or (v shl 16) or (v shl 8) or v }

    @Test fun nothingToDo() {
        val px = gray(4, 4)
        assertArrayEquals(px, PictureFX.apply(px, 4, 4, Effects()))
    }

    @Test fun vignetteDarkensTheCorners() {
        val w = 40; val h = 30
        val out = PictureFX.apply(gray(w, h, 200), w, h, Effects(vignette = 1.0))
        val mid = out[15 * w + 20] and 255; val corner = out[0] and 255
        assertTrue(corner < mid - 40)
        assertTrue(mid >= 190)
    }

    @Test fun grainKeepsAlphaAndAverage() {
        val w = 64; val h = 64
        val out = PictureFX.apply(gray(w, h, 128, 90), w, h, Effects(grain = 1.0, grainSize = 0.0))
        assertTrue(out.all { it ushr 24 == 90 })
        assertNotEquals(out[0], out[w * 32 + 31])
        val mean = out.map { it and 255 }.average()
        assertEquals(128.0, mean, 20.0)
    }

    @Test fun blurKeepsAFlatPicture() {
        val c = FloatArray(100) { 0.5f }
        assertTrue(PictureFX.blur(c, 10, 10, 3.0).all { kotlin.math.abs(it - 0.5f) < 1e-5 })
        // a dot spreads out and keeps its total
        val d = FloatArray(21 * 21).also { it[10 * 21 + 10] = 1f }
        val b = PictureFX.blur(d, 21, 21, 2.0)
        assertEquals(1.0, b.sum().toDouble(), 0.05)
        assertTrue(b[10 * 21 + 10] < 0.2f && b[10 * 21 + 12] > 0f)
    }

    @Test fun halationOnlyOnBrightParts() {
        val w = 30; val h = 30
        val px = gray(w, h, 20).also { for (y in 10 until 20) for (x in 10 until 20) it[y * w + x] = (255 shl 24) or 0xFFFFFF }
        val out = PictureFX.apply(px, w, h, Effects(halation = 1.0, halationThreshold = 0.3))
        val near = out[15 * w + 8]
        // next to the bright square the dark gray turns warm (red above blue)
        assertTrue((near shr 16 and 255) > (near and 255) + 5)
        assertEquals(px[2], out[2] or 0)   // far away nothing changes much
    }
}
