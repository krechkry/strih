package cz.krechler.bombocut

import cz.krechler.bombocut.engine.LayerPainter
import cz.krechler.bombocut.engine.Tiles
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CropEllipse
import cz.krechler.bombocut.model.CropKind
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.CropShape
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.LayerPlacement
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.Pt
import org.junit.Assert.assertEquals
import org.junit.Test

/** Layers mixed onto the clips: where a layer's picture goes, its crop edge, the compositor's tiles, the steps. */
class LayerBlendTest {
    private fun near(a: Pt, b: Pt, eps: Double = 1e-6) { assertEquals(a.x, b.x, eps); assertEquals(a.y, b.y, eps) }

    @Test fun pictureFitsItsShare() {
        // a square picture on a 1000 x 2000 canvas: 70 % of the canvas width (Overlay.baseFraction), in the middle
        val o = Overlay(kind = OverlayKind.Image("p.jpg"), aspect = 1.0)
        val m = LayerPlacement.sourceToCanvas(o, ClipTransform(), 500.0, 500.0, 1000.0, 2000.0, natural = false)
        near(m.apply(Pt(250.0, 250.0)), Pt(500.0, 1000.0))
        near(m.apply(Pt(0.0, 0.0)), Pt(150.0, 650.0))
        // moved right by a tenth, mirrored: its left edge goes right
        val f = o.copy(crop = CropRect(flipX = true))
        val mf = LayerPlacement.sourceToCanvas(f, ClipTransform(x = 0.1), 500.0, 500.0, 1000.0, 2000.0, natural = false)
        near(mf.apply(Pt(0.0, 250.0)), Pt(950.0, 1000.0))
        // a text keeps the size it was drawn at
        val t = Overlay(kind = OverlayKind.Text("hi"))
        val mt = LayerPlacement.sourceToCanvas(t, ClipTransform(scale = 2.0), 100.0, 40.0, 1000.0, 2000.0, natural = true)
        near(mt.apply(Pt(0.0, 0.0)), Pt(400.0, 960.0))
    }

    @Test fun shownFoldsTheAnimationIn() {
        val o = Overlay(kind = OverlayKind.Text("hi"), start = 1.0, duration = 2.0, transform = ClipTransform(x = 0.2), opacity = 0.5)
        val (tr, op) = LayerPlacement.shown(o, 2.0)
        assertEquals(0.2, tr.x, 1e-9)
        assertEquals(0.5, op, 1e-9)
    }

    @Test fun cropEdges() {
        val r = CropShape(CropRect(left = 0.25, right = 0.25), 100.0, 100.0)
        assertEquals(1.0, r.alpha(50.0, 50.0), 1e-9)
        assertEquals(0.0, r.alpha(10.0, 50.0), 1e-9)
        assertEquals(0.5, r.alpha(25.0, 50.0), 1e-9)
        val e = CropShape(CropRect(kind = CropKind.ellipse, ellipse = CropEllipse(0.5, 0.5, 0.3, 0.3)), 100.0, 100.0)
        assertEquals(1.0, e.alpha(50.0, 50.0), 1e-9)
        assertEquals(0.0, e.alpha(5.0, 5.0), 1e-9)
        val inv = CropShape(CropRect(kind = CropKind.ellipse, ellipse = CropEllipse(0.5, 0.5, 0.3, 0.3), invert = true), 100.0, 100.0)
        assertEquals(0.0, inv.alpha(50.0, 50.0), 1e-9)
        assertEquals(false, CropShape(CropRect(), 10.0, 10.0).cuts)
    }

    @Test fun tiles() {
        val one = Tiles(1, 720, 1280)
        assertEquals(720, one.width); assertEquals(1280, one.height)
        assertEquals(listOf(0f, 0f, 1f, 1f), one.rect(0).toList())
        assertEquals(0f to 0f, one.anchor(0))
        val three = Tiles(3, 720, 1280)
        assertEquals(2, three.cols); assertEquals(2, three.rows)
        assertEquals(1440, three.width); assertEquals(2560, three.height)
        // tile 0 top left, tile 1 top right, tile 2 bottom left (v up in the texture)
        assertEquals(listOf(0f, 0.5f, 0.5f, 0.5f), three.rect(0).toList())
        assertEquals(listOf(0.5f, 0.5f, 0.5f, 0.5f), three.rect(1).toList())
        assertEquals(listOf(0f, 0f, 0.5f, 0.5f), three.rect(2).toList())
        assertEquals(-0.5f to 0.5f, three.anchor(0))
        assertEquals(0.5f to 0.5f, three.anchor(1))
        assertEquals(-0.5f to -0.5f, three.anchor(2))
    }

    @Test fun stepsInTheProjectsOrder() {
        val a = Overlay(kind = OverlayKind.Text("a"), duration = 5.0)
        val b = Overlay(kind = OverlayKind.Text("b"), duration = 5.0)
        val v = Overlay(kind = OverlayKind.Video("v.mp4", 10.0, 0.0), duration = 5.0, blend = BlendMode.screen, opacity = 0.5)
        val c = Overlay(kind = OverlayKind.Text("c"), duration = 5.0, blend = BlendMode.multiply)
        val d = Overlay(kind = OverlayKind.Image("d.jpg"), duration = 5.0)
        val e = Overlay(kind = OverlayKind.Image("e.jpg"), duration = 5.0, effects = Effects(exposure = 0.5))
        val off = Overlay(kind = OverlayKind.Text("off"), duration = 5.0, disabled = true)
        val caps = Captions(language = "en", words = emptyList(), style = Overlay.defaultTextStyle,
                            cues = listOf(CaptionCue(start = 0.0, end = 4.0, text = "line", words = emptyList())))
        val p = Project(name = "t", clips = listOf(Clip(mediaFile = "c.mp4", sourceDuration = 4.0)),
                        overlays = listOf(a, b, v, c, off, d, e), captionTracks = listOf(caps))
        val steps = LayerPainter(p, 720, 1280, live = false).plan(1.0, mapOf(v.id to 1))
        // a + b share a bitmap, the video's tile, c on its own (multiply), d, e on its own (a look), the captions
        assertEquals(listOf(2, 0, 1, 1, 1, 1), steps.map { it.pieces.size })
        assertEquals(listOf(-1, 1, -1, -1, -1, -1), steps.map { it.tile })
        assertEquals(listOf(BlendMode.normal, BlendMode.screen, BlendMode.multiply, BlendMode.normal, BlendMode.normal, BlendMode.normal),
                     steps.map { it.mode })
        assertEquals(0.5, steps[1].opacity, 1e-9)
        assertEquals(null, steps[3].look)
        assertEquals(true, steps[4].look != null)
        assertEquals("line", steps[5].pieces.single().text)
        // a video layer without a tile yet (added since the last rebuild) waits
        assertEquals(5, LayerPainter(p, 720, 1280, live = false).plan(1.0, emptyMap()).size)
    }
}
