// Where a picture lands on the canvas (iOS FrameCompositor.placement / turned, OverlayRenderer's placement): one map from
// the upright picture's pixels to the canvas, in pixels with y down, worked out the same way as on the iPhone: fitted into
// the canvas (or covering it, or into a layer's box), mirrored, stretched, scaled and turned around its anchor, moved,
// Track's correction, the 3D turn, and last its way in / out. The renderer (Stage) draws through its inverse.
package cz.krechler.bombocut.model

import kotlin.math.ceil
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min

/**
 * 3 x 3 maps in the row-vector form [x y 1] * m, row by row (like Card3D.m): `then(p, q)` is p first, then q.
 */
object Place {
    val identity: DoubleArray get() = doubleArrayOf(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0)
    /** x' = a x + c y + e, y' = b x + d y + f. */
    fun affine(a: Double, b: Double, c: Double, d: Double, e: Double, f: Double) = doubleArrayOf(a, b, 0.0, c, d, 0.0, e, f, 1.0)
    fun then(p: DoubleArray, q: DoubleArray): DoubleArray = Card3D.mul(p, q)
    fun move(dx: Double, dy: Double) = affine(1.0, 0.0, 0.0, 1.0, dx, dy)
    fun scale(sx: Double, sy: Double) = affine(sx, 0.0, 0.0, sy, 0.0, 0.0)

    /** Where a point goes (null behind the camera). */
    fun apply(m: DoubleArray, x: Double, y: Double): Pair<Double, Double>? {
        val w = x * m[2] + y * m[5] + m[8]
        if (w <= 1e-9) return null
        return (x * m[0] + y * m[3] + m[6]) / w to (x * m[1] + y * m[4] + m[7]) / w
    }

    /** The true inverse (a point's weight comes out as 1 / the weight it had, so its sign says if it was in front). */
    fun inverse(m: DoubleArray): DoubleArray? {
        val a = m[4] * m[8] - m[5] * m[7]; val b = m[5] * m[6] - m[3] * m[8]; val c = m[3] * m[7] - m[4] * m[6]
        val det = m[0] * a + m[1] * b + m[2] * c
        if (!det.isFinite() || kotlin.math.abs(det) < 1e-15) return null
        return doubleArrayOf(a / det, (m[2] * m[7] - m[1] * m[8]) / det, (m[1] * m[5] - m[2] * m[4]) / det,
                             b / det, (m[0] * m[8] - m[2] * m[6]) / det, (m[2] * m[3] - m[0] * m[5]) / det,
                             c / det, (m[1] * m[6] - m[0] * m[7]) / det, (m[0] * m[4] - m[1] * m[3]) / det)
    }

    /** Pixels (y down) of a picture w x h to its device coordinates (-1..1, y up), and back. */
    private fun toDevice(w: Double, h: Double) = affine(2 / w, 0.0, 0.0, -2 / h, -1.0, 1.0)
    private fun fromDevice(w: Double, h: Double) = affine(w / 2, 0.0, 0.0, -h / 2, w / 2, h / 2)

    /** A flat map as a device-coordinates matrix in column form (ClipPlacement.values' form). */
    fun device(m: DoubleArray, w: Double, h: Double, W: Double, H: Double): DoubleArray {
        val t = then(then(fromDevice(w, h), m), toDevice(W, H))
        return doubleArrayOf(t[0], t[3], t[6], t[1], t[4], t[7], 0.0, 0.0, 1.0)
    }

    /** A canvas correction in device coordinates (ClipFollow.correction) as a map of canvas pixels. */
    private fun canvasMap(v: DoubleArray, W: Double, H: Double): DoubleArray =
        then(then(toDevice(W, H), affine(v[0], v[3], v[1], v[4], v[2], v[5])), fromDevice(W, H))

    /** iOS stabT on a picture w x h: zoom and turn around the middle, the shift, the one zoom that hides the edges. */
    fun stab(p: StabPose, w: Double, h: Double): DoubleArray {
        val k = exp(p.z)
        val c = kotlin.math.cos(p.a); val s = kotlin.math.sin(p.a)
        // the turn is counter-clockwise with y up
        val turn = affine(k * c, -k * s, k * s, k * c, 0.0, 0.0)
        return then(then(then(then(move(-w / 2, -h / 2), turn), move(p.x * w, -p.y * h)), scale(p.crop, p.crop)), move(w / 2, h / 2))
    }

    /** How many times bigger a picture w x h (its pixels squeezed `desqueeze` times) shows on the canvas at scale 1. */
    fun fit(w: Double, h: Double, W: Double, H: Double, fill: Boolean, desqueeze: Double = 1.0): Double {
        val sx = W / max(w * max(desqueeze, 0.01), 1e-6); val sy = H / max(h, 1e-6)
        return if (fill) max(sx, sy) else min(sx, sy)
    }

    /** A placed picture: `map` its pixels to canvas pixels; null: nothing of it shows (its back is hidden, or it reaches
     *  behind the camera). `flat`: the map before the 3D turn. */
    class Placed(val map: DoubleArray, val flat: DoubleArray)

    /**
     * @param w,h the upright picture; @param s how much it grows at scale 1 (`fit`, a layer's box, 1 for a text)
     * @param stab the stabilization already in the picture (Track measures through it)
     * @param anim the way in / out: around the canvas middle, over everything else
     */
    fun placed(w: Double, h: Double, s: Double, t: ClipTransform, W: Double, H: Double, flipX: Boolean = false, flipY: Boolean = false,
               desqueeze: Double = 1.0, stab: StabPose? = null, follow: Follow? = null, anim: Pose? = null): Placed? {
        val d = max(desqueeze, 0.01)
        val bw = w * s * d; val bh = h * s
        val c = t.onCanvas(bw, bh, W, H)
        var m = then(then(scale(s * d, s), move(-bw / 2, -bh / 2)), scale(if (flipX) -1.0 else 1.0, if (flipY) -1.0 else 1.0))
        m = then(m, affine(c[0], c[1], c[2], c[3], c[4], c[5]))
        if (follow != null && follow.mode != FollowMode.off) {
            val stabM = stab?.let { device(stab(it, w, h), w, h, w, h) }
            m = then(m, canvasMap(ClipFollow.correction(follow, device(m, w, h, W, H), doubleArrayOf(1.0, 0.0, 0.0, 0.0, 1.0, 0.0, 0.0, 0.0, 1.0), stabM), W, H))
        }
        val flat = m
        if (t.has3D) {
            // the anchor on the picture itself, mirrored with it
            val ax = w / 2 + (t.anchorX ?: 0.0) * w * (if (flipX) -1 else 1)
            val ay = h / 2 + (t.anchorY ?: 0.0) * h * (if (flipY) -1 else 1)
            val a = apply(m, ax, ay) ?: return null
            Card3D.of(t, a.first, a.second, W, H)?.let { card ->
                if (!card.front && t.hideBack == true) return null
                val pts = listOf(0.0 to 0.0, w to 0.0, w to h, 0.0 to h).map { (x, y) -> apply(flat, x, y) ?: return null }
                if (!card.visible(pts)) return null
                m = then(m, card.m)
            }
        }
        if (anim != null && (anim.dx != 0.0 || anim.dy != 0.0 || anim.scale != 1.0)) m = then(m, pose(anim.dx, anim.dy, anim.scale, W, H))
        return Placed(m, flat)
    }

    /** A whole canvas picture scaled around the canvas middle, then moved by canvas fractions (+ = right / down). */
    fun pose(dx: Double, dy: Double, scale: Double, W: Double, H: Double): DoubleArray =
        affine(scale, 0.0, 0.0, scale, W / 2 - scale * W / 2 + dx * W, H / 2 - scale * H / 2 + dy * H)

    /**
     * The moments one frame's open shutter is looked at (iOS shutterTimes): the shutter angle of a 30 fps frame around
     * `local`, as many as the move has pixels for (`pixels`: how far the picture moves between two moments).
     */
    fun shutterTimes(local: Double, shutter: Double, preview: Boolean, pixels: (Double, Double) -> Double): List<Double> {
        val open = (1.0 / 30) * shutter.coerceIn(0.0, 360.0) / 360
        if (open <= 0.0001) return listOf(local)
        val a = local - open / 2; val b = local + open / 2
        val far = pixels(a, local) + pixels(local, b)
        val n = if (preview) ceil(far / 4).toInt().plus(1).coerceIn(3, 16) else ceil(far / 1.5).toInt().plus(1).coerceIn(7, 64)
        return (0 until n).map { a + open * it / (n - 1) }
    }

    /** How far a picture moves between two placements, in pixels (iOS: the shift, and the turn and zoom at the corners). */
    fun moved(a: ClipTransform, b: ClipTransform, W: Double, H: Double): Double =
        hypot((b.x - a.x) * W, (b.y - a.y) * H) + (kotlin.math.abs(b.rotation - a.rotation) + kotlin.math.abs(b.scale - a.scale)) * hypot(W, H) / 2
}
