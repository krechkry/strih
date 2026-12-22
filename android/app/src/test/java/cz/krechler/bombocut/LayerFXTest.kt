package cz.krechler.bombocut

import cz.krechler.bombocut.editor.*
import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.engine.LayerFX
import cz.krechler.bombocut.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Effects on texts, pictures and videos above the clips (iOS Tests/LayerFXTests.swift, 1.4.1). */
class LayerFXTest {
    private val clip = Clip(mediaFile = "a.mp4", sourceDuration = 6.0)
    private fun pic(n: String) = Overlay(kind = OverlayKind.Image("$n.png"), duration = 2.0, aspect = 1.0)
    private val text = Overlay(kind = OverlayKind.Text("Hi"), duration = 2.0)

    @Test fun savedWithTheLayerAndOldSavesHaveNone() {
        val o = pic("x").copy(fx = ClipFX(FXKind.vhs, vhs = VHSFX(noise = 0.8)))
        val json = BomboJson.encodeToString(Overlay.serializer(), o)
        assertEquals(o, BomboJson.decodeFromString(Overlay.serializer(), json))
        assertFalse(BomboJson.encodeToString(Overlay.serializer(), pic("x")).contains("\"fx\""))
        // an effect from a newer app: the project still opens, without it
        assertNull(BomboJson.decodeFromString(Overlay.serializer(), json.replace("\"kind\":\"vhs\"", "\"kind\":\"hologram\"")).fx)
    }

    @Test fun textsSkipTheWholePictureLooks() {
        val adj = Overlay(kind = OverlayKind.Adjustment)
        for (k in FXKind.entries) {
            assertTrue(k.fits(pic("x"))); assertEquals(k.onAdjustment, k.fits(adj))
            assertEquals(k !in setOf(FXKind.vhs, FXKind.dadcam, FXKind.censorBar, FXKind.lensBlur, FXKind.helios), k.fits(text))
        }
        assertNull(text.copy(fx = ClipFX.factory(FXKind.vhs)).shownFX)
        assertEquals(FXKind.cameraShake, text.copy(fx = ClipFX.factory(FXKind.cameraShake)).shownFX?.kind)
    }

    @Test fun thePanelWorksOnThePickedLayerAndApplyToSkipsTexts() {
        val a = pic("a"); val b = pic("b")
        val m = EditorModel(Project(name = "t", clips = listOf(clip), overlays = listOf(a, b, text)), null)
        fun fx(o: Overlay) = m.project.overlays.first { it.id == o.id }.fx
        m.selectOverlay(text.id)
        assertTrue(m.canFX)
        m.toggleFX(FXKind.vhs)
        assertNull(fx(text))
        m.selectOverlay(a.id)
        m.toggleFX(FXKind.vhs)
        assertEquals(FXKind.vhs, m.editedFX?.kind); assertNull(m.project.clips[0].fx)
        assertEquals(ApplyOutcome(1, 1), m.applyLayerAll(LayerApply.fx))
        assertEquals(FXKind.vhs, fx(b)?.kind); assertNull(fx(text))
        // a shake on top goes on the text too (without the VHS it doesn't take), one undo takes it all back
        m.toggleFX(FXKind.cameraShake)
        assertEquals(ApplyOutcome(2, 2), m.applyLayerAll(LayerApply.fx))
        assertEquals(FXKind.cameraShake, fx(text)?.kind)
        assertEquals(listOf(FXKind.vhs, FXKind.cameraShake), m.project.overlays.first { it.id == b.id }.fxs.map { it.kind })
        m.undo()
        assertNull(fx(text))
        // and between clips
        val n = EditorModel(Project(name = "t", clips = listOf(clip.copy(fx = ClipFX.factory(FXKind.censor)), clip.copy(id = java.util.UUID.randomUUID()))), null)
        n.selectedClipID = n.project.clips[0].id
        assertEquals(ApplyOutcome(1, 1), n.applyToAll(ApplyKind.fx))
        assertEquals(FXKind.censor, n.project.clips[1].fx?.kind)
    }

    @Test fun stopMotionHoldsTheLayersMovesAndShakeMovesIt() {
        val o = text.copy(start = 2.0, duration = 4.0, fx = ClipFX(FXKind.stopMotion, stopMotion = StopMotionFX(4.0)))
        assertEquals(2.0, LayerFX.held(o, 2.1), 1e-9); assertEquals(2.25, LayerFX.held(o, 2.3), 1e-9)
        assertEquals(2.3, LayerFX.held(o.copy(fx = null), 2.3), 1e-9)
        val v = Overlay(kind = OverlayKind.Video("v.mp4", 5.0, 0.0), duration = 4.0, aspect = 1.0, fx = ClipFX(FXKind.cameraShake, shake = CameraShakeFX(intensity = 1.0)))
        assertNotEquals(CompositionBuilder.layerPose(v, 0.3).dx, CompositionBuilder.layerPose(v, 1.7).dx)
        // a shadow's room in the frame doesn't change the layer's size on the canvas
        val s = v.copy(fx = ClipFX.factory(FXKind.dropShadow))
        assertEquals(CompositionBuilder.layerPose(v.copy(fx = null), 1.0).scale, CompositionBuilder.layerPose(s, 1.0).scale * LayerFX.pad(s), 1e-9)
    }

    @Test fun slowShutterSmearsOnlyWhatMoves() {
        val still = text.copy(fx = ClipFX(FXKind.slowShutter, slowShutter = SlowShutterFX(4.0, 1.0)))
        assertEquals(1, LayerFX.shutter(still, 0.5, true) { still.pose(it).first }.size)
        val moving = still.copy(keys = listOf(OverlayKey(t = 0.0, transform = ClipTransform(), opacity = 1.0), OverlayKey(t = 2.0, transform = ClipTransform(x = 0.5), opacity = 1.0)))
        val t = LayerFX.shutter(moving, 0.6, true) { moving.pose(it).first }
        assertEquals(8, t.size); assertEquals(0.5, t.first(), 1e-6); assertEquals(0.75, t.last(), 1e-6)
    }

    @Test fun picturesKeepTheirSeeThroughParts() {
        val w = 64; val h = 48
        // the left half see-through, the right a gray ramp with one blown out spot
        val px = IntArray(w * h) { i -> val x = i % w; if (x < w / 2) 0 else if (x == 48 && i / w == 24) 0xFFFFFFFF.toInt() else { val v = 60 + x; (0xFF shl 24) or (v shl 16) or (v shl 8) or v } }
        for (out in listOf(LayerFX.vhs(px, w, h, VHSFX(), 0.5), LayerFX.dadcam(px, w, h, DadcamFX(stars = 1.0, dirt = 1.0)), LayerFX.dadcamNoise(px, w, 1.0, 3))) {
            assertEquals(w * h, out.size)
            for (i in out.indices) assertEquals(px[i] ushr 24, out[i] ushr 24)
        }
        assertFalse(LayerFX.vhs(px, w, h, VHSFX(), 0.5).contentEquals(LayerFX.vhs(px, w, h, VHSFX(), 0.6)))
        // squares: one color each, and a text's thin strokes give their mean
        val m = LayerFX.mosaic(px, w, h, 1.0)
        assertTrue(m.toSet().size < 90)
        val line = IntArray(w * h) { if (it % w == 40) 0xFFFF0000.toInt() else 0 }
        val soft = LayerFX.mosaic(line, w, h, 1.0, average = true)
        assertTrue(soft.any { (it ushr 24) in 1..254 && (it shr 16 and 255) == 255 })
    }
}
