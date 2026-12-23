package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.editedFXs
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.setFX
import cz.krechler.bombocut.editor.setFXs
import cz.krechler.bombocut.editor.toggleFX
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.FXStack
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.StopMotionFX
import cz.krechler.bombocut.model.first
import cz.krechler.bombocut.model.steps
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Effects stack (iOS 1.5 13, Tests/FXStackTests.swift): several effects on a clip or layer, in order, saved so older
 *  projects open unchanged. */
class FXStackTest {
    private val clip = Clip(mediaFile = "a.mov", sourceDuration = 4.0)
    private fun f(vararg k: FXKind) = k.map { ClipFX.factory(it) }
    private fun write(c: Clip) = BomboJson.encodeToString(Clip.serializer(), c)
    private fun read(json: String) = BomboJson.decodeFromString(Clip.serializer(), json)

    @Test fun oneEffectIsSavedExactlyAsBefore() {
        val c = clip.withFXs(f(FXKind.vhs))
        assertFalse(write(c).contains("moreFX"))
        assertEquals(listOf(FXKind.vhs), read(write(c)).fxs.map { it.kind })
    }

    @Test fun roundTripKeepsTheOrder() {
        val c = clip.withFXs(f(FXKind.dadcam, FXKind.vhs, FXKind.dropShadow))
        assertEquals(FXKind.dadcam, c.fx?.kind)   // an older app reads this one
        assertEquals(c.fxs, read(write(c)).fxs)
        val o = Overlay(kind = OverlayKind.Image("x.png")).withFXs(f(FXKind.contactShadow, FXKind.cameraShake))
        assertEquals(o.fxs, BomboJson.decodeFromString(Overlay.serializer(), BomboJson.encodeToString(Overlay.serializer(), o)).fxs)
    }

    @Test fun oneOfEachKindAndUnknownOnesLeftOut() {
        val c = clip.withFXs(f(FXKind.vhs, FXKind.vhs, FXKind.dadcam))
        assertEquals(listOf(FXKind.vhs, FXKind.dadcam), c.fxs.map { it.kind })
        // a newer app's effect this one doesn't know: the rest still opens
        val newer = write(c).replace("\"moreFX\":[", "\"moreFX\":[{\"kind\":\"hologram\"},")
        assertTrue(newer.contains("hologram"))
        assertEquals(listOf(FXKind.vhs, FXKind.dadcam), read(newer).fxs.map { it.kind })
    }

    @Test fun timeEffectFirstInOrderWins() {
        val a = ClipFX.factory(FXKind.stopMotion).copy(stopMotion = StopMotionFX(6.0)); val b = ClipFX.factory(FXKind.slowShutter)
        assertEquals(6.0, listOf(a, b).steps!!.fps, 0.0); assertEquals(0.0, listOf(a, b).steps!!.open, 1e-9)
        assertTrue(listOf(b, a).steps!!.open > 0)
        assertNull(f(FXKind.vhs).steps)
    }

    @Test fun warnings() {
        assertNull(FXStack.warning(f(FXKind.vhs, FXKind.dropShadow)))
        assertNotNull(FXStack.warning(f(FXKind.stopMotion, FXKind.slowShutter)))
        assertNotNull(FXStack.warning(f(FXKind.cameraShake, FXKind.slowShutter)))
        assertNotNull(FXStack.warning(f(FXKind.dadcam, FXKind.censor, FXKind.vhs)))
    }

    @Test fun panelTogglesOrderAndUndo() {
        val pic = Overlay(kind = OverlayKind.Image("x.png"), start = 0.0, duration = 2.0)
        val m = EditorModel(Project(name = "Stack", clips = listOf(clip), overlays = listOf(pic)), null)
        fun kinds() = m.editedFXs.map { it.kind }
        m.selectOverlay(pic.id)
        m.toggleFX(FXKind.vhs); m.toggleFX(FXKind.dadcam)
        assertEquals(listOf(FXKind.vhs, FXKind.dadcam), kinds())
        m.setFXs(m.editedFXs.reversed())
        assertEquals(listOf(FXKind.dadcam, FXKind.vhs), kinds())
        // settings change only the one they are of (the date flipped, so it is a real change whatever VHS started with)
        val vhs = m.editedFXs.first(FXKind.vhs)!!; val dadcam = m.editedFXs.first(FXKind.dadcam)
        m.setFX(vhs.copy(vhs = vhs.vhsSettings.copy(date = !vhs.vhsSettings.date)))
        assertEquals(!vhs.vhsSettings.date, m.editedFXs.first(FXKind.vhs)!!.vhsSettings.date)
        assertEquals(dadcam, m.editedFXs.first(FXKind.dadcam))
        // a second tap takes it off
        m.toggleFX(FXKind.dadcam)
        assertEquals(listOf(FXKind.vhs), kinds())
        // one undo step each
        m.undo(); assertEquals(listOf(FXKind.dadcam, FXKind.vhs), kinds())
        m.undo(); m.undo(); assertEquals(listOf(FXKind.vhs, FXKind.dadcam), kinds())
        m.undo(); m.undo(); assertEquals(emptyList<FXKind>(), kinds())
    }
}
