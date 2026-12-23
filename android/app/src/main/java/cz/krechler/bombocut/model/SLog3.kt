// Port of Bombocut/Model/SLog3.swift: Sony S-Log3 footage to normal colours (Rec.709). The curve and the gamuts are the
// ones Sony publishes in "Technical Summary for S-Gamut3.Cine/S-Log3 and S-Gamut3/S-Log3" (Sony, 2014): the code value 420
// of 1023 is 18 % grey, 95 is black, 598 is 90 % white, and both gamuts have the white point of Rec.709 (D65), so no
// chromatic adaptation is needed.
//
// The picture then goes through the very looks the app has for Apple Log (the bundled Log*.cube files), so a Sony clip and
// an iPhone clip on one timeline feel related. S-Log3 reaches 1.7 stops higher than Apple Log, so everything above diffuse
// white is eased into that room first: nothing bright is cut off.
package cz.krechler.bombocut.model

import kotlin.math.log10
import kotlin.math.log2
import kotlin.math.pow

object SLog3 {
    /** The colours the camera recorded with the curve. `primaries`: CIE 1931 xy of red, green and blue (Sony's technical
     *  summary). */
    enum class Gamut(vararg val primaries: Double) {
        /** S-Gamut3.Cine */
        cine(0.766, 0.275, 0.225, 0.800, 0.089, -0.087),
        /** S-Gamut3 */
        full(0.730, 0.280, 0.140, 0.855, 0.100, -0.050);

        /** Linear camera colours to linear Rec.709 / Rec.2020. */
        val toRec709: DoubleArray get() = times(inverse(toXYZ(rec709)), toXYZ(primaries))
        val toRec2020: DoubleArray get() = times(inverse(toXYZ(rec2020)), toXYZ(primaries))
    }

    val rec709 = doubleArrayOf(0.640, 0.330, 0.300, 0.600, 0.150, 0.060)
    val rec2020 = doubleArrayOf(0.708, 0.292, 0.170, 0.797, 0.131, 0.046)

    // MARK: Matrices (3 x 3, row by row, times a color standing up)

    /** The matrix from linear RGB with these primaries (white D65) to CIE XYZ. */
    fun toXYZ(p: DoubleArray): DoubleArray {
        fun xyz(x: Double, y: Double) = doubleArrayOf(x / y, 1.0, (1 - x - y) / y)
        val c = List(3) { xyz(p[2 * it], p[2 * it + 1]) }
        val m = DoubleArray(9) { c[it % 3][it / 3] }
        val s = apply(inverse(m), xyz(0.3127, 0.3290))
        return DoubleArray(9) { m[it] * s[it % 3] }
    }

    fun apply(m: DoubleArray, v: DoubleArray) = DoubleArray(3) { m[3 * it] * v[0] + m[3 * it + 1] * v[1] + m[3 * it + 2] * v[2] }
    // rows times columns is the same sum whichever way a map is written down, so Place's helpers do
    private fun times(a: DoubleArray, b: DoubleArray): DoubleArray = Place.then(a, b)
    private fun inverse(m: DoubleArray): DoubleArray = Place.inverse(m)!!

    // MARK: Curves

    /** S-Log3 signal (0...1 = code 0...1023) to scene light (0.18 = 18 % grey, 1 = diffuse white). */
    fun light(y: Double): Double {
        val code = y * 1023
        if (code >= 171.2102946929) return 10.0.pow((code - 420) / 261.5) * (0.18 + 0.01) - 0.01
        return (code - 95) * 0.01125 / (171.2102946929 - 95)
    }

    /** Scene light to the S-Log3 signal. */
    fun signal(x: Double): Double {
        if (x >= 0.01125) return (420 + log10((x + 0.01) / (0.18 + 0.01)) * 261.5) / 1023
        return (x * (171.2102946929 - 95) / 0.01125 + 95) / 1023
    }

    /** Scene light to the Apple Log signal (Apple, "Apple Log Profile" white paper), the input of the bundled looks. */
    fun appleLog(x: Double): Double {
        val r0 = -0.05641088; val rt = 0.01; val c = 47.28711236; val b = 0.00964052; val g = 0.08550479; val d = 0.69336945
        if (x >= rt) return g * log2(x + b) + d
        return if (x > r0) c * (x - r0) * (x - r0) else 0.0
    }

    /** Diffuse white and S-Log3's brightest value, as Apple Log signals. */
    private val knee = appleLog(1.0)
    private val top = appleLog(light(1.0))

    /** The Apple Log signal with S-Log3's extra highlights eased in: unchanged up to diffuse white, then bending smoothly
     *  so S-Log3's brightest value lands exactly on 1. */
    fun eased(x: Double): Double {
        val p = appleLog(x)
        if (p <= knee) return p
        val u = minOf((p - knee) / (top - knee), 1.0); val slope = (top - knee) / (1 - knee)
        return knee + (1 - knee) * (slope * u + (1 - slope) * u * u)
    }

    // MARK: LUTs

    /**
     * The conversion as a LUT: S-Log3 in `gamut` to a finished Rec.709 picture, with the look of one of the Apple Log LUTs.
     * `neutral`: that LUT is one tone curve on linear Rec.709 (Log Neutral), so the exact matrix is used and only the curve
     * is read from it; otherwise the picture goes in as Apple Log (Rec.2020).
     */
    fun lut(gamut: Gamut, look: CubeLUT, neutral: Boolean): CubeLUT {
        fun lit(c: DoubleArray) = doubleArrayOf(light(c[0]), light(c[1]), light(c[2]))
        if (neutral) {
            val m = gamut.toRec709
            val n = look.size - 1.0
            val curve = DoubleArray(look.size) { val v = it / n; look.apply(doubleArrayOf(v, v, v))[1] }
            return CubeLUT.make(65) { c -> val rgb = apply(m, lit(c)); DoubleArray(3) { smooth(curve, eased(rgb[it])) } }
        }
        val m = gamut.toRec2020
        return CubeLUT.make(33) { c -> val rgb = apply(m, lit(c)); look.apply(DoubleArray(3) { eased(rgb[it]) }) }
    }

    /** Reads a rising curve between its points without corners (monotone cubic, so it never swings over). */
    fun smooth(v: DoubleArray, x: Double): Double {
        val n = v.size
        val u = x.coerceIn(0.0, 1.0) * (n - 1); val i = minOf(u.toInt(), n - 2); val t = u - i
        fun step(k: Int) = v[(k + 1).coerceIn(1, n - 1)] - v[k.coerceIn(0, n - 2)]
        fun tangent(k: Int): Double { val a = step(k - 1); val b = step(k); return if (a * b <= 0) 0.0 else 2 * a * b / (a + b) }
        val a = v[i]; val b = v[i + 1]; val ta = tangent(i); val tb = tangent(i + 1)
        val t2 = t * t; val t3 = t2 * t
        return (2 * t3 - 3 * t2 + 1) * a + (t3 - 2 * t2 + t) * ta + (3 * t2 - 2 * t3) * b + (t3 - t2) * tb
    }
}
