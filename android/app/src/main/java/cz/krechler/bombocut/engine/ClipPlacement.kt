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

    /** a x b for row-major 3 x 3 matrices (b goes first, then a). */
    fun times(a: FloatArray, b: FloatArray): FloatArray = FloatArray(9) { i ->
        val r = i / 3; val c = i % 3
        a[r * 3] * b[c] + a[r * 3 + 1] * b[3 + c] + a[r * 3 + 2] * b[6 + c]
    }
}
