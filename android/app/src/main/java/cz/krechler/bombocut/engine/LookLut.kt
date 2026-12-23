// A clip's Adjust light / color as a 3D LUT built from LookMath (the iPhone's EffectsRenderer.color math), applied
// by Media3 on the GPU. Same numbers as the reference, no second shader to keep in step. Keyframed looks (a LUT per
// moment) come with the look engine.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.util.LruCache
import androidx.media3.effect.SingleColorLut
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.FilterLooks
import cz.krechler.bombocut.model.LUTLibrary
import cz.krechler.bombocut.model.LookFilter
import kotlin.math.roundToInt

object LookLut {
    const val SIZE = 33

    /**
     * How many points a side a filter's own table needs when SIZE is too coarse for its .cube, else null: Sony S-Log3's
     * neutral conversions and your 65 point LUTs (iOS draws every .cube at its own size; from 33 points a grey of S-Log3
     * Neutral is up to 2.7 of 255 off, a strong color a lot more). The table lies as one row of slices, so a GPU that takes
     * pictures at most `widest` pixels wide may get one point less, which is still within 1.
     */
    fun ownSize(f: LookFilter?, widest: Int): Int? {
        val n = f?.takeIf { it.own == null }?.let { LUTLibrary.cube(it.id) }?.size ?: return null
        return when { n <= SIZE || widest < 64 * 64 -> null; widest >= 65 * 65 -> 65; else -> 64 }
    }

    private val cache = LruCache<List<Any?>, SingleColorLut>(24)

    /** A built-in filter on a color (after Adjust), mixed in at its strength (iOS FilterRenderer). */
    fun filtered(c: DoubleArray, f: LookFilter?): DoubleArray {
        if (f == null || f.strength <= 0.001 || !usable(f)) return c
        // a look saved from Adjust (its color part, the same math as Adjust), a .cube (the log looks, your own) or a
        // built-in formula
        val own = f.ownEffects
        val o = if (own != null) LookMath.color(c, own)
                else LUTLibrary.cube(f.id)?.apply(c) ?: FilterLooks.apply(f.id, c)
        val k = f.strength.coerceIn(0.0, 1.0)
        return DoubleArray(3) { i -> (c[i] + (o[i] - c[i]) * k).coerceIn(0.0, 1.0) }
    }

    /** A filter that can be drawn: your own saved look, or a known id. */
    fun usable(f: LookFilter) = f.own != null || known(f.id)

    fun known(id: String) = if (LUTLibrary.isLut(id)) LUTLibrary.cube(id) != null else FilterLibrary.def(id) != null

    /** The cube for these effects and filter: cube[r][g][b] = ARGB of what that color becomes. */
    fun cube(e: Effects, n: Int = SIZE, filter: LookFilter? = null, outer: Effects? = null, outerFilter: LookFilter? = null): Array<Array<IntArray>> {
        fun slice(r: Int) = Array(n) { g ->
            IntArray(n) { b ->
                var out = filtered(LookMath.color(doubleArrayOf(r / (n - 1.0), g / (n - 1.0), b / (n - 1.0)), e), filter)
                // a Stack's look and filter on top of the clip's (iOS: the Stack draws its clips, then its own look)
                if (outer != null) out = filtered(LookMath.color(out, outer), outerFilter)
                val R = (out[0] * 255).roundToInt(); val G = (out[1] * 255).roundToInt(); val B = (out[2] * 255).roundToInt()
                (0xFF shl 24) or (R shl 16) or (G shl 8) or B
            }
        }
        if (n <= SIZE) return Array(n) { slice(it) }
        // a big one on all cores: it is made while a frame waits
        val all = arrayOfNulls<Array<IntArray>>(n)
        java.util.stream.IntStream.range(0, n).parallel().forEach { all[it] = slice(it) }
        return Array(n) { all[it]!! }
    }

    /** Media3's LUT effect for a clip's look, nil when it changes nothing. */
    fun effect(e: Effects, filter: LookFilter? = null, outer: Effects? = null, outerFilter: LookFilter? = null): SingleColorLut? {
        val f = filter?.takeIf { it.strength > 0.001 && usable(it) }
        val of = outerFilter?.takeIf { it.strength > 0.001 && usable(it) }
        val o = outer?.takeIf { it.hasColor || of != null }
        if (!e.hasColor && f == null && o == null && of == null) return null
        val key = listOf(e, f, o, of)
        cache.get(key)?.let { return it }
        return SingleColorLut.createFromCube(cube(e, filter = f, outer = o ?: of?.let { Effects() }, outerFilter = of)).also { cache.put(key, it) }
    }

    /** A color through the cube (trilinear), for pictures drawn on the CPU. */
    fun lookup(cube: Array<Array<IntArray>>, r: Double, g: Double, b: Double): Int {
        val n = cube.size
        val x = r.coerceIn(0.0, 1.0) * (n - 1); val y = g.coerceIn(0.0, 1.0) * (n - 1); val z = b.coerceIn(0.0, 1.0) * (n - 1)
        val x0 = minOf(x.toInt(), n - 2); val y0 = minOf(y.toInt(), n - 2); val z0 = minOf(z.toInt(), n - 2)
        val fx = x - x0; val fy = y - y0; val fz = z - z0
        var out = 0xFF shl 24
        for (sh in intArrayOf(16, 8, 0)) {
            fun c(i: Int, j: Int, k: Int) = (cube[i][j][k] shr sh and 0xFF).toDouble()
            val c00 = c(x0, y0, z0) * (1 - fx) + c(x0 + 1, y0, z0) * fx
            val c10 = c(x0, y0 + 1, z0) * (1 - fx) + c(x0 + 1, y0 + 1, z0) * fx
            val c01 = c(x0, y0, z0 + 1) * (1 - fx) + c(x0 + 1, y0, z0 + 1) * fx
            val c11 = c(x0, y0 + 1, z0 + 1) * (1 - fx) + c(x0 + 1, y0 + 1, z0 + 1) * fx
            val v = (c00 * (1 - fy) + c10 * fy) * (1 - fz) + (c01 * (1 - fy) + c11 * fy) * fz
            out = out or (Math.round(v).toInt().coerceIn(0, 255) shl sh)
        }
        return out
    }

    /** A picture layer with its Adjust and filter (a copy; the alpha stays), then its Stack's look and filter
     *  (`outer`) when it is one of a Stack's layers. Null when the look changes nothing. */
    fun picture(src: android.graphics.Bitmap, e: Effects, filter: LookFilter?, outer: Effects? = null, outerFilter: LookFilter? = null): android.graphics.Bitmap? {
        val f = filter?.takeIf { it.strength > 0.001 && usable(it) }
        val of = outerFilter?.takeIf { it.strength > 0.001 && usable(it) }
        val o = outer?.takeIf { it.hasColor || of != null }
        if (!e.hasColor && f == null && o == null && of == null) return null
        val cube = cube(e, filter = f, outer = o ?: of?.let { Effects() }, outerFilter = of)
        val w = src.width; val h = src.height
        val px = IntArray(w * h)
        src.getPixels(px, 0, w, 0, 0, w, h)
        val memo = HashMap<Int, Int>()
        for (i in px.indices) {
            val p = px[i]
            val a = p ushr 24
            if (a == 0) continue
            val rgb = p and 0xFFFFFF
            val o = memo.getOrPut(rgb) { lookup(cube, (rgb shr 16 and 0xFF) / 255.0, (rgb shr 8 and 0xFF) / 255.0, (rgb and 0xFF) / 255.0) }
            px[i] = (a shl 24) or (o and 0xFFFFFF)
        }
        return android.graphics.Bitmap.createBitmap(px, w, h, android.graphics.Bitmap.Config.ARGB_8888)
    }
}
