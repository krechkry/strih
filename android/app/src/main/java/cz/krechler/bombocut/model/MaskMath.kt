// Android side of iOS SubjectMasker.refine / fitted (Bombocut/Engine/SubjectMasker.swift, 1.4): the subject mask's
// edge settings worked out on the small mask itself (white = subject, 0...1, row by row from the top-left), before it
// goes to the GPU. iOS grows / shrinks with a round morphology filter and softens with a Gaussian on the canvas; here
// the same sizes (a share of the short side) are used on the mask: a square max / min and a Gaussian.
package cz.krechler.bombocut.model

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

object MaskMath {
    /** Grow (+) / shrink (-), soften and invert a mask, like iOS `SubjectMasker.refine` (plus Vision's hair of blur). */
    fun refine(m: FloatArray, w: Int, h: Int, mask: SubjectMask): FloatArray {
        val short = min(w, h).toDouble()
        var out = m
        // Vision's own mask gets sigma 1.5 at 512 px detail (`fitted`): the same share of the short side here
        out = blur(out, w, h, short * 1.5 / 288)
        val r = abs(mask.grow) * short * 0.025
        if (r >= 0.5) out = morph(out, w, h, r.roundToInt().coerceAtLeast(1), mask.grow > 0)
        val sigma = mask.feather * short * 0.012
        if (sigma >= 0.3) out = blur(out, w, h, sigma)
        if (mask.invert) out = FloatArray(out.size) { 1f - out[it] }
        return out
    }

    /** Square max (grow) or min (shrink) filter of radius `r`, one direction at a time. */
    fun morph(m: FloatArray, w: Int, h: Int, r: Int, grow: Boolean): FloatArray {
        val tmp = FloatArray(m.size)
        val out = FloatArray(m.size)
        for (y in 0 until h) for (x in 0 until w) {
            var v = if (grow) 0f else 1f
            for (k in max(0, x - r)..min(w - 1, x + r)) { val s = m[y * w + k]; v = if (grow) max(v, s) else min(v, s) }
            tmp[y * w + x] = v
        }
        for (y in 0 until h) for (x in 0 until w) {
            var v = if (grow) 0f else 1f
            for (k in max(0, y - r)..min(h - 1, y + r)) { val s = tmp[k * w + x]; v = if (grow) max(v, s) else min(v, s) }
            out[y * w + x] = v
        }
        return out
    }

    /** A Gaussian of `sigma` pixels, one direction at a time (edges held, like a clamped image). */
    fun blur(m: FloatArray, w: Int, h: Int, sigma: Double): FloatArray {
        if (sigma < 0.3) return m
        val r = max(1, kotlin.math.ceil(3 * sigma).toInt())
        val k = FloatArray(2 * r + 1) { i -> val d = (i - r).toDouble(); kotlin.math.exp(-d * d / (2 * sigma * sigma)).toFloat() }
        val sum = k.sum(); for (i in k.indices) k[i] /= sum
        return pass(pass(m, w, h, k, r, true), w, h, k, r, false)
    }

    private fun pass(m: FloatArray, w: Int, h: Int, k: FloatArray, r: Int, rows: Boolean): FloatArray {
        val out = FloatArray(m.size)
        for (y in 0 until h) for (x in 0 until w) {
            var s = 0f
            for (i in -r..r) {
                val v = if (rows) m[y * w + (x + i).coerceIn(0, w - 1)] else m[(y + i).coerceIn(0, h - 1) * w + x]
                s += v * k[i + r]
            }
            out[y * w + x] = s
        }
        return out
    }

    /** Between two stored masks: `f` of the way from a to b. */
    fun lerp(a: FloatArray, b: FloatArray, f: Float): FloatArray =
        if (f <= 0f) a else if (f >= 1f) b else FloatArray(a.size) { a[it] + (b[it] - a[it]) * f }

    /** A model's output stretched to w x h (bilinear), clamped to 0...1. */
    fun resize(src: FloatArray, sw: Int, sh: Int, w: Int, h: Int): FloatArray = FloatArray(w * h) { i ->
        val x = ((i % w) + 0.5) * sw / w - 0.5; val y = ((i / w) + 0.5) * sh / h - 0.5
        val x0 = x.toInt().coerceIn(0, sw - 1); val y0 = y.toInt().coerceIn(0, sh - 1)
        val x1 = min(sw - 1, x0 + 1); val y1 = min(sh - 1, y0 + 1)
        val fx = (x - x0).toFloat().coerceIn(0f, 1f); val fy = (y - y0).toFloat().coerceIn(0f, 1f)
        val top = src[y0 * sw + x0] * (1 - fx) + src[y0 * sw + x1] * fx
        val bot = src[y1 * sw + x0] * (1 - fx) + src[y1 * sw + x1] * fx
        (top * (1 - fy) + bot * fy).coerceIn(0f, 1f)
    }
}
