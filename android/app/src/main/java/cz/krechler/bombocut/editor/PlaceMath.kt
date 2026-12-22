// The math behind the Transform panel and the fingers on the preview, ported from Bombocut/Model/Models.swift
// (ClipTransform onCanvas / anchorOnCanvas / moved), Model/Card3D.swift and Editor/TransformEdits.swift (withAnchor,
// anchored): screen points, y down. A placed picture is stretched, scaled and turned around its anchor, moved from the
// canvas middle and, with a 3D turn, seen as a card. Pure numbers, so the panel, the outline and the tests agree.
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.ClipTransform
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/** A point on the screen (or the picture). */
data class Pt(val x: Double, val y: Double)

/** A flat move / turn / scale, x' = a x + c y + tx, y' = b x + d y + ty (iOS CGAffineTransform). */
data class Affine(val a: Double = 1.0, val b: Double = 0.0, val c: Double = 0.0, val d: Double = 1.0, val tx: Double = 0.0, val ty: Double = 0.0) {
    /** This one first, then `n` (iOS concatenating). */
    fun then(n: Affine) = Affine(a * n.a + b * n.c, a * n.b + b * n.d, c * n.a + d * n.c, c * n.b + d * n.d,
                                 tx * n.a + ty * n.c + n.tx, tx * n.b + ty * n.d + n.ty)
    fun apply(p: Pt) = Pt(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty)
    val zoom: Double get() = hypot(a, b)
    val turn: Double get() = atan2(b, a)
    fun inverted(): Affine {
        val det = a * d - b * c
        if (abs(det) < 1e-12) return this
        return Affine(d / det, -b / det, -c / det, a / det, (c * ty - d * tx) / det, (b * tx - a * ty) / det)
    }
    companion object {
        fun move(x: Double, y: Double) = Affine(tx = x, ty = y)
        fun scale(x: Double, y: Double = x) = Affine(a = x, d = y)
        fun turn(r: Double) = Affine(cos(r), sin(r), -sin(r), cos(r))
        /** Two fingers: they were around `from`, are now around `to`, `spread` times as far apart and turned by `twist`. */
        fun fingers(from: Pt, to: Pt, spread: Double, twist: Double) =
            move(-from.x, -from.y).then(scale(spread)).then(turn(twist)).then(move(to.x, to.y))
    }
}

/** A picture turned in 3D, seen by a camera in front of the canvas middle (iOS Card3D): [x y 1] * m. */
class TurnedCard private constructor(private val m: DoubleArray, val front: Boolean) {
    fun weight(p: Pt) = p.x * m[2] + p.y * m[5] + m[8]
    fun apply(p: Pt): Pt {
        val w = maxOf(weight(p), 1e-6)
        return Pt((p.x * m[0] + p.y * m[3] + m[6]) / w, (p.x * m[1] + p.y * m[4] + m[7]) / w)
    }
    /** All points are well in front of the camera (the picture can be drawn). */
    fun visible(pts: List<Pt>) = pts.all { weight(it) > 0.05 }

    companion object {
        fun distance(perspective: Double, long: Double) = long * (1 + 4 * (1 - perspective.coerceIn(0.0, 1.0)))

        /** null when the placement has no 3D part. `A`: the anchor on the canvas. */
        fun of(t: ClipTransform, A: Pt, w: Double, h: Double): TurnedCard? {
            if (!Place.has3D(t) || w <= 0 || h <= 0) return null
            val long = maxOf(w, h)
            val D = distance(t.perspective ?: 0.5, long)
            val dz = minOf((t.depth ?: 0.0) * long, D * 0.8)
            val r = rotation(t)
            val cx = w / 2; val cy = h / 2
            // X = D Qx - cx Qz, Y = D Qy - cy Qz, W = D - Qz with Q = R (P - A) + (A, dz)
            val a1 = D * r[0] - cx * r[6]; val b1 = D * r[1] - cx * r[7]
            val a2 = D * r[3] - cy * r[6]; val b2 = D * r[4] - cy * r[7]
            val a3 = -r[6]; val b3 = -r[7]
            val c1 = D * A.x - cx * dz; val c2 = D * A.y - cy * dz; val c3 = D - dz
            val m = doubleArrayOf(a1 / D, a2 / D, a3 / D, b1 / D, b2 / D, b3 / D,
                                  (c1 - a1 * A.x - b1 * A.y) / D, (c2 - a2 * A.x - b2 * A.y) / D, (c3 - a3 * A.x - b3 * A.y) / D)
            val front = r[2] * (cx - A.x) + r[5] * (cy - A.y) + r[8] * (D - dz) > 0
            return TurnedCard(m, front)
        }

        /** R = roll * tiltY * tiltX (tilt X first), row-major 3 x 3, y down, z towards the viewer. */
        fun rotation(t: ClipTransform): DoubleArray {
            val tx = t.tiltX ?: 0.0; val ty = t.tiltY ?: 0.0; val tz = t.roll ?: 0.0
            val rx = doubleArrayOf(1.0, 0.0, 0.0, 0.0, cos(tx), -sin(tx), 0.0, sin(tx), cos(tx))
            val ry = doubleArrayOf(cos(ty), 0.0, sin(ty), 0.0, 1.0, 0.0, -sin(ty), 0.0, cos(ty))
            val rz = doubleArrayOf(cos(tz), -sin(tz), 0.0, sin(tz), cos(tz), 0.0, 0.0, 0.0, 1.0)
            return mul(rz, mul(ry, rx))
        }

        fun mul(a: DoubleArray, b: DoubleArray) = DoubleArray(9) { n ->
            val i = n / 3; val j = n % 3
            a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j]
        }

        /** The three angles (tilt X, tilt Y, roll) of a matrix made by `rotation`. */
        fun angles(r: DoubleArray): Triple<Double, Double, Double> {
            val ty = asin((-r[6]).coerceIn(-1.0, 1.0))
            if (abs(cos(ty)) > 1e-4) return Triple(atan2(r[7], r[8]), ty, atan2(r[3], r[0]))
            // straight edge-on: tilt X and roll turn the same way, keep it all in tilt X
            return Triple(atan2(-r[5], r[4]), ty, 0.0)
        }

        private fun axisAngle(x: Double, y: Double, z: Double, angle: Double): DoubleArray {
            val c = cos(angle); val s = sin(angle); val k = 1 - c
            return doubleArrayOf(c + x * x * k, x * y * k - z * s, x * z * k + y * s,
                                 y * x * k + z * s, c + y * y * k, y * z * k - x * s,
                                 z * x * k - y * s, z * y * k + x * s, c + z * z * k)
        }

        /** A trackball drag on a ball of radius `radius`: the picture turns around the axis across the drag. The new
         *  angles keep the nearest turn to the old ones, so keyframes between them don't spin the long way round. */
        fun rolled(t: ClipTransform, dx: Double, dy: Double, radius: Double): ClipTransform {
            val len = hypot(dx, dy)
            if (len <= 0.01 || radius <= 1) return t
            val (x, y, z) = angles(mul(axisAngle(dy / len, -dx / len, 0.0, -len / radius), rotation(t)))
            return t.copy(tiltX = nearest(x, t.tiltX ?: 0.0), tiltY = y, roll = nearest(z, t.roll ?: 0.0))
        }

        /** `v` moved by whole turns to sit nearest `ref`. */
        fun nearest(v: Double, ref: Double) = v + Math.round((ref - v) / (2 * PI)) * 2 * PI
    }
}

/** A placement on a canvas `w` x `h`, for a picture `bw` x `bh` before scale. */
object Place {
    fun has3D(t: ClipTransform) = abs(t.tiltX ?: 0.0) > 1e-4 || abs(t.tiltY ?: 0.0) > 1e-4 || abs(t.roll ?: 0.0) > 1e-4 || abs(t.depth ?: 0.0) > 1e-4
    fun anchored(t: ClipTransform) = abs(t.anchorX ?: 0.0) > 1e-4 || abs(t.anchorY ?: 0.0) > 1e-4

    /** Values at their defaults are left out, the way iOS writes a placement (an old project stays small). */
    fun tidy(t: ClipTransform): ClipTransform = t.copy(
        stretchX = t.stretchX?.takeIf { it != 1.0 }, stretchY = t.stretchY?.takeIf { it != 1.0 },
        anchorX = t.anchorX?.takeIf { it != 0.0 }, anchorY = t.anchorY?.takeIf { it != 0.0 },
        tiltX = t.tiltX?.takeIf { it != 0.0 }, tiltY = t.tiltY?.takeIf { it != 0.0 }, roll = t.roll?.takeIf { it != 0.0 },
        perspective = t.perspective?.takeIf { it != 0.5 }, depth = t.depth?.takeIf { it != 0.0 }, hideBack = t.hideBack?.takeIf { it })

    /** The flat placement back at its start, the 3D turn kept (iOS Reset on the Transform tab). */
    fun flatReset(t: ClipTransform) = ClipTransform(tiltX = t.tiltX, tiltY = t.tiltY, roll = t.roll, perspective = t.perspective, depth = t.depth, hideBack = t.hideBack)
    /** The 3D turn gone, the flat placement kept (iOS Reset on the 3D tab). */
    fun turnReset(t: ClipTransform) = t.copy(tiltX = null, tiltY = null, roll = null, perspective = null, depth = null, hideBack = null)

    private fun anchor(t: ClipTransform, bw: Double, bh: Double) = Pt((t.anchorX ?: 0.0) * bw, (t.anchorY ?: 0.0) * bh)

    /** Stretch, scale and turn without the pivot. */
    private fun linear(t: ClipTransform) = Affine.scale(t.scale * t.sx, t.scale * t.sy).then(Affine.turn(t.rotation))

    /** The whole flat placement: a picture centered on 0, 0 to the canvas. */
    fun onCanvas(t: ClipTransform, bw: Double, bh: Double, w: Double, h: Double): Affine {
        val a = anchor(t, bw, bh)
        return Affine.move(-a.x, -a.y).then(linear(t)).then(Affine.move(a.x + w / 2 + t.x * w, a.y + h / 2 + t.y * h))
    }

    /** Where the anchor sits on the canvas. */
    fun anchorOnCanvas(t: ClipTransform, bw: Double, bh: Double, w: Double, h: Double): Pt {
        val a = anchor(t, bw, bh)
        return Pt(w / 2 + t.x * w + a.x, h / 2 + t.y * h + a.y)
    }

    fun card(t: ClipTransform, bw: Double, bh: Double, w: Double, h: Double) = TurnedCard.of(t, anchorOnCanvas(t, bw, bh, w, h), w, h)

    /** Fingers moved the picture by `g`: the anchor's point on screen follows it, scale and angle take its own. */
    fun moved(t: ClipTransform, g: Affine, bw: Double, bh: Double, w: Double, h: Double): ClipTransform {
        val a = anchor(t, bw, bh)
        val p = g.apply(anchorOnCanvas(t, bw, bh, w, h))
        return t.copy(x = (p.x - a.x - w / 2) / maxOf(w, 1.0), y = (p.y - a.y - h / 2) / maxOf(h, 1.0),
                      scale = (t.scale * g.zoom).coerceIn(0.05, 20.0), rotation = t.rotation + g.turn)
    }

    /** The anchor moved to (ax, ay), the picture staying where it is on screen (the offset makes up for it). */
    fun withAnchor(t: ClipTransform, ax: Double, ay: Double, bw: Double, bh: Double, w: Double, h: Double): ClipTransform {
        val a0 = anchor(t, bw, bh)
        val n = t.copy(anchorX = ax, anchorY = ay)
        val a1 = anchor(n, bw, bh)
        val d = Pt(a1.x - a0.x, a1.y - a0.y)
        val ld = linear(t).apply(d)
        // o' = o + (L - I)(a' - a)
        return n.copy(x = t.x + (ld.x - d.x) / maxOf(w, 1.0), y = t.y + (ld.y - d.y) / maxOf(h, 1.0))
    }

    /** The anchor moved under the screen point `p`, the picture staying put. */
    fun anchoredAt(t: ClipTransform, p: Pt, bw: Double, bh: Double, w: Double, h: Double): ClipTransform {
        val a = anchor(t, bw, bh)
        val pivot = anchorOnCanvas(t, bw, bh, w, h)
        val local = linear(t).inverted().apply(Pt(p.x - pivot.x, p.y - pivot.y))
        return withAnchor(t, ((a.x + local.x) / maxOf(bw, 1.0)).coerceIn(-1.0, 1.0), ((a.y + local.y) / maxOf(bh, 1.0)).coerceIn(-1.0, 1.0), bw, bh, w, h)
    }

    /** The picture's corners as it shows, 3D turn included (top left, top right, bottom right, bottom left). */
    fun corners(t: ClipTransform, bw: Double, bh: Double, w: Double, h: Double): List<Pt> {
        val m = onCanvas(t, bw, bh, w, h)
        val pts = listOf(Pt(-bw / 2, -bh / 2), Pt(bw / 2, -bh / 2), Pt(bw / 2, bh / 2), Pt(-bw / 2, bh / 2)).map(m::apply)
        val card = card(t, bw, bh, w, h) ?: return pts
        return if (card.visible(pts)) pts.map(card::apply) else pts
    }

    /** A point inside the outline, or within `pad` of its sides. */
    fun inside(p: Pt, quad: List<Pt>, pad: Double): Boolean {
        if (quad.size < 3) return false
        var inside = false
        var j = quad.size - 1
        for (i in quad.indices) {
            val a = quad[i]; val b = quad[j]
            if ((a.y > p.y) != (b.y > p.y) && p.x < a.x + (p.y - a.y) / (b.y - a.y) * (b.x - a.x)) inside = !inside
            j = i
        }
        if (inside) return true
        for (i in quad.indices) {
            val a = quad[i]; val b = quad[(i + 1) % quad.size]
            val dx = b.x - a.x; val dy = b.y - a.y
            val u = (((p.x - a.x) * dx + (p.y - a.y) * dy) / maxOf(dx * dx + dy * dy, 1e-9)).coerceIn(0.0, 1.0)
            if (hypot(p.x - (a.x + u * dx), p.y - (a.y + u * dy)) <= pad) return true
        }
        return false
    }
}
