package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.addAdjustment
import cz.krechler.bombocut.editor.adjustedLook
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.selectedOverlay
import cz.krechler.bombocut.editor.setFilter
import cz.krechler.bombocut.editor.setLook
import cz.krechler.bombocut.engine.AdjustmentLayer
import cz.krechler.bombocut.engine.LookLut
import cz.krechler.bombocut.model.AnimPair
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.LookParam
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Adjust and Filters on layers, and adjustment layers (iOS OverlayLook, addAdjustment). */
class LayerLookTest {
    @Test fun layersTakeTheirOwnLook() {
        val clip = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val pic = Overlay(kind = OverlayKind.Image("p.jpg"), start = 0.0, duration = 2.0)
        val m = EditorModel(Project(name = "t", clips = listOf(clip), overlays = listOf(pic)), null)
        m.selectOverlay(pic.id)
        m.setLook(LookParam.exposure, 0.5)
        m.setFilter(LookFilter(cz.krechler.bombocut.model.FilterLibrary.builtIn[0].id))
        val o = m.selectedOverlay!!
        assertEquals(0.5, LookParam.exposure.get(m.adjustedLook!!.second), 1e-9)
        assertTrue(o.effects.hasColor)
        assertNotNull(o.filter)
        // the clip under it is untouched
        assertEquals(Effects(), m.project.clips[0].effects)
    }

    @Test fun adjustmentLayer() {
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 6.0))), null)
        m.currentTime = 1.0
        m.addAdjustment()
        val o = m.selectedOverlay!!
        assertTrue(o.isAdjustment)
        assertEquals(1.0, o.start, 1e-9)
        // nothing changes until it has a look
        assertTrue(AdjustmentLayer.layers(m.project).isEmpty())
        m.setLook(LookParam.saturation, -1.0)
        assertEquals(1, AdjustmentLayer.layers(m.project).size)
        val a = m.selectedOverlay!!.copy(anim = AnimPair())
        assertEquals(0.0, AdjustmentLayer.amount(a, 0.5), 1e-9)
        assertEquals(1.0, AdjustmentLayer.amount(a, 1.5), 1e-9)
        assertEquals(0.0, AdjustmentLayer.amount(a, a.end + 0.01), 1e-9)
    }

    @Test fun cubeLookupMatchesTheMath() {
        val e = Effects().let { LookParam.saturation.set(cz.krechler.bombocut.model.Look(effects = it), -1.0).effects }
        val cube = LookLut.cube(e)
        // no color left: red comes out gray
        val c = LookLut.lookup(cube, 1.0, 0.0, 0.0)
        val r = c shr 16 and 0xFF; val g = c shr 8 and 0xFF; val b = c and 0xFF
        assertTrue(kotlin.math.abs(r - g) <= 2 && kotlin.math.abs(g - b) <= 2)
        // the 2D texture holds every cell
        assertEquals(33 * 33 * 33 * 4, AdjustmentLayer.texture(cube).capacity())
    }
}
