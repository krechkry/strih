package cz.krechler.bombocut

import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.engine.StackCutEffect
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.StackLayers
import cz.krechler.bombocut.model.stackCut
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** A Stack's crop cuts its texts and pictures too (iOS crops the Stack's picture with its layers drawn on it). */
class StackCutTest {
    private val crop = CropRect(left = 0.5)   // the right half stays

    @Test fun cropOnTheStacksOwnFrame() {
        val k = StackLayers.cutMask(crop, ClipTransform(), 8, 4)
        assertEquals(0f, k[0 * 8 + 1], 1e-3f)
        assertEquals(1f, k[2 * 8 + 6], 1e-3f)
    }

    @Test fun cropFollowsTheStacksPlacement() {
        // the Stack moved a quarter to the right and shrunk to half: the kept part is the right half of the moved frame
        val k = StackLayers.cutMask(crop, ClipTransform(x = 0.25, scale = 0.5), 16, 8)
        // the frame now spans x 8..16 (of 16); its right half 12..16 stays, the rest of the canvas is gone
        assertEquals(1f, k[4 * 16 + 14], 1e-3f)
        assertEquals(0f, k[4 * 16 + 10], 1e-3f)
        assertEquals("outside the Stack's frame nothing of its layers shows", 0f, k[4 * 16 + 5], 1e-3f)
        // turned half a turn: the left half of its frame (on the canvas) stays
        val r = StackLayers.cutMask(crop, ClipTransform(rotation = Math.PI), 8, 4)
        assertEquals(1f, r[2 * 8 + 1], 1e-3f)
        assertEquals(0f, r[2 * 8 + 6], 1e-3f)
    }

    @Test fun onlyTheStacksLayersWhileItPlays() {
        val clips = (1..2).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
        val inside = Overlay(kind = OverlayKind.Text("in"), start = 0.0, duration = 1.0)
        val outside = Overlay(kind = OverlayKind.Text("out"), start = 0.0, duration = 1.0)
        val st = ClipStack(clipIDs = listOf(clips[0].id), layerIDs = listOf(inside.id), crop = crop)
        val p = Project(name = "t", clips = clips, overlays = listOf(inside, outside), stacks = listOf(st))
        assertNotNull(p.stackCut(inside, 0.5))
        assertNull(p.stackCut(outside, 0.5))
        assertNull("after the Stack, no cut", p.stackCut(inside, 2.5))
        assertNull("no crop, no cut", p.copy(stacks = listOf(st.copy(crop = null))).stackCut(inside, 0.5))
    }

    // Video layers (StackCutEffect): each point of the layer's frame is carried to its spot on the canvas
    @Test fun layerPointsLandOnTheCanvas() {
        val (x, y) = StackCutEffect.toCanvas(0.25, 0.75, CompositionBuilder.RollPose(1.0), 100, 200)
        assertEquals(0.25, x, 1e-9); assertEquals(0.75, y, 1e-9)
        // half the size, a tenth to the right: the top-left corner lands at a quarter plus a tenth
        val (a, b) = StackCutEffect.toCanvas(0.0, 0.0, CompositionBuilder.RollPose(1.0, dx = 0.1, scale = 0.5), 100, 200)
        assertEquals(0.35, a, 1e-9); assertEquals(0.25, b, 1e-9)
    }

    @Test fun videoLayerCutWhereItLands() {
        val w = 16; val h = 8
        val mask = StackLayers.cutMask(crop, ClipTransform(), w, h)
        val still = StackCutEffect.Cut(crop, ClipTransform(), CompositionBuilder.RollPose(1.0))
        assertEquals(0f, StackCutEffect.keep(0.25, 0.5, still, mask, w, h, 160, 80), 1e-3f)
        assertEquals(1f, StackCutEffect.keep(0.75, 0.5, still, mask, w, h, 160, 80), 1e-3f)
        // the layer moved half a canvas to the right: its left part now sits in the kept half
        val moved = still.copy(layer = CompositionBuilder.RollPose(1.0, dx = 0.5))
        assertEquals(1f, StackCutEffect.keep(0.25, 0.5, moved, mask, w, h, 160, 80), 1e-3f)
        assertEquals("pushed off the canvas: gone", 0f, StackCutEffect.keep(0.75, 0.5, moved, mask, w, h, 160, 80), 1e-3f)
    }

    @Test fun onlyVideoLayersOfACroppedStackGetTheEffect() {
        val clips = (1..2).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
        val v = Overlay(kind = OverlayKind.Video("v.mp4", 4.0, 0.0), start = 0.0, duration = 1.0)
        val st = ClipStack(clipIDs = listOf(clips[0].id), layerIDs = listOf(v.id), crop = crop)
        val p = Project(name = "t", clips = clips, overlays = listOf(v), stacks = listOf(st))
        val cut = CompositionBuilder.layerCut(p, v, 1080, 1920)
        assertNotNull(cut)
        assertEquals(crop, cut!!(0.5)!!.crop)
        assertNull("after the Stack", cut(2.5))
        assertNull(CompositionBuilder.layerCut(p.copy(stacks = listOf(st.copy(crop = null))), v, 1080, 1920))
    }
}
