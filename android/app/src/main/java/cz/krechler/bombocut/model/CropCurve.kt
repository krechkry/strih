// Ported from Bombocut/Model/Look.swift CropCurve + FrameCompositor's curve mask (iOS 1.4): a drawn crop shape, the
// smooth closed line through its points (Catmull-Rom as cubic Béziers), filled white on black and blurred for the
// soft edge (sigma = feather x 5 % of the short side, like iOS). Pure math, so the GL mask and the tests agree.
package cz.krechler.bombocut.model

import kotlin.math.hypot
import kotlin.math.sqrt

object CropCurve {
    /** The closed line through the points as a polygon (each Bézier piece in `steps` straight bits). */
    fun outline(pts: List<Pair<Double, Double>>, steps: Int = 12, choppy: Boolean = false): List<Pair<Double, Double>> {
        val n = pts.size
        // Choppy (iOS 26): straight lines with sharp corners, the points themselves are the polygon
        if (n < 3 || choppy) return pts
        val out = ArrayList<Pair<Double, Double>>(n * steps)
        for (i in 0 until n) {
            val p0 = pts[(i - 1 + n) % n]; val p1 = pts[i]; val p2 = pts[(i + 1) % n]; val p3 = pts[(i + 2) % n]
            val c1 = (p1.first + (p2.first - p0.first) / 6) to (p1.second + (p2.second - p0.second) / 6)
            val c2 = (p2.first - (p3.first - p1.first) / 6) to (p2.second - (p3.second - p1.second) / 6)
            for (k in 0 until steps) {
                val t = k.toDouble() / steps; val u = 1 - t
                val a = u * u * u; val b = 3 * u * u * t; val c = 3 * u * t * t; val d = t * t * t
                out += (a * p1.first + b * c1.first + c * c2.first + d * p2.first) to (a * p1.second + b * c1.second + c * c2.second + d * p2.second)
            }
        }
        return out
    }

    /** The kept part as 0..1 per pixel (row 0 at the top), w x h, points as parts of the picture (top-left origin). */
    fun mask(points: List<CropPoint>, feather: Double, invert: Boolean, w: Int, h: Int, choppy: Boolean = false): FloatArray {
        val poly = outline(points.map { it.x * w to it.y * h }, choppy = choppy)
        val m = FloatArray(w * h)
        if (poly.size >= 3) {
            val xs = DoubleArray(poly.size)
            for (y in 0 until h) {
                val sy = y + 0.5
                var k = 0
                for (i in poly.indices) {
                    val (ax, ay) = poly[i]; val (bx, by) = poly[(i + 1) % poly.size]
                    if ((ay <= sy && by > sy) || (by <= sy && ay > sy)) xs[k++] = ax + (sy - ay) / (by - ay) * (bx - ax)
                }
                java.util.Arrays.sort(xs, 0, k)
                var j = 0
                while (j + 1 < k) {
                    val x0 = maxOf(0, Math.ceil(xs[j] - 0.5).toInt()); val x1 = minOf(w - 1, Math.floor(xs[j + 1] - 0.5).toInt())
                    for (x in x0..x1) m[y * w + x] = 1f
                    j += 2
                }
            }
        }
        var out = m
        if (feather > 0.001) {
            // three box blurs ~ a Gaussian of that sigma
            val sigma = feather * minOf(w, h) * 0.05
            val r = maxOf(1, Math.round((sqrt(4 * sigma * sigma + 1) - 1) / 2).toInt())
            repeat(3) { out = GrayImage.boxBlur(out, w, h, r) }
        }
        if (invert) for (i in out.indices) out[i] = 1 - out[i]
        return out
    }

    /** A finger's path on the picture thinned out to points at least `step` apart (parts of the picture), at most 60. */
    fun thinned(path: List<Pair<Double, Double>>, step: Double = 0.02): List<CropPoint> {
        val out = mutableListOf<Pair<Double, Double>>()
        for (p in path) if (out.isEmpty() || hypot(p.first - out.last().first, p.second - out.last().second) >= step) out += p
        var pts = out
        while (pts.size > 60) pts = pts.filterIndexed { i, _ -> i % 2 == 0 }.toMutableList()
        return pts.map { CropPoint(it.first.coerceIn(0.0, 1.0), it.second.coerceIn(0.0, 1.0)) }
    }
}
