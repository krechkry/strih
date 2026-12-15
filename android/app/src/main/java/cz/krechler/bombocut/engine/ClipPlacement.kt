// A clip's own transform on the canvas (iOS: CompositionBuilder's layer instruction from ClipTransform): moved,
// scaled and turned after it is fitted into the canvas. Media3 applies the matrix to normalized device
// coordinates (-1..1, y up), so the turn is corrected for the canvas' shape to stay a true rotation.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.steps
import cz.krechler.bombocut.model.shake
import cz.krechler.bombocut.model.first
import androidx.media3.effect.MatrixTransformation
import cz.krechler.bombocut.model.ClipTransform
import kotlin.math.cos
import kotlin.math.sin

object ClipPlacement {
    /** The 3 x 3 matrix, row by row (a, b, c, d, e, f, 0, 0, 1), for a canvas of w x h. iOS: x / y are fractions of
     *  the canvas, + = right / down; rotation in radians, + = clockwise. */
    fun values(t: ClipTransform, w: Int, h: Int): FloatArray {
        val sc = t.scale
        val c = cos(t.rotation)
        val s = sin(t.rotation)
        val hw = h.toDouble() / w
        val wh = w.toDouble() / h
        // stretch on the picture's own axes, before the turn
        val sx = t.sx
        val sy = t.sy
        return floatArrayOf(
            (sc * c * sx).toFloat(), (sc * s * sy * hw).toFloat(), (2 * t.x).toFloat(),
            (-sc * s * sx * wh).toFloat(), (sc * c * sy).toFloat(), (-2 * t.y).toFloat(),
            0f, 0f, 1f,
        )
    }

    /** The effect for a clip whose own local time 0 sits at timeline second `start`: its keyframed move / zoom /
     *  turn follows the frame's timeline time (Media3 gives the effects timeline time, checked 2026-12-02), a
     *  clip without moving keyframes gets the plain one. In a Stack (starting at `stackStart`) the Stack's own
     *  placement goes on top, keyframes too. */
    fun effect(c0: cz.krechler.bombocut.model.Clip, start: Double, w: Int, h: Int,
               stack0: cz.krechler.bombocut.model.ClipStack? = null, stackStart: Double = 0.0, stackLength: Double = 0.0,
               framing: java.util.UUID? = null): MatrixTransformation? {
        // AutoZoom being framed (its panel open, the preview only): the picture without it, the frames drawn over it
        val c = if (framing != null && c0.id == framing) c0.copy(autoZoom = null) else c0
        val stack = if (framing != null && stack0?.id == framing) stack0.copy(autoZoom = null) else stack0
        val moves = c.keyframes.size >= 2 && c.keyframes.map { it.look.transform }.distinct().size > 1 || c.autoZoom != null
        val shake = c.fxs.shake
        val held = c.fxs.steps
        val stackMoves = stack != null && stack.keyframes.size >= 2 && stack.keyframes.map { it.look.transform }.distinct().size > 1
        // the Stack's own AutoZoom, Stabilize and Track work on its whole picture (the canvas), like iOS StackStore
        val stackStab = stack?.stabilization?.curve(w.toDouble() / maxOf(h, 1))
        val stackTrack = stack?.tracking?.curve()
        val stackLive = stack != null && (stackMoves || stack.autoZoom != null || stackStab != null || stackTrack != null)
        val stackStill = stack?.takeIf { !stackLive }?.look(0.0)?.transform?.takeIf { !it.isIdentity }
        // Track: the subject followed through the clip (iOS FrameCompositor.following)
        val track = c.tracking?.curve()
        // the clip's own way in / out (iOS: after its placement, around the canvas middle), then the Stack's
        val anim = !c.anim.isNone || stack?.anim?.isNone == false
        if (!moves && shake == null && !stackLive && stackStill == null && track == null && !anim) return effect(c.look(c.inPoint).transform, w, h)
        val m = android.graphics.Matrix()
        val aspect = w.toDouble() / maxOf(h, 1)
        val srcAspect = c.aspect ?: (16.0 / 9)
        val fit = cz.krechler.bombocut.model.ClipFollow.fit(srcAspect, aspect, c.fill)
        val stabCurve = c.stabilization?.curve(srcAspect)
        val fixed = if (!moves && shake == null && !stackLive && track == null && !anim) {
            // nothing moves: one matrix
            times(values(stackStill!!, w, h), values(c.look(c.inPoint).transform, w, h))
        } else null
        return MatrixTransformation { us ->
            if (fixed != null) { m.setValues(fixed); return@MatrixTransformation m }
            val now = us / 1_000_000.0
            // Stop Motion / Slow Shutter: the keyframes read at the held moment (iOS Prepared.heldT)
            val local = (now - start).coerceIn(0.0, c.duration).let { l -> held?.held(l) ?: l }
            var t = if (moves) c.look(c.retime.source(local)).transform else c.look(c.inPoint).transform
            // AutoZoom (iOS FrameCompositor): from the first frame's framing to the last one's
            c.autoZoom?.let { z -> t = z.apply(t, local / maxOf(c.duration, 0.01)) }
            // Camera Shake (iOS FXRenderer.shaken): the shake at this moment of the clip on top of its placement
            if (shake != null) t = cz.krechler.bombocut.model.ShakeMotion.shaken(t, shake, local, aspect)
            var v = values(t, w, h)
            if (track != null) {
                val src = c.retime.source(local)
                val stab = stabCurve?.let { stabValues(it.pose(src), srcAspect).map { x -> x.toDouble() }.toDoubleArray() }
                val corr = cz.krechler.bombocut.model.ClipFollow.correction(track.follow(src), fit, v.map { it.toDouble() }.toDoubleArray(), stab)
                v = times(corr.map { it.toFloat() }.toFloatArray(), v)
            }
            if (!c.anim.isNone) v = times(animValues(c.anim.pose(local, c.duration), w, h), v)
            if (stack != null) v = stackOn(v, stack, maxOf(0.0, now - stackStart), stackLength, stackMoves, stackStab, stackTrack, w, h)
            m.setValues(v)
            m
        }
    }

    /** Only the Stack's placement (keyframes, AutoZoom, Stabilize, Track) on its picture that is already on the
     *  canvas: used when the Stack is cropped, so the crop sits between the clip's placement and the Stack's. */
    fun stackEffect(stack0: cz.krechler.bombocut.model.ClipStack, stackStart: Double, stackLength: Double, w: Int, h: Int,
                    framing: java.util.UUID? = null): MatrixTransformation {
        val stack = if (framing != null && stack0.id == framing) stack0.copy(autoZoom = null) else stack0
        val moves = stack.keyframes.size >= 2 && stack.keyframes.map { it.look.transform }.distinct().size > 1
        val stab = stack.stabilization?.curve(w.toDouble() / maxOf(h, 1))
        val track = stack.tracking?.curve()
        val id = floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
        val m = android.graphics.Matrix()
        return MatrixTransformation { us ->
            m.setValues(stackOn(id, stack, maxOf(0.0, us / 1_000_000.0 - stackStart), stackLength, moves, stab, track, w, h))
            m
        }
    }

    /** The Stack's own placement on the composed clip `v` at Stack time `local`: its stabilization (on the canvas),
     *  its keyframed transform with AutoZoom, then Track's correction (iOS StackStore / FrameCompositor.following). */
    fun stackOn(v: FloatArray, stack: cz.krechler.bombocut.model.ClipStack, local: Double, length: Double, moves: Boolean,
                stab: cz.krechler.bombocut.model.StabCurve?, track: cz.krechler.bombocut.model.TrackCurve?, w: Int, h: Int): FloatArray {
        var out = v
        val stabM = stab?.let { stabValues(it.pose(local), w.toDouble() / maxOf(h, 1)) }
        if (stabM != null) out = times(stabM, out)
        var st = if (moves) stack.look(local).transform else stack.look(0.0).transform
        stack.autoZoom?.let { z -> st = z.apply(st, local / maxOf(length, 0.01)) }
        val place = values(st, w, h)
        if (!st.isIdentity) out = times(place, out)
        if (track != null) {
            val id = doubleArrayOf(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0)
            val corr = cz.krechler.bombocut.model.ClipFollow.correction(track.follow(local), id, place.map { it.toDouble() }.toDoubleArray(),
                                                                         stabM?.map { it.toDouble() }?.toDoubleArray())
            out = times(corr.map { it.toFloat() }.toFloatArray(), out)
        }
        if (!stack.anim.isNone) out = times(animValues(stack.anim.pose(local.coerceIn(0.0, maxOf(length, 0.0)), maxOf(length, 0.01)), w, h), out)
        return out
    }

    /** A way in / out's move and zoom on the canvas (iOS: scaled around the middle, then shifted; + = right / down). */
    fun animValues(p: cz.krechler.bombocut.model.Pose, w: Int, h: Int): FloatArray =
        values(ClipTransform(x = p.dx, y = p.dy, scale = p.scale), w, h)

    /** iOS FrameCompositor.placement's `stab` on the upright source frame, in Media3's normalized device coordinates
     *  (-1..1, y up, the frame's own shape `aspect` = width / height): zoom e^z and turn a around the middle, shift by
     *  (x, y) frame fractions, then the clip's one zoom `crop` that hides the edges. Row by row like `values`. */
    fun stabValues(p: cz.krechler.bombocut.model.StabPose, aspect: Double): FloatArray {
        val k = p.crop * kotlin.math.exp(p.z)
        val c = cos(p.a); val s = sin(p.a)
        val a = maxOf(aspect, 1e-6)
        return floatArrayOf(
            (k * c).toFloat(), (-k * s / a).toFloat(), (2 * p.crop * p.x).toFloat(),
            (k * s * a).toFloat(), (k * c).toFloat(), (2 * p.crop * p.y).toFloat(),
            0f, 0f, 1f,
        )
    }

    /** The clip's stabilization as an effect on its own footage (before it is fitted to the canvas), the pose at the
     *  frame's source time; null without a measured path. */
    fun stabEffect(c: cz.krechler.bombocut.model.Clip, start: Double): MatrixTransformation? {
        val aspect = c.aspect ?: (16.0 / 9)
        val curve = c.stabilization?.curve(aspect) ?: return null
        val rt = c.retime
        val m = android.graphics.Matrix()
        return MatrixTransformation { us ->
            val local = (us / 1_000_000.0 - start).coerceIn(0.0, c.duration)
            m.setValues(stabValues(curve.pose(rt.source(local)), aspect))
            m
        }
    }

    /**
     * A video layer's stabilization and subject tracking baked into its own picture (iOS 21 OverlayStore.reframe):
     * reframed inside a frame of the same size, as a clip would be on a canvas of the footage's own shape. Goes on the
     * raw footage before the crop, the mask and the layer's placement, so the layer itself stays where it is placed or
     * pinned (no fight with Track, iOS 19). Null: nothing to reframe.
     */
    fun layerReframe(o: cz.krechler.bombocut.model.Overlay): MatrixTransformation? {
        if (!o.kind.isVideo) return null
        val aspect = o.aspect ?: (16.0 / 9)
        val stab = o.stabilization?.curve(aspect)
        val track = o.tracking?.curve()
        if (stab == null && track == null) return null
        val m = android.graphics.Matrix()
        return MatrixTransformation { us -> m.setValues(layerReframeValues(o, us / 1_000_000.0, aspect, stab, track)); m }
    }

    /** The reframe at timeline time t (row-major 3 x 3 on the footage's own frame). */
    fun layerReframeValues(o: cz.krechler.bombocut.model.Overlay, t: Double, aspect: Double, stab: cz.krechler.bombocut.model.StabCurve?,
                           track: cz.krechler.bombocut.model.TrackCurve?): FloatArray {
        val src = o.sourceTime(t)
        val id = doubleArrayOf(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0)
        val stabM = stab?.let { stabValues(it.pose(src), aspect) }
        var v = stabM ?: floatArrayOf(1f, 0f, 0f, 0f, 1f, 0f, 0f, 0f, 1f)
        if (track != null) {
            val corr = cz.krechler.bombocut.model.ClipFollow.correction(track.follow(src), id, id, stabM?.map { it.toDouble() }?.toDoubleArray())
            v = times(corr.map { it.toFloat() }.toFloatArray(), v)
        }
        return v
    }

    /** a x b for row-major 3 x 3 matrices (b goes first, then a). */
    fun times(a: FloatArray, b: FloatArray): FloatArray = FloatArray(9) { i ->
        val r = i / 3; val c = i % 3
        a[r * 3] * b[c] + a[r * 3 + 1] * b[3 + c] + a[r * 3 + 2] * b[6 + c]
    }

    /** The effect for a clip's transform, or null when it is left as fitted. */
    fun effect(t: ClipTransform, w: Int, h: Int): MatrixTransformation? {
        if (t.isIdentity) return null
        val v = values(t, w, h)
        val m = android.graphics.Matrix().apply { setValues(v) }
        return MatrixTransformation { m }
    }
}
