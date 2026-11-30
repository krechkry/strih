// Ported from Bombocut/Engine/FilterRenderer.swift (iOS 1.3.2): a filter's colors (its 3D LUT, made or read once and
// kept), mixed with the picture by the strength, and its film effects folded into the effects drawn after it.
// Pure math (no GL): ClipColor.kt bakes Adjust + filter into one 33-point LUT per moment with LookColor.cube.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.CubeLUT
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FilterColors
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.FilterLooks
import cz.krechler.bombocut.model.LUTLibrary
import cz.krechler.bombocut.model.LookFilter
import kotlin.math.roundToInt

object FilterRenderer {
    /** Reads a bundled .cube (assets/luts/<name>.cube); set once a Context is around (ClipColor, FiltersSheet). */
    @Volatile var bundled: ((String) -> String?)? = null

    private val cubes = HashMap<String, CubeLUT>()
    private val missing = HashSet<String>()

    /** The LUT of a filter, made or read once and kept (null: a saved look, or a LUT whose file is gone). */
    fun cube(id: String): CubeLUT? {
        synchronized(this) {
            cubes[id]?.let { return it }
            if (id in missing) return null
        }
        val d = if (id.startsWith("my:")) null else FilterLibrary.def(id)
        val lut: CubeLUT? = when (val c = d?.colors) {
            is FilterColors.BuiltIn -> FilterLooks.lut(c.name)
            is FilterColors.Lut -> LUTLibrary.read(c.file)?.let { CubeLUT.parse(it) }
            is FilterColors.Bundled -> {
                val read = bundled ?: return null      // no Context yet: try again next time
                read(c.name)?.let { CubeLUT.parse(it) }
            }
            FilterColors.Own, null -> null
        }
        synchronized(this) {
            if (lut == null) { missing.add(id); return null }
            if (cubes.size > 24) cubes.clear()
            cubes[id] = lut
        }
        return lut
    }

    /** An imported LUT was removed or added again: read it fresh next time. */
    fun forget(id: String) = synchronized(this) { cubes.remove(id); missing.remove(id); Unit }

    /** The effects with the filter's grain, vignette and halation added (by its strength; the stronger wins). */
    fun effects(e: Effects, f: LookFilter?): Effects {
        if (f == null || f.strength <= 0.001) return e
        val k = f.strength.coerceIn(0.0, 1.0)
        f.ownEffects?.let { return merged(e, it, k) }
        val fx = f.fx ?: (if (f.id.startsWith("my:")) null else FilterLibrary.def(f.id)?.fx)
        if (fx == null || fx.isEmpty) return e
        var out = e
        if (fx.grain * k > out.grain) out = out.copy(grain = fx.grain * k, grainSize = fx.grainSize)
        return out.copy(vignette = maxOf(out.vignette, fx.vignette * k), halation = maxOf(out.halation, fx.halation * k))
    }

    /**
     * A saved look's lens and film effects on top of the clip's own, by the strength: for the 0...1 ones the stronger
     * wins (with its size / threshold), clarity and texture add up.
     */
    fun merged(e: Effects, o: Effects, k: Double): Effects {
        var out = e
        if (o.grain * k > out.grain) out = out.copy(grain = o.grain * k, grainSize = o.grainSize)
        if (o.bloom * k > out.bloom) out = out.copy(bloom = o.bloom * k, bloomSize = o.bloomSize, bloomThreshold = o.bloomThreshold)
        out = out.copy(vignette = maxOf(out.vignette, o.vignette * k), aberration = maxOf(out.aberration, o.aberration * k))
        if (o.halation * k > out.halation) {
            out = out.copy(halation = o.halation * k, halationSize = o.halationSize, halationThreshold = o.halationThreshold)
        }
        return out.copy(clarity = (out.clarity + o.clarity * k).coerceIn(-1.0, 1.0),
                        texture = (out.texture + o.texture * k).coerceIn(-1.0, 1.0))
    }
}

/**
 * One pixel through a clip's colors, the iOS order: Adjust (EffectsRenderer.color = LookMath) then the filter
 * (FilterRenderer.apply: its LUT, or a saved look's Adjust, mixed with the adjusted picture by the strength).
 */
object LookColor {
    /** Only the parts of the effects that change colors (the film / lens effects are drawn elsewhere). */
    fun colorPart(e: Effects): Effects = Effects(
        exposure = e.exposure, contrast = e.contrast, saturation = e.saturation, temperature = e.temperature, tint = e.tint,
        highlights = e.highlights, shadows = e.shadows, curve = e.curve, curveR = e.curveR, curveG = e.curveG,
        curveB = e.curveB, hslHue = e.hslHue, hslSat = e.hslSat, hslLum = e.hslLum,
    )

    /** The filter as far as its colors go (null: it changes no color, like a strength of 0 or a missing LUT file). */
    fun colorFilter(f: LookFilter?): LookFilter? {
        if (f == null || f.strength <= 0.001) return null
        f.ownEffects?.let { o -> return if (o.hasColor) LookFilter(id = f.id, strength = f.strength.coerceAtMost(1.0), own = f.own, tweaks = f.tweaks) else null }
        if (FilterRenderer.cube(f.id) == null && !isBundled(f.id)) return null
        return LookFilter(id = f.id, strength = f.strength.coerceAtMost(1.0))
    }

    private fun isBundled(id: String) = FilterLibrary.appleLog.any { it.id == id }

    fun changes(e: Effects, f: LookFilter?): Boolean = e.hasColor || colorFilter(f) != null

    fun pixel(rgb: DoubleArray, e: Effects, f: LookFilter?, lut: CubeLUT? = f?.let { FilterRenderer.cube(it.id) }): DoubleArray {
        var c = if (e.hasColor) LookMath.color(rgb, e) else DoubleArray(3) { rgb[it].coerceIn(0.0, 1.0) }
        if (f == null || f.strength <= 0.001) return c
        val own = f.ownEffects
        val filtered = when {
            own != null -> if (own.hasColor) LookMath.color(c, own) else null
            else -> lut?.sample(c)
        } ?: return c
        val k = f.strength.coerceIn(0.0, 1.0)
        if (k >= 0.999) return DoubleArray(3) { filtered[it].coerceIn(0.0, 1.0) }
        c = DoubleArray(3) { (c[it] + (filtered[it] - c[it]) * k).coerceIn(0.0, 1.0) }
        return c
    }

    /**
     * Adjust + filter as one n-point cube in Media3's LUT bitmap order (`b + n * (g + n * r)`, width n, height n²),
     * ARGB_8888 colors.
     */
    fun cube(e: Effects, f: LookFilter?, n: Int = 33): IntArray {
        val lut = f?.takeIf { it.ownEffects == null }?.let { FilterRenderer.cube(it.id) }
        val out = IntArray(n * n * n)
        val s = 1.0 / (n - 1)
        val rgb = DoubleArray(3)
        for (r in 0 until n) for (g in 0 until n) for (b in 0 until n) {
            rgb[0] = r * s; rgb[1] = g * s; rgb[2] = b * s
            val o = pixel(rgb, e, f, lut)
            val R = (o[0] * 255).roundToInt(); val G = (o[1] * 255).roundToInt(); val B = (o[2] * 255).roundToInt()
            out[b + n * (g + n * r)] = (0xFF shl 24) or (R shl 16) or (G shl 8) or B
        }
        return out
    }
}
