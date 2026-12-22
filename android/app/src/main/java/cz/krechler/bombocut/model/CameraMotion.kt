// Ported from Bombocut/Engine/Analyzer.swift (iOS v1.4): CameraMotion, GrayImage, LucasKanade, PatchFollower.
// Pure math on gray frames (no Android types), the same numbers as iOS: corners in a grid, pyramidal Lucas-Kanade,
// a robust similarity fit (RANSAC with the same random numbers). Frames come from engine/FrameReader.kt.
package cz.krechler.bombocut.model

import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.sqrt

/** An 8-bit gray copy of a frame as floats (row 0 at the top). */
class GrayImage(val w: Int, val h: Int, val px: FloatArray) {
    fun at(x: Int, y: Int): Float = px[y.coerceIn(0, h - 1) * w + x.coerceIn(0, w - 1)]

    /** Bilinear sample (edges held). */
    fun sample(x: Float, y: Float): Float {
        val x0 = kotlin.math.floor(x).toInt(); val y0 = kotlin.math.floor(y).toInt()
        val fx = x - x0; val fy = y - y0
        val a = at(x0, y0); val b = at(x0 + 1, y0); val c = at(x0, y0 + 1); val d = at(x0 + 1, y0 + 1)
        return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
    }

    fun half(): GrayImage {
        val nw = maxOf(1, w / 2); val nh = maxOf(1, h / 2)
        val out = FloatArray(nw * nh)
        for (y in 0 until nh) for (x in 0 until nw)
            out[y * nw + x] = (at(2 * x, 2 * y) + at(2 * x + 1, 2 * y) + at(2 * x, 2 * y + 1) + at(2 * x + 1, 2 * y + 1)) / 4
        return GrayImage(nw, nh, out)
    }

    fun pyramid(levels: Int): List<GrayImage> {
        val out = mutableListOf(this)
        while (out.size < levels && out.last().w > 40) out += out.last().half()
        return out
    }

    /** Smaller eigenvalue of the structure tensor over a 5 x 5 patch: how well (x, y) can be followed. */
    private fun cornerness(x: Int, y: Int): Float {
        var sxx = 0f; var syy = 0f; var sxy = 0f
        for (dy in -2..2) for (dx in -2..2) {
            val ix = (at(x + dx + 1, y + dy) - at(x + dx - 1, y + dy)) / 2
            val iy = (at(x + dx, y + dy + 1) - at(x + dx, y + dy - 1)) / 2
            sxx += ix * ix; syy += iy * iy; sxy += ix * iy
        }
        val tr = sxx + syy; val det = sxx * syy - sxy * sxy
        return tr / 2 - sqrt(maxOf(0f, tr * tr / 4 - det))
    }

    /** The most trackable point (strongest corner) in each cell of a grid, away from the borders. */
    fun corners(cells: Int): List<Pair<Float, Float>> {
        val rows = maxOf(6, cells * h / maxOf(w, 1))
        val cw = w / cells; val ch = h / rows
        val out = mutableListOf<Pair<Float, Float>>()
        val margin = 12
        for (gy in 0 until rows) for (gx in 0 until cells) {
            var best = 0f; var bx = 0; var by = 0
            var y = gy * ch + 2
            while (y < (gy + 1) * ch - 2) {
                var x = gx * cw + 2
                while (x < (gx + 1) * cw - 2) {
                    if (x > margin && y > margin && x < w - margin && y < h - margin) {
                        val m = cornerness(x, y)
                        if (m > best) { best = m; bx = x; by = y }
                    }
                    x += 2
                }
                y += 2
            }
            if (best > 25) out += bx.toFloat() to by.toFloat()
        }
        return out
    }

    /** The most trackable point in each cell of a grid laid over a pixel rect, strongest corners only. */
    fun corners(minX: Double, minY: Double, maxX: Double, maxY: Double, cells: Int, threshold: Float): List<Pair<Float, Float>> {
        val x0 = maxOf(minX.toInt(), 3); val y0 = maxOf(minY.toInt(), 3)
        val x1 = minOf(maxX.toInt(), w - 4); val y1 = minOf(maxY.toInt(), h - 4)
        if (x1 - x0 <= 6 || y1 - y0 <= 6) return emptyList()
        val cw = maxOf(3, (x1 - x0) / cells); val ch = maxOf(3, (y1 - y0) / cells)
        val out = mutableListOf<Pair<Float, Float>>()
        var gy = y0
        while (gy < y1) {
            var gx = x0
            while (gx < x1) {
                var best = 0f; var bx = 0; var by = 0
                var y = gy
                while (y < minOf(gy + ch, y1)) {
                    var x = gx
                    while (x < minOf(gx + cw, x1)) {
                        val m = cornerness(x, y)
                        if (m > best) { best = m; bx = x; by = y }
                        x += 2
                    }
                    y += 2
                }
                if (best > threshold) out += bx.toFloat() to by.toFloat()
                gx += cw
            }
            gy += ch
        }
        return out
    }

    /** iOS Analyzer.trackingFrame: more local contrast (unsharp mask) and a little more contrast, so flat footage
     *  gives more corners to follow. Gray only (Android rework of the Core Image filters). */
    fun clarified(): GrayImage {
        val r = maxOf(8, w / 40)
        val blur = boxBlur(boxBlur(px, w, h, r), w, h, r)
        val out = FloatArray(px.size) { i ->
            val sharp = px[i] + 0.9f * (px[i] - blur[i])
            ((sharp - 128f) * 1.15f + 128f).coerceIn(0f, 255f)
        }
        return GrayImage(w, h, out)
    }

    companion object {
        /** A separable box blur (radius r), edges held. */
        fun boxBlur(src: FloatArray, w: Int, h: Int, r: Int): FloatArray {
            val tmp = FloatArray(src.size)
            val out = FloatArray(src.size)
            val n = (2 * r + 1).toFloat()
            for (y in 0 until h) {
                var s = 0f
                for (k in -r..r) s += src[y * w + k.coerceIn(0, w - 1)]
                for (x in 0 until w) {
                    tmp[y * w + x] = s / n
                    s += src[y * w + (x + r + 1).coerceAtMost(w - 1)] - src[y * w + (x - r).coerceAtLeast(0)]
                }
            }
            for (x in 0 until w) {
                var s = 0f
                for (k in -r..r) s += tmp[k.coerceIn(0, h - 1) * w + x]
                for (y in 0 until h) {
                    out[y * w + x] = s / n
                    s += tmp[(y + r + 1).coerceAtMost(h - 1) * w + x] - tmp[(y - r).coerceAtLeast(0) * w + x]
                }
            }
            return out
        }
    }
}

/** Pyramidal Lucas-Kanade: where a point of one frame went in the next. */
object LucasKanade {
    const val radius = 7

    /** Displacement of (px, py) (level-0 pixels) from `a` to `b`, or null if it cannot be followed. */
    fun track(px: Float, py: Float, a: List<GrayImage>, b: List<GrayImage>): Pair<Float, Float>? {
        var gx = 0f; var gy = 0f
        val side = 2 * radius + 1
        val gxs = FloatArray(side * side); val gys = FloatArray(side * side); val vals = FloatArray(side * side)
        for (level in a.size - 1 downTo 0) {
            val A = a[level]; val B = b[level]
            val scale = (1 shl level).toFloat()
            val cx = px / scale; val cy = py / scale
            var sxx = 0f; var syy = 0f; var sxy = 0f
            var k = 0
            for (dy in -radius..radius) for (dx in -radius..radius) {
                val x = cx + dx; val y = cy + dy
                val ix = (A.sample(x + 1, y) - A.sample(x - 1, y)) / 2
                val iy = (A.sample(x, y + 1) - A.sample(x, y - 1)) / 2
                gxs[k] = ix; gys[k] = iy; vals[k] = A.sample(x, y)
                sxx += ix * ix; syy += iy * iy; sxy += ix * iy
                k++
            }
            val det = sxx * syy - sxy * sxy
            if (det <= 1e-3f) return null
            var dxv = gx; var dyv = gy
            for (it in 0 until 12) {
                var bx = 0f; var by = 0f
                k = 0
                for (dy in -radius..radius) for (dx in -radius..radius) {
                    val d = vals[k] - B.sample(cx + dx + dxv, cy + dy + dyv)
                    bx += d * gxs[k]; by += d * gys[k]
                    k++
                }
                val ux = (syy * bx - sxy * by) / det; val uy = (sxx * by - sxy * bx) / det
                dxv += ux; dyv += uy
                if (ux * ux + uy * uy < 0.0009f) break
            }
            if (level > 0) { gx = dxv * 2; gy = dyv * 2 } else { gx = dxv; gy = dyv }
        }
        if (!gx.isFinite() || !gy.isFinite() || abs(gx) >= a[0].w / 4f || abs(gy) >= a[0].h / 4f) return null
        return gx to gy
    }
}

/** How the picture moved from one frame to the next: shift (pixels, y up), turn (radians, counterclockwise) and zoom
 *  (log scale), around the frame's center. Things moving in the shot do not count (robust fit). */
data class CameraMotion(val dx: Double, val dy: Double, val angle: Double, val logScale: Double, val inliers: Double) {
    companion object {
        /** Tracks a few hundred well-textured points from `a` to `b` and fits one camera motion to them. */
        fun estimate(a: GrayImage, b: GrayImage): CameraMotion? {
            if (a.w != b.w || a.h != b.h || a.w <= 16 || a.h <= 16) return null
            val pa = a.pyramid(3); val pb = b.pyramid(3)
            val W = a.w.toDouble(); val H = a.h.toDouble()
            val src = mutableListOf<Pair<Double, Double>>(); val dst = mutableListOf<Pair<Double, Double>>()
            for ((x, y) in a.corners(26)) {
                val d = LucasKanade.track(x, y, pa, pb) ?: continue
                // y-up, centered on the frame
                src += (x - W / 2) to (H / 2 - y)
                dst += (x + d.first - W / 2) to (H / 2 - (y + d.second))
            }
            if (src.size < 12) return null
            return fit(src, dst, maxOf(0.8, W / 500))
        }

        /** Robust similarity fit (RANSAC on pairs of points, then least squares on the inliers). */
        fun fit(src: List<Pair<Double, Double>>, dst: List<Pair<Double, Double>>, tolerance: Double): CameraMotion? {
            val n = src.size
            if (n < 2) return null
            var seed = 0x9E3779B97F4A7C15uL
            fun rnd(m: Int): Int {
                seed = seed * 6364136223846793005uL + 1442695040888963407uL
                return ((seed shr 33) % m.toULong()).toInt()
            }
            fun model(idx: List<Int>): DoubleArray? {
                var mx = 0.0; var my = 0.0; var nx = 0.0; var ny = 0.0
                for (i in idx) { mx += src[i].first; my += src[i].second; nx += dst[i].first; ny += dst[i].second }
                val k = idx.size.toDouble()
                mx /= k; my /= k; nx /= k; ny /= k
                var sxx = 0.0; var sab = 0.0; var sba = 0.0
                for (i in idx) {
                    val px = src[i].first - mx; val py = src[i].second - my
                    val qx = dst[i].first - nx; val qy = dst[i].second - ny
                    sxx += px * px + py * py
                    sab += px * qx + py * qy
                    sba += px * qy - py * qx
                }
                if (sxx <= 1e-6) return null
                val a = sab / sxx; val b = sba / sxx
                return doubleArrayOf(a, b, nx - (a * mx - b * my), ny - (b * mx + a * my))
            }
            fun inliers(m: DoubleArray): List<Int> = (0 until n).filter { i ->
                val x = src[i].first; val y = src[i].second
                val ex = m[0] * x - m[1] * y + m[2] - dst[i].first
                val ey = m[1] * x + m[0] * y + m[3] - dst[i].second
                ex * ex + ey * ey <= tolerance * tolerance
            }
            var best = emptyList<Int>()
            repeat(160) {
                val i = rnd(n); val j = rnd(n)
                if (i == j) return@repeat
                val m = model(listOf(i, j)) ?: return@repeat
                val s = hypot(m[0], m[1])
                if (s <= 0.8 || s >= 1.25) return@repeat
                val inl = inliers(m)
                if (inl.size > best.size) best = inl
            }
            if (best.size < maxOf(6, n / 5)) return null
            var m = model(best) ?: return null
            // once more on everything that agrees with the refined fit
            val again = inliers(m)
            if (again.size >= best.size) model(again)?.let { m = it; best = again }
            return CameraMotion(m[2], m[3], atan2(m[1], m[0]), ln(hypot(m[0], m[1])), best.size.toDouble() / n)
        }
    }
}

/** The cumulative camera path (iOS Analyzer.cameraPath): fed frame by frame, how each must shift, turn and zoom to
 *  line up with the first one. `cut()` before a frame from another shot (no motion measured across it). */
class CameraPathBuilder {
    private var prev: GrayImage? = null
    private var x = 0.0; private var y = 0.0; private var a = 0.0; private var z = 0.0
    val samples = mutableListOf<PathSample>()

    fun cut() { prev = null }

    fun add(t: Double, g: GrayImage) {
        val p = prev
        if (p != null) CameraMotion.estimate(p, g)?.let { m ->
            // the picture moved by m: the alignment moves it back
            x -= m.dx / g.w
            y -= m.dy / g.h
            a -= m.angle
            z -= m.logScale
        }
        samples += PathSample(t, x, y, a, z)
        prev = g
    }
}

/** Follows a patch of the picture frame to frame (iOS PatchFollower): the points inside it are tracked and one shift +
 *  turn + zoom is fitted to them, so the patch's middle, its turn and its size are known in every frame. */
class PatchFollower(box: List<Double>, private val W: Double, private val H: Double) {
    var cx = (box[0] + box[2] / 2) * W; private set
    var cy = (box[1] + box[3] / 2) * H; private set
    private var hw = (box[2] * W / 2).coerceIn(12.0, maxOf(12.0, W / 2))
    private var hh = (box[3] * H / 2).coerceIn(12.0, maxOf(12.0, H / 2))
    var a = 0.0; private set
    var z = 0.0; private set
    private var prev: List<GrayImage>? = null
    /** Frames in a row it could not follow (nothing to hold on to, or the points went every way). */
    var missed = 0; private set

    /** Normalized middle, turn and zoom since the start. */
    fun sample(t: Double) = PinSample(t, cx / maxOf(W, 1.0), cy / maxOf(H, 1.0), a, z)

    fun step(frame: GrayImage) {
        val next = frame.clarified().pyramid(3)
        val pa = prev
        prev = next
        if (pa == null || pa[0].w != frame.w || pa[0].h != frame.h) return
        var pts = pa[0].corners(cx - hw, cy - hh, cx + hw, cy + hh, 7, 25f)
        if (pts.size < 10) pts = pa[0].corners(cx - hw, cy - hh, cx + hw, cy + hh, 7, 4f)
        val src = mutableListOf<Pair<Double, Double>>(); val dst = mutableListOf<Pair<Double, Double>>()
        for ((x, y) in pts) {
            val d = LucasKanade.track(x, y, pa, next) ?: continue
            val px = x - cx; val py = y - cy
            src += px to py
            dst += (px + d.first) to (py + d.second)
        }
        val m = if (src.size >= 6) CameraMotion.fit(src, dst, maxOf(0.8, W / 500)) else null
        if (m != null) {
            // centered on the patch: the fit's shift is the patch middle's shift (y down: + turn = clockwise)
            cx += m.dx; cy += m.dy
            a += m.angle; z += m.logScale
            val k = exp(m.logScale)
            hw = (hw * k).coerceIn(12.0, maxOf(12.0, W / 2))
            hh = (hh * k).coerceIn(12.0, maxOf(12.0, H / 2))
            missed = 0
        } else if (src.size >= 2) {
            missed = if (src.size >= 6) missed + 1 else 0
            // too few to turn or zoom: move with the points
            val xs = src.indices.map { dst[it].first - src[it].first }.sorted()
            val ys = src.indices.map { dst[it].second - src[it].second }.sorted()
            cx += xs[xs.size / 2]; cy += ys[ys.size / 2]
        } else missed++
        cx = cx.coerceIn(0.0, W); cy = cy.coerceIn(0.0, H)
    }
}
