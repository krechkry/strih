// Ported from Bombocut/Engine/Analyzer.swift (iOS 1.3.2): GrayImage, LucasKanade, CameraMotion (estimate, fit),
// PatchFollower and the camera path of Analyzer.cameraPath. iOS measures shake with its own code on the CPU (no
// Apple Vision here), so this is the same math, number for number: the same corners, the same point following,
// the same robust fit with the same random seed. Frames come in as grey pixels (engine/FrameReader.kt reads the
// luma of the decoded video, iOS draws the frame into a grey bitmap).
package cz.krechler.bombocut.model

import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.sqrt

/** An 8-bit grey copy of a frame as floats (row 0 at the top). */
class GrayImage(val w: Int, val h: Int, val px: FloatArray) {
    fun at(x: Int, y: Int): Float = px[y.coerceIn(0, h - 1) * w + x.coerceIn(0, w - 1)]

    /** Bilinear sample (edges held). */
    fun sample(x: Float, y: Float): Float {
        val x0 = floor(x).toInt(); val y0 = floor(y).toInt()
        val fx = x - x0; val fy = y - y0
        val a = at(x0, y0); val b = at(x0 + 1, y0); val c = at(x0, y0 + 1); val d = at(x0 + 1, y0 + 1)
        return (a * (1 - fx) + b * fx) * (1 - fy) + (c * (1 - fx) + d * fx) * fy
    }

    fun half(): GrayImage {
        val nw = maxOf(1, w / 2); val nh = maxOf(1, h / 2)
        val out = FloatArray(nw * nh)
        for (y in 0 until nh) for (x in 0 until nw) {
            out[y * nw + x] = (at(2 * x, 2 * y) + at(2 * x + 1, 2 * y) + at(2 * x, 2 * y + 1) + at(2 * x + 1, 2 * y + 1)) / 4
        }
        return GrayImage(nw, nh, out)
    }

    fun pyramid(levels: Int): List<GrayImage> {
        val out = mutableListOf(this)
        while (out.size < levels && out.last().w > 40) out += out.last().half()
        return out
    }

    /** Smaller eigenvalue of the structure tensor over a 5 x 5 patch around (x, y). */
    private fun minEig(x: Int, y: Int): Float {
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
    fun corners(cells: Int): List<FloatArray> {
        val rows = maxOf(6, cells * h / maxOf(w, 1))
        val cw = w / cells; val ch = h / rows
        val out = mutableListOf<FloatArray>()
        val margin = 12
        for (gy in 0 until rows) for (gx in 0 until cells) {
            var best = 0f; var bx = 0; var by = 0
            var y = gy * ch + 2
            while (y < (gy + 1) * ch - 2) {
                var x = gx * cw + 2
                while (x < (gx + 1) * cw - 2) {
                    if (x > margin && y > margin && x < w - margin && y < h - margin) {
                        val e = minEig(x, y)
                        if (e > best) { best = e; bx = x; by = y }
                    }
                    x += 2
                }
                y += 2
            }
            if (best > 25) out += floatArrayOf(bx.toFloat(), by.toFloat())
        }
        return out
    }

    /** The most trackable point in each cell of a grid laid over a rectangle (pixels), strongest corners only. */
    fun corners(rx: Double, ry: Double, rw: Double, rh: Double, cells: Int, threshold: Float): List<FloatArray> {
        val x0 = maxOf(rx.toInt(), 3); val y0 = maxOf(ry.toInt(), 3)
        val x1 = minOf((rx + rw).toInt(), w - 4); val y1 = minOf((ry + rh).toInt(), h - 4)
        if (x1 - x0 <= 6 || y1 - y0 <= 6) return emptyList()
        val cw = maxOf(3, (x1 - x0) / cells); val ch = maxOf(3, (y1 - y0) / cells)
        val out = mutableListOf<FloatArray>()
        var gy = y0
        while (gy < y1) {
            var gx = x0
            while (gx < x1) {
                var best = 0f; var bx = 0; var by = 0
                var y = gy
                while (y < minOf(gy + ch, y1)) {
                    var x = gx
                    while (x < minOf(gx + cw, x1)) {
                        val e = minEig(x, y)
                        if (e > best) { best = e; bx = x; by = y }
                        x += 2
                    }
                    y += 2
                }
                if (best > threshold) out += floatArrayOf(bx.toFloat(), by.toFloat())
                gx += cw
            }
            gy += ch
        }
        return out
    }

    companion object {
        /** A grey picture from 8-bit luma (row by row, `stride` bytes apart), as small as `maxSide` allows (box average). */
        fun fromLuma(luma: ByteArray, width: Int, height: Int, stride: Int, maxSide: Int): GrayImage? {
            if (width <= 16 || height <= 16) return null
            val k = maxOf(1, (maxOf(width, height) + maxSide - 1) / maxSide)
            val w = width / k; val h = height / k
            if (w <= 16 || h <= 16) return null
            val out = FloatArray(w * h)
            val n = (k * k).toFloat()
            for (y in 0 until h) for (x in 0 until w) {
                var s = 0
                for (dy in 0 until k) {
                    val row = (y * k + dy) * stride + x * k
                    for (dx in 0 until k) s += luma[row + dx].toInt() and 0xFF
                }
                out[y * w + x] = s / n
            }
            return GrayImage(w, h, out)
        }
    }
}

/** The same picture turned upright: `quarter` clockwise quarter turns (a phone video's rotation / 90). */
fun GrayImage.turned(quarter: Int): GrayImage {
    val q = ((quarter % 4) + 4) % 4
    if (q == 0) return this
    val nw = if (q % 2 == 1) h else w
    val nh = if (q % 2 == 1) w else h
    val out = FloatArray(nw * nh)
    for (y in 0 until nh) for (x in 0 until nw) {
        val (sx, sy) = when (q) {
            1 -> y to (h - 1 - x)          // clockwise
            2 -> (w - 1 - x) to (h - 1 - y)
            else -> (w - 1 - y) to x       // counterclockwise
        }
        out[y * nw + x] = px[sy * w + sx]
    }
    return GrayImage(nw, nh, out)
}

/** Pyramidal Lucas-Kanade: where a point of one frame went in the next. */
object LucasKanade {
    const val radius = 7

    /** Displacement of `p` (level-0 pixels) from `a` to `b`, or null if it cannot be followed. */
    fun track(p: FloatArray, a: List<GrayImage>, b: List<GrayImage>): FloatArray? {
        var gx = 0f; var gy = 0f
        val n = (2 * radius + 1) * (2 * radius + 1)
        val gxs = FloatArray(n); val gys = FloatArray(n); val vals = FloatArray(n)
        for (level in a.size - 1 downTo 0) {
            val A = a[level]; val B = b[level]
            val scale = (1 shl level).toFloat()
            val cx = p[0] / scale; val cy = p[1] / scale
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
            var dxs = gx; var dys = gy
            for (iter in 0 until 12) {
                var bx = 0f; var by = 0f
                k = 0
                for (dy in -radius..radius) for (dx in -radius..radius) {
                    val it = vals[k] - B.sample(cx + dx + dxs, cy + dy + dys)
                    bx += it * gxs[k]; by += it * gys[k]
                    k++
                }
                val ux = (syy * bx - sxy * by) / det; val uy = (sxx * by - sxy * bx) / det
                dxs += ux; dys += uy
                if (ux * ux + uy * uy < 0.0009f) break
            }
            if (level > 0) { gx = dxs * 2; gy = dys * 2 } else { gx = dxs; gy = dys }
        }
        if (!gx.isFinite() || !gy.isFinite() || abs(gx) >= a[0].w / 4f || abs(gy) >= a[0].h / 4f) return null
        return floatArrayOf(gx, gy)
    }
}

/**
 * How the picture moved from one frame to the next: shift (pixels, y up like Core Image), turn (radians,
 * counterclockwise) and zoom (log scale), around the frame's center; `inliers` how many points agreed.
 */
data class CameraMotion(val dx: Double, val dy: Double, val angle: Double, val logScale: Double, val inliers: Double) {
    companion object {
        /** Follows a few hundred well-textured points from `a` to `b` and fits one camera motion to them. */
        fun estimate(a: GrayImage, b: GrayImage): CameraMotion? {
            if (a.w != b.w || a.h != b.h) return null
            val pa = a.pyramid(3); val pb = b.pyramid(3)
            val W = a.w.toDouble(); val H = a.h.toDouble()
            val src = mutableListOf<DoubleArray>(); val dst = mutableListOf<DoubleArray>()
            for (p in a.corners(26)) {
                val d = LucasKanade.track(p, pa, pb) ?: continue
                // y-up, centered on the frame
                src += doubleArrayOf(p[0] - W / 2, H / 2 - p[1])
                dst += doubleArrayOf(p[0] + d[0] - W / 2, H / 2 - (p[1] + d[1]))
            }
            if (src.size < 12) return null
            return fit(src, dst, maxOf(0.8, W / 500))
        }

        /** Robust similarity fit (RANSAC on pairs of points, then least squares on the inliers). */
        fun fit(src: List<DoubleArray>, dst: List<DoubleArray>, tolerance: Double): CameraMotion? {
            val n = src.size
            if (n < 2) return null
            var seed = 0x9E3779B97F4A7C15UL
            fun rnd(m: Int): Int {
                seed = seed * 6364136223846793005UL + 1442695040888963407UL
                return ((seed shr 33) % m.toULong()).toInt()
            }
            fun model(idx: List<Int>): DoubleArray? {
                var mx = 0.0; var my = 0.0; var nx = 0.0; var ny = 0.0
                for (i in idx) { mx += src[i][0]; my += src[i][1]; nx += dst[i][0]; ny += dst[i][1] }
                val k = idx.size.toDouble()
                mx /= k; my /= k; nx /= k; ny /= k
                var sxx = 0.0; var sab = 0.0; var sba = 0.0
                for (i in idx) {
                    val px = src[i][0] - mx; val py = src[i][1] - my; val qx = dst[i][0] - nx; val qy = dst[i][1] - ny
                    sxx += px * px + py * py
                    sab += px * qx + py * qy
                    sba += px * qy - py * qx
                }
                if (sxx <= 1e-6) return null
                val a = sab / sxx; val b = sba / sxx
                return doubleArrayOf(a, b, nx - (a * mx - b * my), ny - (b * mx + a * my))
            }
            fun inliers(m: DoubleArray): List<Int> = (0 until n).filter { i ->
                val x = src[i][0]; val y = src[i][1]
                val ex = m[0] * x - m[1] * y + m[2] - dst[i][0]; val ey = m[1] * x + m[0] * y + m[3] - dst[i][1]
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

/**
 * Analyzer.cameraPath, one frame at a time: how each frame must shift, turn and zoom to line up with the first
 * one (shift as frame fractions, y up). `cut()`: the picture cut to another shot (nothing measured across it).
 */
class CameraPath {
    private var prev: GrayImage? = null
    private var x = 0.0; private var y = 0.0; private var a = 0.0; private var z = 0.0
    val samples = mutableListOf<PathSample>()

    fun cut() { prev = null }

    fun add(t: Double, g: GrayImage) {
        val p = prev
        if (p != null) {
            val m = CameraMotion.estimate(p, g)
            if (m != null) {
                // the picture moved by m: the alignment moves it back
                x -= m.dx / g.w
                y -= m.dy / g.h
                a -= m.angle
                z -= m.logScale
            }
        }
        samples += PathSample(t, x, y, a, z)
        prev = g
    }
}

/**
 * Follows a patch of the picture frame to frame: the points inside it are followed (Lucas-Kanade) and one shift +
 * turn + zoom is fitted to them, so the patch's middle, its turn and its size are known in every frame.
 * `box`: normalized, top-left origin (x, y, w, h); `W` x `H`: the frames' pixel size.
 */
class PatchFollower(box: DoubleArray, W: Int, H: Int) {
    private val W = W.toDouble()
    private val H = H.toDouble()
    var cx = (box[0] + box[2] / 2) * this.W; private set
    var cy = (box[1] + box[3] / 2) * this.H; private set
    private var hw = (box[2] * this.W / 2).coerceIn(12.0, this.W / 2)
    private var hh = (box[3] * this.H / 2).coerceIn(12.0, this.H / 2)
    var a = 0.0; private set
    var z = 0.0; private set
    private var prev: List<GrayImage>? = null
    /** How many points agreed on the last step (0: it could not follow). */
    var agreed = 0; private set

    /** Normalized middle, turn and zoom since the start. */
    fun sample(t: Double) = PinSample(t, cx / maxOf(W, 1.0), cy / maxOf(H, 1.0), a, z)

    /** The patch as a normalized box (top-left origin). */
    fun box(t: Double) = TrackSample(t, cx / W, cy / H, 2 * hw / W, 2 * hh / H)

    fun step(g: GrayImage) {
        val next = g.pyramid(3)
        val pa = prev
        prev = next
        if (pa == null || pa[0].w != g.w || pa[0].h != g.h) return
        var pts = pa[0].corners(cx - hw, cy - hh, 2 * hw, 2 * hh, 7, 25f)
        if (pts.size < 10) pts = pa[0].corners(cx - hw, cy - hh, 2 * hw, 2 * hh, 7, 4f)
        val src = mutableListOf<DoubleArray>(); val dst = mutableListOf<DoubleArray>()
        for (p in pts) {
            val d = LucasKanade.track(p, pa, next) ?: continue
            val px = p[0] - cx; val py = p[1] - cy
            src += doubleArrayOf(px, py)
            dst += doubleArrayOf(px + d[0], py + d[1])
        }
        val m = if (src.size >= 6) CameraMotion.fit(src, dst, maxOf(0.8, W / 500)) else null
        agreed = 0
        if (m != null) {
            // centered on the patch: the fit's shift is the patch middle's shift (y down: + turn = clockwise)
            cx += m.dx
            cy += m.dy
            a += m.angle
            z += m.logScale
            val k = exp(m.logScale)
            hw = (hw * k).coerceIn(12.0, W / 2)
            hh = (hh * k).coerceIn(12.0, H / 2)
            agreed = (m.inliers * src.size).toInt()
        } else if (src.size >= 2) {
            // too few to turn or zoom: move with the points
            val xs = src.indices.map { dst[it][0] - src[it][0] }.sorted()
            val ys = src.indices.map { dst[it][1] - src[it][1] }.sorted()
            cx += xs[xs.size / 2]
            cy += ys[ys.size / 2]
            agreed = src.size
        }
        cx = cx.coerceIn(0.0, W)
        cy = cy.coerceIn(0.0, H)
    }
}
