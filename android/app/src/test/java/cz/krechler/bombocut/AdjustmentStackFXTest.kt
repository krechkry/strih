package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.applyCrossAll
import cz.krechler.bombocut.editor.canFX
import cz.krechler.bombocut.editor.editedFXs
import cz.krechler.bombocut.editor.fxFits
import cz.krechler.bombocut.editor.fxOnAdjustment
import cz.krechler.bombocut.editor.fxStack
import cz.krechler.bombocut.editor.hasAnyEffects
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.setFX
import cz.krechler.bombocut.editor.toggleFX
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.CopyProp
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.VHSFX
import cz.krechler.bombocut.model.VHSText
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

/** Effects on adjustment layers and on Stacks (iOS 1.5 24, Tests/AdjustmentStackFXTests.swift): which ones each takes,
 *  saved with old projects unchanged, the Effects panel on them with undo and Apply to. The drawing is on the GPU: not
 *  here. */
class AdjustmentStackFXTest {
    private fun clip(n: String) = Clip(mediaFile = n, sourceDuration = 4.0)
    private fun again(s: ClipStack) = BomboJson.decodeFromString(ClipStack.serializer(), BomboJson.encodeToString(ClipStack.serializer(), s))

    @Test fun adjustmentLayersAndStacksTakeTheWholePictureEffects() {
        val adj = Overlay(kind = OverlayKind.Adjustment, start = 0.0, duration = 1.0)
        val whole = setOf(FXKind.cameraShake, FXKind.vhs, FXKind.dadcam, FXKind.lowQuality, FXKind.lensBlur, FXKind.helios,
                          FXKind.gaussianBlur, FXKind.invertColor, FXKind.wiggle)
        // iOS 1.5.2 28: an adjustment layer also takes Censor and the time effects (on the finished frame under it)
        val adjustment = whole + setOf(FXKind.censor, FXKind.censorBar, FXKind.stopMotion, FXKind.slowShutter)
        for (k in FXKind.entries) {
            assertEquals("$k", k in adjustment, k.fits(adj))
            assertEquals("$k", k in whole || k == FXKind.dropShadow || k == FXKind.contactShadow, k.fitsStack)
        }
    }

    @Test fun stackEffectsAreSavedAndOldStacksOpenUnchanged() {
        val st = ClipStack(clipIDs = listOf(UUID.randomUUID()))
        assertFalse(st.hasLayer)
        val plain = BomboJson.encodeToString(ClipStack.serializer(), st)
        assertFalse(plain.contains("\"fx\"")); assertFalse(plain.contains("moreFX"))   // without effects: saved as before
        val n = st.withFXs(listOf(ClipFX.factory(FXKind.vhs).copy(vhs = VHSFX(noise = 0.9)), ClipFX.factory(FXKind.dropShadow)))
        assertTrue(n.hasLayer)                       // its layer is drawn now
        assertEquals(n.fxs, again(n).fxs); assertEquals(0.9, again(n).fx!!.vhsSettings.noise, 0.0)
        // an old save (no fx keys) opens with no effects
        assertEquals(st, BomboJson.decodeFromString(ClipStack.serializer(), plain))
    }

    @Test fun aStackEffectThatDoesntFitNeverPlays() {
        val st = ClipStack(clipIDs = listOf(UUID.randomUUID())).withFXs(listOf(ClipFX.factory(FXKind.stopMotion)))   // e.g. from a broken save
        assertTrue(st.shownFXs.isEmpty()); assertFalse(st.hasLayer)
    }

    @Test fun adjustmentLayerEffectsAreSaved() {
        val o = Overlay(kind = OverlayKind.Adjustment, start = 1.0, duration = 2.0).withFXs(listOf(ClipFX.factory(FXKind.lowQuality), ClipFX.factory(FXKind.vhs)))
        val back = BomboJson.decodeFromString(Overlay.serializer(), BomboJson.encodeToString(Overlay.serializer(), o))
        assertEquals(o.fxs, back.fxs); assertEquals(o.fxs, back.shownFXs)
    }

    @Test fun effectsPanelOnAStackWithUndo() {
        val clips = listOf(clip("a.mp4"), clip("b.mp4"))
        val m = EditorModel(Project(name = "Stack FX", clips = clips, stacks = listOf(ClipStack(clipIDs = clips.map { it.id }))), null)
        m.selectedStackID = m.project.stacks[0].id
        fun st() = m.project.stacks[0]
        assertTrue(m.canFX); assertNotNull(m.fxStack); assertFalse(m.fxFits(FXKind.censor))
        m.toggleFX(FXKind.stopMotion)                // not on offer for a Stack: nothing happens
        assertTrue(st().fxs.isEmpty())
        m.toggleFX(FXKind.vhs); m.toggleFX(FXKind.dropShadow)
        assertEquals(listOf(FXKind.vhs, FXKind.dropShadow), st().fxs.map { it.kind })
        assertTrue(m.project.clips.all { it.fxs.isEmpty() })   // the clips inside stay as they were
        assertTrue(m.project.hasAnyEffects)
        val vhs = m.editedFXs[0]
        m.setFX(vhs.copy(vhs = vhs.vhsSettings.copy(text = VHSText.rec)))
        assertEquals(VHSText.rec, st().fx!!.vhsSettings.text)
        m.undo()
        assertEquals(vhs.vhsSettings.text, st().fx!!.vhsSettings.text)
        m.undo()
        assertEquals(listOf(FXKind.vhs), st().fxs.map { it.kind })
        m.toggleFX(FXKind.vhs)                       // a second tap takes it off
        assertTrue(st().fxs.isEmpty())
    }

    @Test fun effectsPanelOnAnAdjustmentLayerAndApplyTo() {
        val a = Overlay(kind = OverlayKind.Adjustment, start = 0.0, duration = 2.0)
        val b = Overlay(kind = OverlayKind.Adjustment, start = 2.0, duration = 2.0)
        val pic = Overlay(kind = OverlayKind.Image("x.png"), start = 0.0, duration = 2.0)
        val m = EditorModel(Project(name = "Adjustment FX", clips = listOf(clip("a.mp4")), overlays = listOf(a, b, pic)), null)
        fun fxs(o: Overlay) = m.project.overlays.first { it.id == o.id }.fxs.map { it.kind }
        m.selectOverlay(a.id)
        assertTrue(m.fxOnAdjustment); assertFalse(m.fxFits(FXKind.dropShadow))
        m.toggleFX(FXKind.dropShadow)                // no edge to cast it: nothing happens
        assertTrue(fxs(a).isEmpty())
        m.toggleFX(FXKind.cameraShake); m.toggleFX(FXKind.vhs)
        assertEquals(listOf(FXKind.cameraShake, FXKind.vhs), fxs(a))
        assertNull(m.project.clips[0].fx)
        // Apply to: the other adjustment layer takes them, the picture layer doesn't
        m.applyCrossAll(CopyProp.fx)
        assertEquals(listOf(FXKind.cameraShake, FXKind.vhs), fxs(b))
        assertTrue(fxs(pic).isEmpty())
        m.undo()
        assertTrue(fxs(b).isEmpty())
    }
}
