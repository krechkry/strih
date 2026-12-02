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
import cz.krechler.bombocut.model.LookFilter
import kotlin.math.roundToInt

object LookLut {
    const val SIZE = 33
    private val cache = LruCache<List<Any?>, SingleColorLut>(24)

    /** A built-in filter on a color (after Adjust), mixed in at its strength (iOS FilterRenderer). */
    fun filtered(c: DoubleArray, f: LookFilter?): DoubleArray {
        if (f == null || f.strength <= 0.001 || !known(f.id)) return c
        // a .cube (the Apple Log looks, your own) or a built-in formula
        val o = cz.krechler.bombocut.model.LUTLibrary.cube(f.id)?.apply(c) ?: FilterLooks.apply(f.id, c)
        val k = f.strength.coerceIn(0.0, 1.0)
        return DoubleArray(3) { i -> (c[i] + (o[i] - c[i]) * k).coerceIn(0.0, 1.0) }
    }

    fun known(id: String) = FilterLibrary.def(id) != null || (cz.krechler.bombocut.model.LUTLibrary.isLut(id) && cz.krechler.bombocut.model.LUTLibrary.cube(id) != null)

    /** The cube for these effects and filter: cube[r][g][b] = ARGB of what that color becomes. */
    fun cube(e: Effects, n: Int = SIZE, filter: LookFilter? = null, outer: Effects? = null, outerFilter: LookFilter? = null): Array<Array<IntArray>> = Array(n) { r ->
        Array(n) { g ->
            IntArray(n) { b ->
                var out = filtered(LookMath.color(doubleArrayOf(r / (n - 1.0), g / (n - 1.0), b / (n - 1.0)), e), filter)
                // a Stack's look and filter on top of the clip's (iOS: the Stack draws its clips, then its own look)
                if (outer != null) out = filtered(LookMath.color(out, outer), outerFilter)
                val R = (out[0] * 255).roundToInt(); val G = (out[1] * 255).roundToInt(); val B = (out[2] * 255).roundToInt()
                (0xFF shl 24) or (R shl 16) or (G shl 8) or B
            }
        }
    }

    /** Media3's LUT effect for a clip's look, nil when it changes nothing. */
    fun effect(e: Effects, filter: LookFilter? = null, outer: Effects? = null, outerFilter: LookFilter? = null): SingleColorLut? {
        val f = filter?.takeIf { it.strength > 0.001 && known(it.id) }
        val of = outerFilter?.takeIf { it.strength > 0.001 && known(it.id) }
        val o = outer?.takeIf { it.hasColor || of != null }
        if (!e.hasColor && f == null && o == null && of == null) return null
        val key = listOf(e, f, o, of)
        cache.get(key)?.let { return it }
        return SingleColorLut.createFromCube(cube(e, filter = f, outer = o ?: of?.let { Effects() }, outerFilter = of)).also { cache.put(key, it) }
    }
}
