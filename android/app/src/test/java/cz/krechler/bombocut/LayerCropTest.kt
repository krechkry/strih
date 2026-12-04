package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.editedCrop
import cz.krechler.bombocut.editor.layerPoint
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.setCrop
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CropKind
import cz.krechler.bombocut.model.CropMath
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** A picture or video layer's own crop (iOS CropSheet on a layer). */
class LayerCropTest {
    @Test fun cpuCropMatchesTheShapes() {
        val w = 40; val h = 20
        val r = CropMath.keep(CropRect(left = 0.25, right = 0.25), w, h)
        assertEquals(0f, r[10 * w + 5], 1e-6f)
        assertEquals(1f, r[10 * w + 20], 1e-6f)
        val e = CropMath.keep(CropRect(kind = CropKind.ellipse, invert = true), w, h)
        assertEquals(0f, e[10 * w + 20], 1e-3f)
        assertEquals(1f, e[0], 1e-3f)
        // mirrored: the left column shows the right one
        val px = IntArray(w * h) { i -> if (i % w == w - 1) 0xFFFF0000.toInt() else 0xFF000000.toInt() }
        val m = CropMath.apply(px, w, h, CropRect(flipX = true))
        assertEquals(0xFFFF0000.toInt(), m[0])
    }

    @Test fun cropEditsThePickedLayer() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val o = Overlay(kind = OverlayKind.Image("p.png"), start = 0.0, duration = 2.0, aspect = 1.0,
                        transform = ClipTransform(x = 0.1, scale = 2.0))
        val m = EditorModel(Project(name = "t", clips = listOf(c), overlays = listOf(o)), null)
        m.selectOverlay(o.id)
        m.setCrop { it.copy(top = 0.2) }
        assertEquals(0.2, m.project.overlays[0].crop!!.top, 1e-9)
        assertEquals(m.project.overlays[0].crop, m.editedCrop)
        assertNull(m.project.clips[0].crop)
        // the layer's middle on the canvas is the middle of its own picture
        val (x, y) = m.layerPoint(m.project.overlays[0], 0.6, 0.5)
        assertEquals(0.5, x, 1e-9); assertEquals(0.5, y, 1e-9)
        m.setCrop { CropRect() }
        assertNull(m.project.overlays[0].crop)
    }
}
