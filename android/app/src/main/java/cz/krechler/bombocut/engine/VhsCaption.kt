// Ported from Bombocut/Engine/CaptionRenderer.swift vhsLook (VHS retro captions): a soft blur, red and blue pulled apart
// sideways, scanlines across the letters and a little noise. Core Image works in linear light on premultiplied colors
// with half-soft stripes, so the same is worked out here pixel by pixel (measured against iOS on flat pictures).
package cz.krechler.bombocut.engine

import kotlin.math.ceil
import kotlin.math.exp
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

object VhsCaption {
    private val linear = FloatArray(256) { val v = it / 255.0; (if (v <= 0.04045) v / 12.92 else ((v + 0.055) / 1.055).pow(2.4)).toFloat() }
    private val encoded = IntArray(4097) { val v = it / 4096.0; ((if (v <= 0.0031308) v * 12.92 else 1.055 * v.pow(1 / 2.4) - 0.055) * 255).let { e -> Math.round(e).toInt() } }

    /** The scanlines' light at a row: `up` counts from the picture's bottom, every other stripe goes down to 0.7. */
    internal fun stripe(up: Double, width: Double): Float {
        val soft = width * 0.4 / 2
        val at = (up - 150) / (2 * width)
        val p = (at - floor(at)) * 2 * width          // 0 ..< width dark, up to 2 * width light
        fun step(x: Double) = ((x + soft) / (2 * soft)).coerceIn(0.0, 1.0).let { it * it * (3 - 2 * it) }
        val dark = if (p < width / 2) step(p) else if (p < width * 1.5) 1 - step(p - width) else step(p - 2 * width)
        return (1 - dark * (1 - linear[179])).toFloat()
    }

    /** The look on a picture's pixels (ARGB, not premultiplied). `frame`: which noise, new 15 times a second. */
    fun look(px: IntArray, w: Int, h: Int, frame: Int, fontSize: Double): IntArray {
        val n = w * h
        val planes = Array(4) { FloatArray(n) }       // red, green, blue, alpha: linear, premultiplied
        for (i in 0 until n) {
            val p = px[i]; val a = (p ushr 24) / 255f
            if (a == 0f) continue
            planes[0][i] = linear[(p shr 16) and 0xFF] * a; planes[1][i] = linear[(p shr 8) and 0xFF] * a
            planes[2][i] = linear[p and 0xFF] * a; planes[3][i] = a
        }
        blur(planes, w, h, fontSize * 0.012)
        val (red, green, blue, alpha) = planes
        val shift = max(1.0, fontSize * 0.04)
        val whole = floor(shift).toInt(); val part = (shift - whole).toFloat()
        val width = max(1.0, fontSize * 0.045)
        var seed = (frame.toLong() * 2654435761L) xor 0x5DEECE66DL
        val out = IntArray(n)
        for (y in 0 until h) {
            val row = y * w
            val light = stripe(h - y - 0.5, width)
            // a plane moved right (dir 1) or left (-1) by the shift, between two pixels
            fun moved(p: FloatArray, x: Int, dir: Int): Float {
                val a = x - dir * whole; val b = a - dir
                return (if (a in 0 until w) p[row + a] * (1 - part) else 0f) + (if (part > 0 && b in 0 until w) p[row + b] * part else 0f)
            }
            for (x in 0 until w) {
                val a = max(alpha[row + x], max(moved(alpha, x, 1), moved(alpha, x, -1)))
                if (a < 0.045f) continue                 // the scanlines are cut out by the letters once more: a * a
                seed = seed * 6364136223846793005L + 1442695040888963407L
                val grain = ((seed ushr 48) and 0xFF) / 255f * 0.12f
                val hold = (1 - ((seed ushr 40) and 0xFF) / 255f * 0.12f) * light / a
                fun ch(v: Float) = encoded[(min(1f, v * hold + grain) * 4096).toInt()]
                out[row + x] = ((min(1f, a * a) * 255 + 0.5f).toInt() shl 24) or
                    (ch(moved(red, x, 1)) shl 16) or (ch(green[row + x]) shl 8) or ch(moved(blue, x, -1))
            }
        }
        return out
    }

    /** Gaussian blur of the planes, the picture's edge pixels carry on outside. */
    private fun blur(planes: Array<FloatArray>, w: Int, h: Int, sigma: Double) {
        if (sigma < 0.15) return
        val r = ceil(sigma * 3).toInt()
        val k = FloatArray(r + 1) { exp(-it * it / (2 * sigma * sigma)).toFloat() }
        val sum = k[0] + 2 * (1..r).sumOf { k[it].toDouble() }.toFloat()
        for (i in k.indices) k[i] /= sum
        val tmp = FloatArray(w * h)
        for (p in planes) {
            for (y in 0 until h) { val o = y * w
                for (x in 0 until w) {
                    var v = p[o + x] * k[0]
                    for (j in 1..r) v += (p[o + max(0, x - j)] + p[o + min(w - 1, x + j)]) * k[j]
                    tmp[o + x] = v
                }
            }
            for (y in 0 until h) { val o = y * w
                for (x in 0 until w) p[o + x] = tmp[o + x] * k[0]
                for (j in 1..r) { val u = max(0, y - j) * w; val d = min(h - 1, y + j) * w; val f = k[j]
                    for (x in 0 until w) p[o + x] += (tmp[u + x] + tmp[d + x]) * f
                }
            }
        }
    }
}
