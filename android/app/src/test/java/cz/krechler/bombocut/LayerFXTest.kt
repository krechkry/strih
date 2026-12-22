package cz.krechler.bombocut

import cz.krechler.bombocut.editor.*
import cz.krechler.bombocut.engine.LayerFX
import cz.krechler.bombocut.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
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

    @Test fun stopMotionHoldsTheLayersMoves() {
        val o = text.copy(start = 2.0, duration = 4.0, fx = ClipFX(FXKind.stopMotion, stopMotion = StopMotionFX(4.0)))
        assertEquals(2.0, LayerFX.held(o, 2.1), 1e-9); assertEquals(2.25, LayerFX.held(o, 2.3), 1e-9)
        assertEquals(2.3, LayerFX.held(o.copy(fx = null), 2.3), 1e-9)
    }

    @Test fun slowShutterSmearsOnlyWhatMoves() {
        val still = text.copy(fx = ClipFX(FXKind.slowShutter, slowShutter = SlowShutterFX(4.0, 1.0)))
        assertEquals(1, LayerFX.shutter(still, 0.5, true) { still.pose(it).first }.size)
        val moving = still.copy(keys = listOf(OverlayKey(t = 0.0, transform = ClipTransform(), opacity = 1.0), OverlayKey(t = 2.0, transform = ClipTransform(x = 0.5), opacity = 1.0)))
        val t = LayerFX.shutter(moving, 0.6, true) { moving.pose(it).first }
        assertEquals(8, t.size); assertEquals(0.5, t.first(), 1e-6); assertEquals(0.75, t.last(), 1e-6)
    }
}
