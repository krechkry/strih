// The numbers the Stage works in, the same as in the iPhone's Core Image: video as it is encoded (Rec. 709; for an HDR
// export HLG in BT.2020), and everything drawn (texts, pictures, plain colors, all sRGB) brought into them. Both formulas
// were measured from Core Image on a Mac.
package cz.krechler.bombocut.engine

import kotlin.math.exp
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.pow
import kotlin.math.sqrt

object Ink {
    /** A drawn color for Rec. 709 with Core Image's gamma of 2.4: dark colors come out brighter than their sRGB numbers. */
    fun light(v: Double): Double = if (v <= 0) 0.0 else (if (v <= 0.04045) v / 12.92 else ((v + 0.055) / 1.055).pow(2.4)).pow(1 / 2.4)

    fun rgb(r: Double, g: Double, b: Double, hdr: Boolean): FloatArray =
        if (hdr) hlg(LookMath.srgbDecode(doubleArrayOf(max(r, 0.0), max(g, 0.0), max(b, 0.0)))).let { c -> FloatArray(3) { c[it].toFloat() } }
        else floatArrayOf(light(r).toFloat(), light(g).toFloat(), light(b).toFloat())

    // MARK: HLG

    /** Plain white (sRGB 1) is 75 % of the signal, as BT.2408 has it. */
    const val WHITE = 0.26496

    fun oetf(x: Double): Double = if (x <= 1 / 12.0) sqrt(3 * max(x, 0.0)) else 0.17883277 * ln(12 * x - 0.28466892) + 0.55991073
    fun eotf(v: Double): Double = if (v <= 0.5) max(v, 0.0).let { it * it / 3 } else (exp((v - 0.55991073) / 0.17883277) + 0.28466892) / 12

    /** Light in Rec. 709 colors (1 = plain white) as the HLG signal. */
    fun hlg(c: DoubleArray): DoubleArray {
        val o = doubleArrayOf(0.627404 * c[0] + 0.329283 * c[1] + 0.043313 * c[2], 0.069097 * c[0] + 0.919540 * c[1] + 0.011362 * c[2],
                              0.016391 * c[0] + 0.088013 * c[1] + 0.895595 * c[2])
        // from how it looks on the screen back to the scene (gamma 1.2), by the brightness half way between luma and the
        // strongest color
        val y = (0.2627 * o[0] + 0.6780 * o[1] + 0.0593 * o[2] + max(o[0], max(o[1], o[2]))) / 2
        val k = if (y <= 0) 0.0 else WHITE * y.pow(1 / 1.2 - 1)
        return DoubleArray(3) { oetf(o[it] * k) }
    }

    /** The same in GLSL. */
    const val HLG = """
        vec3 oetf(vec3 x) {
          x = max(x, 0.0);
          return mix(0.17883277 * log(max(12.0 * x - 0.28466892, 0.0001)) + 0.55991073, sqrt(3.0 * x), step(x, vec3(1.0 / 12.0)));
        }
        vec3 eotf(vec3 v) {
          v = max(v, 0.0);
          return mix((exp((v - 0.55991073) / 0.17883277) + 0.28466892) / 12.0, v * v / 3.0, step(v, vec3(0.5)));
        }
        vec3 hlg(vec3 c) {
          vec3 o = max(vec3(dot(c, vec3(0.627404, 0.329283, 0.043313)), dot(c, vec3(0.069097, 0.919540, 0.011362)), dot(c, vec3(0.016391, 0.088013, 0.895595))), 0.0);
          float y = 0.5 * (dot(o, vec3(0.2627, 0.6780, 0.0593)) + max(o.r, max(o.g, o.b)));
          return oetf(o * (y > 0.0 ? 0.26496 * pow(y, 1.0 / 1.2 - 1.0) : 0.0));
        }
    """

    /** Color tables, filters and the chroma key are made for Rec. 709 numbers: the way there from HLG and back (iOS: Core
     *  Image's cubes in a color space of their own; what is brighter than plain white is cut off there too). */
    const val TABLES = HLG + """
        vec3 to709(vec3 v) {
          vec3 s = eotf(v);
          float m = 0.5 * (dot(s, vec3(0.2627, 0.6780, 0.0593)) + max(s.r, max(s.g, s.b)));
          vec3 o = m > 0.0 ? s / (0.26496 * pow(pow(m / 0.26496, 1.2), 1.0 / 1.2 - 1.0)) : vec3(0.0);
          return pow(max(vec3(dot(o, vec3(1.660491, -0.587641, -0.072850)), dot(o, vec3(-0.124550, 1.132900, -0.008349)), dot(o, vec3(-0.018151, -0.100579, 1.118730))), 0.0), vec3(1.0 / 2.4));
        }
        vec3 from709(vec3 v) { return hlg(pow(max(v, 0.0), vec3(2.4))); }
    """

    private const val HEAD = """
        precision highp float;
        uniform sampler2D uTex;
        varying vec2 vUv;"""
    // MARK: an HDR export: Media3 works with light (BT.2020), the Stage with the HLG signal

    /** A frame of standard footage (Rec. 709 light by Media3's curve): plain white at 75 % like on iOS. */
    private const val FROM_709 = HEAD + HLG + """
        void main() {
          vec4 c = texture2D(uTex, vUv);
          vec3 x = clamp(c.rgb, 0.0, 1.0);
          vec3 v = mix(1.099 * pow(max(x, 0.0001), vec3(0.45)) - 0.099, x * 4.5, step(x, vec3(0.018)));
          gl_FragColor = vec4(hlg(pow(max(v, 0.0), vec3(2.4))), c.a);
        }"""
    private const val FROM_HLG = HEAD + HLG + """
        void main() { vec4 c = texture2D(uTex, vUv); gl_FragColor = vec4(oetf(c.rgb), c.a); }"""
    /** HDR10 (1 = 10 000 nits): how it looks on a 1000 nit screen, back to HLG's scene. */
    private const val FROM_PQ = HEAD + HLG + """
        void main() {
          vec4 c = texture2D(uTex, vUv);
          vec3 x = clamp(c.rgb * 10.0, 0.0, 1.0);
          float y = dot(x, vec3(0.2627, 0.6780, 0.0593));
          gl_FragColor = vec4(oetf(x * (y > 0.0 ? pow(y, 1.0 / 1.2 - 1.0) : 0.0)), c.a);
        }"""

    /** The shader for footage with this color transfer (HdrExport.transfer). */
    fun fromLight(transfer: Int?): String = when (transfer) {
        android.media.MediaFormat.COLOR_TRANSFER_HLG -> FROM_HLG
        android.media.MediaFormat.COLOR_TRANSFER_ST2084 -> FROM_PQ
        else -> FROM_709
    }

    /** The finished frame back into light for the encoder's side. */
    const val TO_LIGHT = HEAD + HLG + """
        void main() { vec4 c = texture2D(uTex, vUv); gl_FragColor = vec4(min(eotf(c.rgb), 1.0), 1.0); }"""

    /** A frame of the Stage in Rec. 709 numbers and back, its shape kept (for an effect that thinks in colors). */
    const val AS_709 = HEAD + TABLES + """
        void main() { vec4 c = texture2D(uTex, vUv); gl_FragColor = vec4((c.a > 0.0001 ? to709(c.rgb / c.a) : vec3(0.0)) * c.a, c.a); }"""
    const val AS_HLG = HEAD + TABLES + """
        void main() { vec4 c = texture2D(uTex, vUv); gl_FragColor = vec4((c.a > 0.0001 ? from709(c.rgb / c.a) : vec3(0.0)) * c.a, c.a); }"""

    private const val SRGB = """
        vec3 lin(vec3 v) { return mix(pow((max(v, 0.0) + 0.055) / 1.055, vec3(2.4)), v / 12.92, step(v, vec3(0.04045))); }"""

    /** A bitmap (sRGB, its first row on top) as a frame of the Stage. */
    const val BITMAP = HEAD + SRGB + """
        void main() {
          vec4 c = texture2D(uTex, vec2(vUv.x, 1.0 - vUv.y));
          vec3 v = c.a > 0.0001 ? min(c.rgb / c.a, 1.0) : vec3(0.0);
          gl_FragColor = vec4(pow(lin(v), vec3(1.0 / 2.4)) * c.a, c.a);
        }"""
    const val BITMAP_HDR = HEAD + SRGB + HLG + """
        void main() {
          vec4 c = texture2D(uTex, vec2(vUv.x, 1.0 - vUv.y));
          vec3 v = c.a > 0.0001 ? min(c.rgb / c.a, 1.0) : vec3(0.0);
          gl_FragColor = vec4(hlg(lin(v)) * c.a, c.a);
        }"""
}
