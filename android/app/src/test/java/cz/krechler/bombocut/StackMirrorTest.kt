package cz.krechler.bombocut

import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.engine.StackCutEffect
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.StackLayers
import cz.krechler.bombocut.model.drawnPose
import cz.krechler.bombocut.model.stackFlip
import cz.krechler.bombocut.model.layerAnim
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** A Stack's crop mirror turns its layers round too (iOS mirrors the Stack's picture with its layers drawn on it). */
class StackMirrorTest {
    private val clips = (1..2).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
    private val text = Overlay(kind = OverlayKind.Text("in"), start = 0.0, duration = 1.0,
                               transform = ClipTransform(x = 0.2, y = 0.1, rotation = 0.3))
    private fun project(crop: CropRect?) =
        Project(name = "t", clips = clips, overlays = listOf(text), stacks = listOf(ClipStack(clipIDs = listOf(clips[0].id), layerIDs = listOf(text.id), crop = crop)))

    @Test fun layerFlipsWithTheStack() {
        val p = project(CropRect(flipX = true))
        assertEquals(true to false, p.stackFlip(text, 0.5))
        val (tr, _) = p.drawnPose(text, 0.5)
        assertEquals(-0.2, tr.x, 1e-9)
        assertEquals(0.1, tr.y, 1e-9)
        assertEquals("flipped once it turns the other way", -0.3, tr.rotation, 1e-9)
        // both ways: half a turn, the turn stays
        val both = StackLayers.mirror(text.transform, true, true)
        assertEquals(-0.1, both.y, 1e-9)
        assertEquals(0.3, both.rotation, 1e-9)
        assertEquals("no mirror, no change", false to false, project(CropRect(left = 0.5)).stackFlip(text, 0.5))
        assertEquals("after the Stack, no mirror", false to false, p.stackFlip(text, 2.5))
    }

    /** The crop is made on the Stack's picture and then mirrored: a left cut keeps the left side after the flip. */
    @Test fun cutIsMirroredToo() {
        val k = StackLayers.cutMask(CropRect(left = 0.5, flipX = true), ClipTransform(), 8, 4)
        assertEquals(1f, k[2 * 8 + 1], 1e-3f)
        assertEquals(0f, k[2 * 8 + 6], 1e-3f)
    }

    /** A video layer's frame flipped: its left edge lands on the right (the shader does the same sum). */
    @Test fun videoLayerFrameFlips() {
        val pose = CompositionBuilder.RollPose(1.0, flipX = true)
        val (x, _) = StackCutEffect.toCanvas(0.0, 0.5, pose, 100, 100)
        assertEquals(1.0, x, 1e-9)
        val layer = CompositionBuilder.layerPose(text.copy(kind = OverlayKind.Text("v")), 0.5, 9.0 / 16, project(CropRect(flipX = true)))
        assertEquals(true, layer.flipX)
        assertEquals(-0.3, layer.rotation, 1e-9)
    }

    /** A layer sliding in from the left in a Stack mirrored across comes in from the right (iOS mirrors the picture
     *  with the layer's slide on it); up and down stays. */
    @Test fun wayInIsMirrored() {
        val slide = text.copy(anim = cz.krechler.bombocut.model.AnimPair(inAnim = cz.krechler.bombocut.model.MotionAnim.slideRight, inDur = 0.4))
        fun proj(c: CropRect?) = Project(name = "t", clips = clips, overlays = listOf(slide),
            stacks = listOf(ClipStack(clipIDs = listOf(clips[0].id), layerIDs = listOf(slide.id), crop = c)))
        val plain = slide.anim.pose(0.1, 1.0)
        assertTrue(kotlin.math.abs(plain.dx) > 0.01)
        assertEquals(-plain.dx, proj(CropRect(flipX = true)).layerAnim(slide, 0.1).dx, 1e-9)
        assertEquals(plain.dx, proj(CropRect(flipY = true)).layerAnim(slide, 0.1).dx, 1e-9)
        assertEquals(plain.dx, proj(null).layerAnim(slide, 0.1).dx, 1e-9)
        // the video layer's place takes it too
        val v = CompositionBuilder.layerPose(slide, 0.1, 9.0 / 16, proj(CropRect(flipX = true)))
        assertEquals(-0.2 - plain.dx, v.dx, 1e-9)
    }
}
