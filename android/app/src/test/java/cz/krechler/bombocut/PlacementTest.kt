package cz.krechler.bombocut

import cz.krechler.bombocut.model.Affine
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipPlacement
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Ease
import cz.krechler.bombocut.model.Keyframe
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.Pt
import cz.krechler.bombocut.model.SpeedPoint
import cz.krechler.bombocut.model.anchored
import cz.krechler.bombocut.model.applyingLook
import cz.krechler.bombocut.model.fitted
import cz.krechler.bombocut.model.keyframeIndex
import cz.krechler.bombocut.model.moved
import cz.krechler.bombocut.model.togglingKeyframe
import cz.krechler.bombocut.model.withAnchor
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI

/** Clip placement on the canvas: the JSON of the 1.3.1 values, the iOS placement math, keyframes, Fill. */
class PlacementTest {
    private fun near(a: Pt, b: Pt, eps: Double = 1e-6) { assertEquals(a.x, b.x, eps); assertEquals(a.y, b.y, eps) }

    @Test fun jsonLikeSwift() {
        // only x, y, scale, rotation unless the 1.3.1 values are set (Swift's encode)
        val plain = BomboJson.encodeToJsonElement(ClipTransform.serializer(), ClipTransform(x = 0.1)).jsonObject
        assertEquals(setOf("x", "y", "scale", "rotation"), plain.keys)
        val ios = """{"x":0.1,"y":0,"scale":2,"rotation":0,"stretchX":1.5,"tiltX":0.3,"perspective":0.8,"hideBack":true}"""
        val t = BomboJson.decodeFromString(ClipTransform.serializer(), ios)
        assertEquals(1.5, t.stretchX, 0.0); assertEquals(1.0, t.stretchY, 0.0); assertEquals(0.3, t.tiltX, 0.0)
        assertEquals(0.8, t.perspective, 0.0); assertTrue(t.hideBack); assertTrue(t.has3D); assertFalse(t.isIdentity)
        val again = BomboJson.encodeToJsonElement(ClipTransform.serializer(), t).jsonObject
        assertEquals(setOf("x", "y", "scale", "rotation", "stretchX", "tiltX", "perspective", "hideBack"), again.keys)
        assertEquals(t, BomboJson.decodeFromJsonElement(ClipTransform.serializer(), again))
        // an old file: the defaults
        val old = BomboJson.decodeFromString(ClipTransform.serializer(), """{"x":0,"y":0,"scale":1,"rotation":0}""")
        assertEquals(0.5, old.perspective, 0.0); assertTrue(old.isIdentity)
    }

    @Test fun lerpInLogSpace() {
        val a = ClipTransform(scale = 1.0, stretchX = 1.0, x = 0.0, hideBack = false)
        val b = ClipTransform(scale = 4.0, stretchX = 0.25, x = 1.0, hideBack = true)
        val m = ClipTransform.lerp(a, b, 0.5)
        assertEquals(2.0, m.scale, 1e-9); assertEquals(0.5, m.stretchX, 1e-9); assertEquals(0.5, m.x, 1e-9); assertTrue(m.hideBack)
        assertFalse(ClipTransform.lerp(a, b, 0.4).hideBack)
        // keyframes interpolate with it (Look.lerp)
        assertEquals(2.0, Look.lerp(Look(a), Look(b), 0.5).transform.scale, 1e-9)
    }

    @Test fun affineLikeCoreGraphics() {
        // translate then rotate 90 degrees: (1, 0) -> (2, 0) -> (0, 2)
        val m = Affine.translation(1.0, 0.0).then(Affine.rotation(PI / 2))
        near(Pt(0.0, 2.0), m.apply(Pt(1.0, 0.0)))
        near(Pt(1.0, 0.0), m.inverted().apply(Pt(0.0, 2.0)))
    }

    @Test fun fitAndFill() {
        // a 1920 x 1080 video on a 1080 x 1920 canvas: fitted across, letterboxed top and bottom
        val fit = ClipPlacement.sourceToCanvas(1920.0, 1080.0, false, ClipTransform(), false, false, 1.0, 1080.0, 1920.0)
        near(Pt(0.0, 656.25), fit.apply(Pt(0.0, 0.0)))
        near(Pt(1080.0, 1263.75), fit.apply(Pt(1920.0, 1080.0)))
        // filling: the height is covered, the sides go past the edges
        val fill = ClipPlacement.sourceToCanvas(1920.0, 1080.0, true, ClipTransform(), false, false, 1.0, 1080.0, 1920.0)
        near(Pt(540.0 - 1706.666666, 0.0), fill.apply(Pt(0.0, 0.0)), 1e-3)
        // the Fill tool's scale does the same with a fitted clip
        val k = ClipPlacement.fillScale(16.0 / 9, 9.0 / 16)
        val viaScale = ClipPlacement.sourceToCanvas(1920.0, 1080.0, false, ClipTransform(scale = k), false, false, 1.0, 1080.0, 1920.0)
        near(fill.apply(Pt(0.0, 0.0)), viaScale.apply(Pt(0.0, 0.0)), 1e-3)
    }

    @Test fun moveTurnMirrorStretch() {
        // 100 x 100 picture on a 100 x 100 canvas, moved right by a quarter and turned a quarter clockwise
        val t = ClipTransform(x = 0.25, rotation = PI / 2)
        val m = ClipPlacement.sourceToCanvas(100.0, 100.0, false, t, false, false, 1.0, 100.0, 100.0)
        // the top-left corner goes to the top-right (clockwise on screen, y down), then 25 to the right
        near(Pt(125.0, 0.0), m.apply(Pt(0.0, 0.0)))
        // mirrored left to right: the top-left corner shows top-right
        val mir = ClipPlacement.sourceToCanvas(100.0, 100.0, false, ClipTransform(), true, false, 1.0, 100.0, 100.0)
        near(Pt(100.0, 0.0), mir.apply(Pt(0.0, 0.0)))
        // stretched across twice: the left edge goes out by half the width
        val st = ClipPlacement.sourceToCanvas(100.0, 100.0, false, ClipTransform(stretchX = 2.0), false, false, 1.0, 100.0, 100.0)
        near(Pt(-50.0, 0.0), st.apply(Pt(0.0, 0.0)))
        // anamorphic 2x: a square of pixels is a 2:1 picture, fitted across
        val dq = ClipPlacement.sourceToCanvas(100.0, 100.0, false, ClipTransform(), false, false, 2.0, 100.0, 100.0)
        near(Pt(0.0, 25.0), dq.apply(Pt(0.0, 0.0)))
    }

    @Test fun anchorKeepsThePicture() {
        val t = ClipTransform(x = 0.1, y = -0.05, scale = 1.7, rotation = 0.6, stretchX = 1.2)
        val canvas = 1080.0 to 1920.0
        val corner = Pt(0.0, 0.0)
        fun at(tr: ClipTransform) = ClipPlacement.sourceToCanvas(1920.0, 1080.0, false, tr, false, false, 1.0, canvas.first, canvas.second).apply(corner)
        val (bw, bh) = 1080.0 to 607.5
        val moved = t.withAnchor(0.3, -0.2, bw, bh, canvas.first, canvas.second)
        assertEquals(0.3, moved.anchorX, 0.0)
        near(at(t), at(moved), 1e-6)
        // dragging the crosshair to a screen point: the picture stays too
        val dragged = t.anchored(Pt(700.0, 900.0), bw, bh, canvas.first, canvas.second)
        near(at(t), at(dragged), 1e-6)
    }

    @Test fun fingers() {
        val t = ClipTransform(scale = 1.0)
        // a pan of 54 px on a 1080 px wide canvas: 5 %
        val pan = t.moved(Affine.translation(54.0, 0.0), 1080.0, 607.5, 1080.0, 1920.0)
        assertEquals(0.05, pan.x, 1e-9); assertEquals(1.0, pan.scale, 1e-9)
        // a pinch to twice the size around the anchor (the canvas middle): nothing moves, scale doubles, a turn too
        val c = Pt(540.0, 960.0)
        val g = Affine.translation(-c.x, -c.y).then(Affine.scale(2.0, 2.0)).then(Affine.rotation(0.5)).then(Affine.translation(c.x, c.y))
        val pinch = t.moved(g, 1080.0, 607.5, 1080.0, 1920.0)
        assertEquals(0.0, pinch.x, 1e-9); assertEquals(2.0, pinch.scale, 1e-9); assertEquals(0.5, pinch.rotation, 1e-9)
    }

    private val clip = Clip(mediaFile = "a.mp4", sourceDuration = 10.0, inPoint = 2.0, outPoint = 6.0, speed = 2.0, aspect = 16.0 / 9)

    @Test fun keyframesFollowSourceTime() {
        // keyframes at source 2 s and 6 s, the clip plays at 2x: 1 s into the clip is source 4 s, halfway
        val c = clip.copy(keyframes = listOf(Keyframe(t = 2.0, look = Look(ClipTransform(x = 0.0)), ease = Ease.linear),
                                             Keyframe(t = 6.0, look = Look(ClipTransform(x = 1.0), opacity = 0.0), ease = Ease.linear)))
        val a = ClipPlacement.at(c, 1.0)
        assertEquals(4.0, a.source, 1e-9); assertEquals(0.5, a.transform.x, 1e-9); assertEquals(0.5, a.opacity, 1e-9)
        // a speed curve: the source time comes from the curve
        val curved = c.copy(speedCurve = listOf(SpeedPoint(0.0, 1.0), SpeedPoint(1.0, 1.0)))
        assertEquals(curved.retime.source(1.0), ClipPlacement.at(curved, 1.0).source, 1e-9)
    }

    @Test fun keyframeEdits() {
        // no keyframes: the fixed look changes
        val moved = clip.applyingLook(3.0) { it.copy(transform = it.transform.copy(x = 0.2)) }
        assertEquals(0.2, moved.transform.x, 0.0); assertTrue(moved.keyframes.isEmpty())
        // the diamond adds one at the playhead (local 0.5 s = source 3 s) and removes it again
        val keyed = moved.togglingKeyframe(0.5)
        assertEquals(1, keyed.keyframes.size); assertEquals(3.0, keyed.keyframes[0].t, 1e-9)
        assertEquals(0, keyed.keyframeIndex(0.51)); assertEquals(-1, keyed.keyframeIndex(1.0))
        // with keyframes, a change elsewhere makes a new one there; at a keyframe it changes that one
        val two = keyed.applyingLook(5.0) { it.copy(transform = it.transform.copy(x = 0.9)) }
        assertEquals(listOf(3.0, 5.0), two.keyframes.map { it.t })
        val same = two.applyingLook(3.01) { it.copy(opacity = 0.5) }
        assertEquals(2, same.keyframes.size); assertEquals(0.5, same.keyframes[0].look.opacity, 0.0)
        val back = keyed.togglingKeyframe(0.5)
        assertTrue(back.keyframes.isEmpty()); assertEquals(0.2, back.transform.x, 0.0)
    }

    @Test fun fillFoldsTheOldMode() {
        val k = ClipPlacement.fillScale(16.0 / 9, 9.0 / 16)
        val filled = clip.copy(transform = ClipTransform(x = 0.3, rotation = 1.0)).fitted(true, 3.0, 9.0 / 16)
        assertEquals(ClipTransform(scale = k), filled.transform)
        // an old clip in "fill" mode: its keyframes keep their framing, the one at the playhead fits
        val old = clip.copy(fill = true, keyframes = listOf(Keyframe(t = 2.0, look = Look(ClipTransform(scale = 1.0))),
                                                            Keyframe(t = 6.0, look = Look(ClipTransform(scale = 2.0)))))
        val fit = old.fitted(false, 2.0, 9.0 / 16)
        assertFalse(fit.fill)
        assertEquals(1.0, fit.keyframes[0].look.transform.scale, 1e-9)
        assertEquals(2.0 * k, fit.keyframes[1].look.transform.scale, 1e-9)
    }
}
