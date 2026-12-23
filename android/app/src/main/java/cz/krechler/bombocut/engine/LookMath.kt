// The Adjust light / color math of Bombocut/Engine/EffectsRenderer.swift (`color`), on one pixel, in the
// compositor's working space (Rec. 709 encoded values, 0...1). The reference for the GPU shader (LookShader.kt);
// checked against the iPhone's own renders (shared/parity/colors.json, ColorParityTest).
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.Effects
import kotlin.math.pow

object LookMath {
    /** Rec. 709 luma (Core Image's CIColorControls). */
    private const val LR = 0.2125; private const val LG = 0.7154; private const val LB = 0.0721

    /** Exposure, contrast, saturation, temperature and tint are straight sums: one 3 x 4 matrix (a row per channel, the
     *  offset last). Nothing is cut at black or white there, like Core Image's half floats. */
    fun plain(e: Effects): DoubleArray {
        val zero = plainSteps(DoubleArray(3), e)
        val out = DoubleArray(12)
        for (k in 0..2) {
            val c = plainSteps(DoubleArray(3) { if (it == k) 1.0 else 0.0 }, e)
            for (r in 0..2) out[r * 4 + k] = c[r] - zero[r]
        }
        for (r in 0..2) out[r * 4 + 3] = zero[r]
        return out
    }

    /** `b` after `a`, mixed in at `k`. */
    fun plainThen(a: DoubleArray, b: DoubleArray, k: Double): DoubleArray = DoubleArray(12) { i ->
        val r = i / 4; val c = i % 4
        var v = if (c == 3) b[r * 4 + 3] else 0.0
        for (j in 0..2) v += b[r * 4 + j] * a[j * 4 + c]
        a[i] + (v - a[i]) * k
    }

    /** The rest of Adjust (tones, curves, colors one by one) needs a table. */
    fun needsTable(e: Effects) = e.highlights != 0.0 || e.shadows != 0.0 || e.hasCurves || e.hasHSL

    fun color(rgb: DoubleArray, e: Effects): DoubleArray = tones(plainSteps(rgb, e), e)

    private fun plainSteps(rgb: DoubleArray, e: Effects): DoubleArray {
        var c = rgb.copyOf()
        if (e.exposure != 0.0) {
            // CIExposureAdjust: times 2^EV, EV = exposure * 2, on the working space's values (iOS composes in
            // encoded Rec. 709, so this is on the encoded values, checked against colors.json)
            val k = 2.0.pow(e.exposure * 2)
            c = DoubleArray(3) { c[it] * k }
        }
        if (e.contrast != 0.0 || e.saturation != 0.0) {
            // CIColorControls: saturation around luma, then contrast around 0.5
            val sat = 1 + e.saturation
            val con = 1 + e.contrast * 0.5
            val l = c[0] * LR + c[1] * LG + c[2] * LB
            c = DoubleArray(3) { l + (c[it] - l) * sat }
            c = DoubleArray(3) { (c[it] - 0.5) * con + 0.5 }
        }
        if (e.temperature != 0.0 || e.tint != 0.0) c = temperatureTint(c, 6500 + e.temperature * 3000, e.tint * 60)
        return c
    }

    /** Shadows and highlights, the curves and the colors one by one, cut at black and white. */
    fun tones(rgb: DoubleArray, e: Effects): DoubleArray {
        var c = rgb
        if (e.highlights != 0.0 || e.shadows != 0.0) {
            // the tone curve works in sRGB, like the eye sees it
            val s = srgbEncode(toLinear(c))
            c = fromLinear(srgbDecode(DoubleArray(3) { ToneLift.value(s[it], e.shadows, e.highlights) }))
        }
        // Advanced: the tone curves (all channels, then each channel's own), then hue / saturation / lightness per
        // color band, both in sRGB like iOS (CIColorCurves and CIColorCubeWithColorSpace with the sRGB space)
        if (e.hasCurves) {
            val s = srgbEncode(toLinear(c)).map { it.coerceIn(0.0, 1.0) }
            val m = DoubleArray(3) { cz.krechler.bombocut.model.ToneCurve.value(e.curve, s[it]) }
            val out = doubleArrayOf(cz.krechler.bombocut.model.ToneCurve.value(e.curveR, m[0]),
                                    cz.krechler.bombocut.model.ToneCurve.value(e.curveG, m[1]),
                                    cz.krechler.bombocut.model.ToneCurve.value(e.curveB, m[2]))
            c = fromLinear(srgbDecode(out))
        }
        if (e.hasHSL) {
            val s = srgbEncode(toLinear(c)).map { it.coerceIn(0.0, 1.0) }.toDoubleArray()
            c = fromLinear(srgbDecode(hsl(s, e.hslHue, e.hslSat, e.hslLum)))
        }
        return DoubleArray(3) { c[it].coerceIn(0.0, 1.0) }
    }

    // MARK: HSL (EffectsRenderer.swift makeCube, per color instead of a 25-step cube; the LUT samples it anyway)

    /** How much each band applies to a hue: full at its center, fading out towards the neighbouring bands. */
    private fun weights(h: Double): DoubleArray {
        val centers = cz.krechler.bombocut.model.HSLBand.entries.map { it.hue }
        val w = DoubleArray(centers.size)
        for (i in centers.indices) {
            val a = centers[i]
            val b = centers[(i + 1) % centers.size] + if (i + 1 == centers.size) 360.0 else 0.0
            var hh = h
            if (hh < a) hh += 360
            if (hh >= a && hh < b) {
                val f = (hh - a) / (b - a)
                val sm = f * f * (3 - 2 * f)
                w[i] = 1 - sm
                w[(i + 1) % centers.size] = sm
                break
            }
        }
        return w
    }

    /** Hue (bands of 30 degrees), saturation and lightness per color band on an sRGB color. */
    fun hsl(rgb: DoubleArray, hue: List<Double>, sat: List<Double>, lum: List<Double>): DoubleArray {
        val r = rgb[0]; val g = rgb[1]; val b = rgb[2]
        val mx = maxOf(r, g, b); val mn = minOf(r, g, b)
        var l = (mx + mn) / 2
        val d = mx - mn
        if (d <= 1e-5) return rgb.copyOf()
        var s = d / (1 - kotlin.math.abs(2 * l - 1))
        var h = when (mx) {
            r -> 60 * (((g - b) / d) % 6)
            g -> 60 * ((b - r) / d + 2)
            else -> 60 * ((r - g) / d + 4)
        }
        if (h < 0) h += 360
        val w = weights(h)
        var dh = 0.0; var ds = 0.0; var dl = 0.0
        for (k in 0 until 8) if (w[k] > 0) { dh += w[k] * hue[k]; ds += w[k] * sat[k]; dl += w[k] * lum[k] }
        // grays have no hue: the less color, the less it changes
        val chroma = minOf(1.0, s)
        h = (h + dh * 30) % 360
        if (h < 0) h += 360
        s = (s * (1 + ds)).coerceIn(0.0, 1.0)
        l = (l + dl * 0.25 * chroma).coerceIn(0.0, 1.0)
        val c = (1 - kotlin.math.abs(2 * l - 1)) * s
        val x = c * (1 - kotlin.math.abs((h / 60) % 2 - 1))
        val m = l - c / 2
        val (r1, g1, b1) = when ((h / 60).toInt() % 6) {
            0 -> Triple(c, x, 0.0)
            1 -> Triple(x, c, 0.0)
            2 -> Triple(0.0, c, x)
            3 -> Triple(0.0, x, c)
            4 -> Triple(x, 0.0, c)
            else -> Triple(c, 0.0, x)
        }
        return doubleArrayOf(r1 + m, g1 + m, b1 + m)
    }

    // MARK: Temperature and tint (CITemperatureAndTint: the scene was lit by `neutral`, show it as 6500 K)

    private fun temperatureTint(c: DoubleArray, kelvin: Double, tint: Double): DoubleArray {
        val src = whiteXYZ(kelvin, tint)
        val dst = whiteXYZ(6500.0, 0.0)
        // von Kries in Bradford cone space, on the working space's (encoded Rec. 709) values like Core Image:
        // colors.json fits a 3x3 matrix on encoded values to within a level
        val bs = mul(BRADFORD, src); val bd = mul(BRADFORD, dst)
        val xyz = mul(RGB2XYZ, c)
        val cone = mul(BRADFORD, xyz)
        val adapted = DoubleArray(3) { cone[it] * bd[it] / bs[it] }
        return mul(XYZ2RGB, mul(BRADFORD_INV, adapted))
    }

    /** White point of a light at `kelvin` (Planckian locus, Kim et al.), shifted along the isotherm by tint (Duv*3000). */
    private fun whiteXYZ(kelvin: Double, tint: Double): DoubleArray {
        val t = kelvin.coerceIn(1667.0, 25000.0)
        val x = if (t <= 4000) -0.2661239e9 / t.pow(3) - 0.2343589e6 / t.pow(2) + 0.8776956e3 / t + 0.179910
                else -3.0258469e9 / t.pow(3) + 2.1070379e6 / t.pow(2) + 0.2226347e3 / t + 0.240390
        val y = when {
            t <= 2222 -> -1.1063814 * x.pow(3) - 1.34811020 * x.pow(2) + 2.18555832 * x - 0.20219683
            t <= 4000 -> -0.9549476 * x.pow(3) - 1.37418593 * x.pow(2) + 2.09137015 * x - 0.16748867
            else -> 3.0817580 * x.pow(3) - 5.87338670 * x.pow(2) + 3.75112997 * x - 0.37001483
        }
        // tint: the light's white moves this far in CIE 1960 uv per tint unit (fitted to colors.json at 6500 K:
        // + tint says the light was greener, so the picture turns magenta)
        var u = 4 * x / (-2 * x + 12 * y + 3)
        var v = 6 * y / (-2 * x + 12 * y + 3)
        u += -0.000265 * tint; v += 0.000195 * tint
        val xx = 3 * u / (2 * u - 8 * v + 4)
        val yy = 2 * v / (2 * u - 8 * v + 4)
        return doubleArrayOf(xx / yy, 1.0, (1 - xx - yy) / yy)
    }

    private val RGB2XYZ = arrayOf(doubleArrayOf(0.4124, 0.3576, 0.1805), doubleArrayOf(0.2126, 0.7152, 0.0722), doubleArrayOf(0.0193, 0.1192, 0.9505))
    private val XYZ2RGB = arrayOf(doubleArrayOf(3.2406, -1.5372, -0.4986), doubleArrayOf(-0.9689, 1.8758, 0.0415), doubleArrayOf(0.0557, -0.2040, 1.0570))
    private val BRADFORD = arrayOf(doubleArrayOf(0.8951, 0.2664, -0.1614), doubleArrayOf(-0.7502, 1.7135, 0.0367), doubleArrayOf(0.0389, -0.0685, 1.0296))
    private val BRADFORD_INV = arrayOf(doubleArrayOf(0.9869929, -0.1470543, 0.1599627), doubleArrayOf(0.4323053, 0.5183603, 0.0492912), doubleArrayOf(-0.0085287, 0.0400428, 0.9684867))
    private fun mul(m: Array<DoubleArray>, v: DoubleArray) = DoubleArray(3) { m[it][0] * v[0] + m[it][1] * v[1] + m[it][2] * v[2] }

    // MARK: Transfer curves

    /** Rec. 709 (as Core Image's itur_709 space): encoded -> linear light. */
    // Core Image's itur_709 working space decodes with a plain 2.4 gamma (BT.1886), not the camera curve:
    // colors.json's Shadows / Highlights match exactly with it
    fun toLinear(c: DoubleArray) = DoubleArray(3) { maxOf(c[it], 0.0).pow(2.4) }
    fun fromLinear(c: DoubleArray) = DoubleArray(3) { maxOf(c[it], 0.0).pow(1 / 2.4) }
    fun srgbEncode(c: DoubleArray) = DoubleArray(3) { val v = maxOf(c[it], 0.0); if (v <= 0.0031308) 12.92 * v else 1.055 * v.pow(1 / 2.4) - 0.055 }
    fun srgbDecode(c: DoubleArray) = DoubleArray(3) { val v = c[it]; if (v <= 0.04045) v / 12.92 else ((v + 0.055) / 1.055).pow(2.4) }
}

/** The Shadows / Highlights tone curve (EffectsRenderer.swift `ToneLift`), 1:1. */
object ToneLift {
    fun value(x: Double, shadows: Double, highlights: Double): Double {
        var y = x.coerceIn(0.0, 1.0)
        if (shadows != 0.0) y = lift(y, shadows)
        if (highlights != 0.0) y = 1 - lift(1 - y, -highlights)
        return y.coerceIn(0.0, 1.0)
    }

    private fun lift(x: Double, amount: Double): Double {
        val a = amount.coerceIn(-1.0, 1.0)
        val k = if (a > 0) 2.4 * a else 0.9 * a
        return x * (1 + k * (1 - x).pow(4))
    }
}
