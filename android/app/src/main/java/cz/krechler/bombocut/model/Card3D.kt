// Ported 1:1 from Bombocut/Engine/Card3D.swift: the 3D turn of a placed picture (the Transform panel's 3D tab). The
// flat, placed picture is a card in a plane, turned around its anchor (tilt X, tilt Y, roll), moved in depth and seen
// through a pin-hole camera in front of the canvas middle. All of it is one plane-to-plane map, so the renderer and the
// outlines on the preview draw exactly the same picture.
package cz.krechler.bombocut.model

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.asin
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.round
import kotlin.math.sin

/** Canvas points, y down, z towards the viewer. The matrix is in the row-vector form [x y 1] * m, row by row. */
class Card3D(val m: DoubleArray, /** The picture's own side faces the camera (false: the back is seen, mirrored). */ val front: Boolean,
             /** The camera's distance from the canvas (points). */ val distance: Double) {

    /** The homogeneous weight of a point (<= 0: behind the camera). */
    fun weight(x: Double, y: Double): Double = x * m[2] + y * m[5] + m[8]

    /** Where a point of the flat, placed picture shows. */
    fun apply(x: Double, y: Double): Pair<Double, Double> {
        val w = max(weight(x, y), 1e-6)
        return (x * m[0] + y * m[3] + m[6]) / w to (x * m[1] + y * m[4] + m[7]) / w
    }

    /** All points are well in front of the camera (the picture can be drawn). */
    fun visible(pts: List<Pair<Double, Double>>): Boolean = pts.all { weight(it.first, it.second) > 0.05 }

    companion object {
        /** The camera distance for a perspective value 0...1 on a canvas whose long side is `long`. */
        fun distance(perspective: Double, long: Double): Double = long * (1 + 4 * (1 - perspective.coerceIn(0.0, 1.0)))

        /** null when the transform has no 3D part (the picture stays flat). (ax, ay): the anchor on the canvas. */
        fun of(t: ClipTransform, ax: Double, ay: Double, w: Double, h: Double): Card3D? {
            if (!t.has3D || w <= 0 || h <= 0) return null
            val long = max(w, h)
            val d = distance(t.perspective ?: 0.5, long)
            val dz = min((t.depth ?: 0.0) * long, d * 0.8)
            val r = rotation(t)
            val cx = w / 2; val cy = h / 2
            // X = D Qx - cx Qz, Y = D Qy - cy Qz, W = D - Qz with Q = R (P - A) + (A, dz)
            val a1 = d * r[0] - cx * r[6]; val b1 = d * r[1] - cx * r[7]
            val a2 = d * r[3] - cy * r[6]; val b2 = d * r[4] - cy * r[7]
            val a3 = -r[6]; val b3 = -r[7]
            val c1 = d * ax - cx * dz; val c2 = d * ay - cy * dz; val c3 = d - dz
            // everything over D keeps the numbers near 1
            val m = doubleArrayOf(
                a1 / d, a2 / d, a3 / d,
                b1 / d, b2 / d, b3 / d,
                (c1 - a1 * ax - b1 * ay) / d, (c2 - a2 * ax - b2 * ay) / d, (c3 - a3 * ax - b3 * ay) / d)
            // the card's normal against the way to the camera
            val front = r[2] * (cx - ax) + r[5] * (cy - ay) + r[8] * (d - dz) > 0
            return Card3D(m, front, d)
        }

        /** R = roll * tiltY * tiltX (tilt X first), row-major 3 x 3, y down, z towards the viewer. */
        fun rotation(t: ClipTransform): DoubleArray {
            val cx = cos(t.tiltX ?: 0.0); val sx = sin(t.tiltX ?: 0.0)
            val cy = cos(t.tiltY ?: 0.0); val sy = sin(t.tiltY ?: 0.0)
            val cz = cos(t.roll ?: 0.0); val sz = sin(t.roll ?: 0.0)
            // tilt X: + = the top goes away; tilt Y: + = the right side goes away; roll: + = clockwise
            val rx = doubleArrayOf(1.0, 0.0, 0.0, 0.0, cx, -sx, 0.0, sx, cx)
            val ry = doubleArrayOf(cy, 0.0, sy, 0.0, 1.0, 0.0, -sy, 0.0, cy)
            val rz = doubleArrayOf(cz, -sz, 0.0, sz, cz, 0.0, 0.0, 0.0, 1.0)
            return mul(rz, mul(ry, rx))
        }

        fun mul(a: DoubleArray, b: DoubleArray): DoubleArray = DoubleArray(9) { k ->
            val i = k / 3; val j = k % 3
            a[i * 3] * b[j] + a[i * 3 + 1] * b[3 + j] + a[i * 3 + 2] * b[6 + j]
        }

        /** The three angles (tilt X, tilt Y, roll) of a matrix made by `rotation`. */
        fun angles(r: DoubleArray): DoubleArray {
            val ty = asin((-r[6]).coerceIn(-1.0, 1.0))
            // straight edge-on: tilt X and roll turn the same way, keep it all in tilt X
            return if (abs(cos(ty)) > 1e-4) doubleArrayOf(atan2(r[7], r[8]), ty, atan2(r[3], r[0]))
            else doubleArrayOf(atan2(-r[5], r[4]), ty, 0.0)
        }

        /** Turning by `angle` around the axis (x, y, z) (unit length), as a row-major matrix. */
        fun axisAngle(x: Double, y: Double, z: Double, angle: Double): DoubleArray {
            val c = cos(angle); val s = sin(angle); val k = 1 - c
            return doubleArrayOf(c + x * x * k, x * y * k - z * s, x * z * k + y * s,
                                 y * x * k + z * s, c + y * y * k, y * z * k - x * s,
                                 z * x * k - y * s, z * y * k + x * s, c + z * z * k)
        }

        /**
         * A trackball drag (dx, dy, y down) on a ball of radius `radius`: the picture turns as if the finger rolled the
         * ball. The new angles keep the nearest turn to the old ones, so keyframes don't spin the long way round.
         */
        fun rolled(t: ClipTransform, dx: Double, dy: Double, radius: Double): ClipTransform {
            val len = hypot(dx, dy)
            if (len <= 0.01 || radius <= 1) return t
            // dragging right sends the right side away, dragging down brings the top towards you
            val turn = axisAngle(dy / len, -dx / len, 0.0, -len / radius)
            val a = angles(mul(turn, rotation(t)))
            return t.copy(tiltX = nearest(a[0], t.tiltX ?: 0.0), tiltY = a[1], roll = nearest(a[2], t.roll ?: 0.0))
        }

        /** `v` moved by whole turns to sit nearest `ref`. */
        fun nearest(v: Double, ref: Double): Double = v + round((ref - v) / (2 * PI)) * 2 * PI
    }
}

/** The anchor on the canvas (points, y down) for a picture `bw` x `bh` before scale. */
fun ClipTransform.anchorOnCanvas(bw: Double, bh: Double, w: Double, h: Double): Pair<Double, Double> =
    w / 2 + x * w + (anchorX ?: 0.0) * bw to h / 2 + y * h + (anchorY ?: 0.0) * bh

/** The 3D turn of a picture `bw` x `bh` (before scale) placed on the canvas (null when it is flat). */
fun ClipTransform.card(bw: Double, bh: Double, w: Double, h: Double): Card3D? =
    if (!has3D) null else anchorOnCanvas(bw, bh, w, h).let { (ax, ay) -> Card3D.of(this, ax, ay, w, h) }

/**
 * The whole flat placement in canvas points (y down): a picture `bw` x `bh` centered on 0, 0 to the canvas (stretch,
 * scale and turn around the anchor, then moved by x / y from the canvas middle). [a b c d e f]: x' = a x + c y + e.
 */
fun ClipTransform.onCanvas(bw: Double, bh: Double, w: Double, h: Double): DoubleArray {
    val ax = (anchorX ?: 0.0) * bw; val ay = (anchorY ?: 0.0) * bh
    val kx = scale * sx; val ky = scale * sy
    val c = cos(rotation); val s = sin(rotation)
    val a0 = kx * c; val b0 = kx * s; val c0 = -ky * s; val d0 = ky * c
    return doubleArrayOf(a0, b0, c0, d0, ax - (a0 * ax + c0 * ay) + w / 2 + x * w, ay - (b0 * ax + d0 * ay) + h / 2 + y * h)
}

/** The corners of a picture `bw` x `bh` (before scale) as it shows on the canvas, 3D turn included (top left, top right,
 *  bottom right, bottom left). */
fun ClipTransform.corners(bw: Double, bh: Double, w: Double, h: Double): List<Pair<Double, Double>> {
    val m = onCanvas(bw, bh, w, h)
    val pts = listOf(-bw / 2 to -bh / 2, bw / 2 to -bh / 2, bw / 2 to bh / 2, -bw / 2 to bh / 2)
        .map { (px, py) -> px * m[0] + py * m[2] + m[4] to px * m[1] + py * m[3] + m[5] }
    val card = card(bw, bh, w, h) ?: return pts
    return if (card.visible(pts)) pts.map { card.apply(it.first, it.second) } else pts
}

/** A point inside the quad, or within `pad` of its edges. */
fun insideQuad(px: Double, py: Double, quad: List<Pair<Double, Double>>, pad: Double): Boolean {
    if (quad.size < 3) return false
    var inside = false
    var j = quad.size - 1
    for (i in quad.indices) {
        val (ax, ay) = quad[i]; val (bx, by) = quad[j]
        if ((ay > py) != (by > py) && px < ax + (py - ay) / (by - ay) * (bx - ax)) inside = !inside
        j = i
    }
    if (inside) return true
    for (i in quad.indices) {
        val (ax, ay) = quad[i]; val (bx, by) = quad[(i + 1) % quad.size]
        val dx = bx - ax; val dy = by - ay
        val u = (((px - ax) * dx + (py - ay) * dy) / max(dx * dx + dy * dy, 1e-9)).coerceIn(0.0, 1.0)
        if (hypot(px - (ax + u * dx), py - (ay + u * dy)) <= pad) return true
    }
    return false
}
