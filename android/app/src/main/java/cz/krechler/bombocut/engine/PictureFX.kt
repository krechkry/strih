// Lens and film effects on a picture layer drawn on the CPU (iOS OverlayRenderer runs EffectsRenderer.canvas on a
// picture layer too): the same steps as CanvasFX's shader (texture, clarity, chroma, vignette, halation, bloom,
// grain) on the picture's own pixels, worked out once per look. Blurs are three box passes (close to a Gaussian).
// The grain moves: TextLayer puts one of `grainPatterns` patterns on the finished picture per frame (the GPU one is
// new every frame), each made once.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.Effects
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sqrt

object PictureFX {
    /** Straight (not premultiplied) ARGB pixels of a w x h picture with the effects; alpha stays. */
    fun apply(px: IntArray, w: Int, h: Int, e: Effects, seed: Int = 0): IntArray {
        if (!e.hasCanvasFX) return px
        val n = w * h
        val r = FloatArray(n); val g = FloatArray(n); val b = FloatArray(n)
        for (i in 0 until n) { val p = px[i]; r[i] = (p shr 16 and 255) / 255f; g[i] = (p shr 8 and 255) / 255f; b[i] = (p and 255) / 255f }
        val sh = min(w, h).toDouble()
        fun blurred(s: Double): Triple<FloatArray, FloatArray, FloatArray> =
            Triple(blur(r, w, h, s), blur(g, w, h, s), blur(b, w, h, s))
        val src = Triple(r.copyOf(), g.copyOf(), b.copyOf())
        fun mixIn(t: Triple<FloatArray, FloatArray, FloatArray>, f: (Float, Float) -> Float) {
            for (i in 0 until n) { r[i] = f(r[i], t.first[i]); g[i] = f(g[i], t.second[i]); b[i] = f(b[i], t.third[i]) }
        }
        if (e.texture > 0) { val k = (e.texture * 1.4).toFloat(); mixIn(blurred(sh * 0.0025)) { c, q -> c + (c - q) * k } }
        if (e.texture < 0) { val k = min(1.0, -e.texture * 0.85).toFloat(); mixIn(blurred(sh * 0.0022)) { c, q -> c + (q - c) * k } }
        if (e.clarity > 0) { val k = (e.clarity * 0.55).toFloat(); mixIn(blurred(sh * 0.03)) { c, q -> c + (c - q) * k } }
        if (e.clarity < 0) { val k = (-e.clarity * 0.5).toFloat(); mixIn(blurred(sh * 0.012)) { c, q -> c + (q - c) * k } }
        for (i in 0 until n) { r[i] = r[i].coerceIn(0f, 1f); g[i] = g[i].coerceIn(0f, 1f); b[i] = b[i].coerceIn(0f, 1f) }
        // chroma: red and green scaled outwards from the middle (red twice as far)
        if (e.aberration > 0) {
            val k = e.aberration * 0.01
            for (y in 0 until h) for (x in 0 until w) {
                val i = y * w + x
                r[i] = sample(src.first, w, h, x, y, 1 + 2 * k)
                g[i] = sample(src.second, w, h, x, y, 1 + k)
            }
        }
        // vignette (CIVignetteEffect: radius from the corners in, falloff 0.6)
        if (e.vignette > 0) {
            val rad = sqrt(w.toDouble() * w + h.toDouble() * h) * 0.5 * (1.05 - 0.45 * e.vignette)
            for (y in 0 until h) for (x in 0 until w) {
                val d = sqrt((x + 0.5 - w / 2.0).let { it * it } + (y + 0.5 - h / 2.0).let { it * it })
                val t = smooth(rad * 0.4, rad * 1.2, d)
                val k = (1 - e.vignette * t).toFloat()
                val i = y * w + x
                r[i] *= k; g[i] *= k; b[i] *= k
            }
        }
        // halation: the bright parts, blurred, tinted red-orange, screened on
        if (e.halation > 0) {
            val kn = CanvasFX.halationKnee(e.halationThreshold)
            val lit = FloatArray(n) { knee(luma(src.first[it], src.second[it], src.third[it]).toDouble(), kn).toFloat() }
            val glow = blur(lit, w, h, CanvasFX.halationBlur(e.halationSize, sh))
            val k = e.halation.toFloat()
            for (i in 0 until n) {
                r[i] = screen(r[i], k * glow[i]); g[i] = screen(g[i], 0.3f * k * glow[i]); b[i] = screen(b[i], 0.12f * k * glow[i])
            }
        }
        // bloom: a soft glow screened on, only where the spread brightness reaches the threshold
        if (e.bloom > 0) {
            val rad = CanvasFX.bloomRadius(e.bloomSize, sh)
            val q = blurred(rad)
            val near = if (e.bloomThreshold > 0.001) blurred(rad * 0.5) else null
            val k = (e.bloom * 0.6).toFloat()
            for (i in 0 until n) {
                val m = near?.let { (luma(it.first[i], it.second[i], it.third[i]) / 0.2f + 1 - e.bloomThreshold.toFloat() / 0.2f).coerceIn(0f, 1f) } ?: 1f
                r[i] += (screen(r[i], q.first[i] * k) - r[i]) * m
                g[i] += (screen(g[i], q.second[i] * k) - g[i]) * m
                b[i] += (screen(b[i], q.third[i] * k) - b[i]) * m
            }
        }
        // grain: gray noise cells in Overlay mode
        if (e.grain > 0) {
            val cell = CanvasFX.grainCell(e.grainSize, sh)
            val k = min(1.0, e.grain * 0.7).toFloat()
            for (y in 0 until h) for (x in 0 until w) {
                val nz = 0.7f * hash((x / cell).toInt() + seed * 7919, (y / cell).toInt() + seed * 104729) + 0.15f
                val i = y * w + x
                fun ov(c: Float) = if (c < 0.5f) 2 * c * nz else 1 - 2 * (1 - c) * (1 - nz)
                r[i] += (ov(r[i]) - r[i]) * k; g[i] += (ov(g[i]) - g[i]) * k; b[i] += (ov(b[i]) - b[i]) * k
            }
        }
        return IntArray(n) { i ->
            fun c(v: Float) = (v.coerceIn(0f, 1f) * 255 + 0.5f).toInt()
            (px[i] and 0xFF000000.toInt()) or (c(r[i]) shl 16) or (c(g[i]) shl 8) or c(b[i])
        }
    }

    /** A picture layer with its film effects (a copy), worked on at most 1200 px on its long side. */
    fun picture(src: android.graphics.Bitmap, e: Effects, seed: Int = 0): android.graphics.Bitmap {
        val f = min(1.0, 1200.0 / max(src.width, src.height))
        val bmp = if (f < 1) android.graphics.Bitmap.createScaledBitmap(src, max(1, (src.width * f).toInt()), max(1, (src.height * f).toInt()), true) else src
        val w = bmp.width; val h = bmp.height
        val px = IntArray(w * h); bmp.getPixels(px, 0, w, 0, 0, w, h)
        return android.graphics.Bitmap.createBitmap(apply(px, w, h, e, seed), w, h, android.graphics.Bitmap.Config.ARGB_8888)
    }

    /** How many grain patterns take turns on a picture layer, one per frame (30 a second). */
    const val grainPatterns = 6

    /** Which grain pattern shows at timeline time t (iOS: a new one every frame at 30 a second). */
    fun grainPattern(t: Double): Int = Math.floorMod(Math.round(t * 30).toInt(), grainPatterns)

    /** The effects without their grain (the rest is worked out once), and the grain alone. */
    fun split(e: Effects): Pair<Effects, Effects?> =
        if (e.grain <= 0) e to null
        else e.copy(grain = 0.0) to Effects(grain = e.grain, grainSize = e.grainSize)

    fun luma(r: Float, g: Float, b: Float) = 0.2126f * r + 0.7152f * g + 0.0722f * b
    private fun screen(a: Float, b: Float) = 1 - (1 - a) * (1 - b.coerceIn(0f, 1f))
    private fun smooth(a: Double, b: Double, x: Double): Double { val t = ((x - a) / (b - a)).coerceIn(0.0, 1.0); return t * t * (3 - 2 * t) }
    fun knee(x: Double, k: DoubleArray): Double = when {
        x <= k[0] -> 0.0
        x <= k[1] -> 0.08 * (x - k[0]) / max(k[1] - k[0], 1e-4)
        x <= k[2] -> 0.08 + 0.42 * (x - k[1]) / max(k[2] - k[1], 1e-4)
        else -> 0.5 + 0.5 * (x - k[2]) / max(1 - k[2], 1e-4)
    }
    private fun hash(x: Int, y: Int): Float {
        var v = x * 374761393 + y * 668265263
        v = (v xor (v ushr 13)) * 1274126177
        return ((v xor (v ushr 16)) and 0xFFFFFF) / 16777215f
    }
    /** The channel at (x, y) scaled outwards from the middle by k (bilinear). */
    private fun sample(c: FloatArray, w: Int, h: Int, x: Int, y: Int, k: Double): Float {
        val sx = (w / 2.0 + (x + 0.5 - w / 2.0) / k - 0.5).coerceIn(0.0, w - 1.0)
        val sy = (h / 2.0 + (y + 0.5 - h / 2.0) / k - 0.5).coerceIn(0.0, h - 1.0)
        val x0 = sx.toInt(); val y0 = sy.toInt(); val x1 = min(x0 + 1, w - 1); val y1 = min(y0 + 1, h - 1)
        val fx = (sx - x0).toFloat(); val fy = (sy - y0).toFloat()
        val a = c[y0 * w + x0] * (1 - fx) + c[y0 * w + x1] * fx
        val bb = c[y1 * w + x0] * (1 - fx) + c[y1 * w + x1] * fx
        return a * (1 - fy) + bb * fy
    }

    /** A Gaussian of sigma s pixels, as three box blurs each way (edges held). */
    fun blur(c: FloatArray, w: Int, h: Int, s: Double): FloatArray {
        if (s < 0.3) return c.copyOf()
        // three boxes of width ~ sqrt(12 s^2 / 3 + 1)
        val r = max(1, ((sqrt(4 * s * s + 1) - 1) / 2).toInt())
        var a = c.copyOf(); var t = FloatArray(c.size)
        repeat(3) {
            box(a, t, w, h, r, true); box(t, a, w, h, r, false)
        }
        return a
    }

    private fun box(src: FloatArray, dst: FloatArray, w: Int, h: Int, r: Int, across: Boolean) {
        val lines = if (across) h else w; val len = if (across) w else h
        val k = 1f / (2 * r + 1)
        for (l in 0 until lines) {
            fun at(i: Int) = src[if (across) l * w + i.coerceIn(0, len - 1) else i.coerceIn(0, len - 1) * w + l]
            var sum = 0f
            for (i in -r..r) sum += at(i)
            for (i in 0 until len) {
                dst[if (across) l * w + i else i * w + l] = sum * k
                sum += at(i + r + 1) - at(i - r)
            }
        }
    }
}
