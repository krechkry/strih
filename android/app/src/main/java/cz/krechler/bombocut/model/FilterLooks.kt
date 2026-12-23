// Ported from Bombocut/Model/Filter.swift (iOS 27013b64): the filters that come with the app (FilterLibrary) and the
// colors of the ordinary ones as formulas on display values 0..1 (FilterLooks.apply), turned into the clip's LUT after
// Adjust. The log ones are .cube files (CubeLUT.kt).
package cz.krechler.bombocut.model

import kotlin.math.abs
import kotlin.math.exp

/** `fx`: the film effects the filter adds on top of its colors (iOS FilterDef.fx). `cube`: a .cube that ships in the app
 *  (Resources), name without extension; with `sony` that Apple Log look for Sony S-Log3 in this gamut (iOS .sLog3). */
data class FilterDef(val id: String, val name: String, val mono: Boolean = false, val fx: FilterFX? = null, val cube: String? = null,
                     val sony: SLog3.Gamut? = null)

object FilterLibrary {
    /** The filters that come with the app, in gallery order. */
    val builtIn = listOf(
        FilterDef("bw", "BW", mono = true), FilterDef("bwPunch", "BW Punchy", mono = true),
        FilterDef("bwVintage", "BW Vintage", mono = true, fx = FilterFX(grain = 0.45, grainSize = 0.5, vignette = 0.45, halation = 0.35)),
        FilterDef("orangeTeal", "Orange / Teal"),
        FilterDef("retro", "Retro", fx = FilterFX(grain = 0.2, vignette = 0.2)),
        FilterDef("warmFilm", "Warm Film", fx = FilterFX(grain = 0.25, grainSize = 0.35)),
        FilterDef("coolNight", "Cool Night", fx = FilterFX(vignette = 0.3)),
        FilterDef("bleach", "Bleach Bypass"), FilterDef("matte", "Faded Matte"), FilterDef("vivid", "Vivid Pop"),
        FilterDef("vhs", "VHS", fx = FilterFX(grain = 0.15, grainSize = 0.6)),
    )

    private val film = FilterFX(grain = 0.35, grainSize = 0.4, vignette = 0.15, halation = 0.4)

    /** Grading for iPhone ProRes Log (Apple Log, Rec.2020) footage: each takes the flat log picture to a finished Rec.709
     *  one, so they only look right on log clips. */
    val appleLog = listOf(
        FilterDef("logNeutral", "Log Neutral", cube = "LogNeutral"),
        FilterDef("logCinematic", "Log Cinematic", cube = "LogCinematic"),
        FilterDef("logFilm", "Log Film", cube = "LogFilm", fx = film),
    )

    /** The same looks for Sony S-Log3 footage (SLog3). The first three are for S-Gamut3.Cine (what most people shoot), the
     *  last one is Neutral for S-Gamut3. */
    val sonyLog = listOf(
        FilterDef("sLog3Neutral", "S-Log3 Neutral", cube = "LogNeutral", sony = SLog3.Gamut.cine),
        FilterDef("sLog3Cinematic", "S-Log3 Cinematic", cube = "LogCinematic", sony = SLog3.Gamut.cine),
        FilterDef("sLog3Film", "S-Log3 Film", cube = "LogFilm", sony = SLog3.Gamut.cine, fx = film),
        FilterDef("sGamut3Neutral", "S-Gamut3 Neutral", cube = "LogNeutral", sony = SLog3.Gamut.full),
    )

    /** Every filter that only suits log footage (the LOG part of Filters). */
    val log = appleLog + sonyLog

    fun def(id: String): FilterDef? = builtIn.firstOrNull { it.id == id } ?: log.firstOrNull { it.id == id }
}

object FilterLooks {
    /** The filter's color for one color (display values), iOS FilterLooks.apply. Unknown ids leave it as it is. */
    fun apply(name: String, c: DoubleArray): DoubleArray = when (name) {
        "bw" -> { val l = s(luma(c), 1.5); doubleArrayOf(l, l, l) }
        // crushed blacks, blown whites, hard contrast
        "bwPunch" -> { val l = s(clamp((luma(c) - 0.07) / 0.83), 7.0); doubleArrayOf(l, l, l) }
        "bwVintage" -> { val l = 0.09 + s(luma(c), 3.5) * 0.83; add(doubleArrayOf(l, l, l), 0.012, 0.0, -0.018) }
        "orangeTeal" -> {
            val o = map(c) { s(it, 4.5) }
            val l = luma(o); val ws = (1 - l) * (1 - l); val wh = l * l
            saturate(add(o, -0.05 * ws + 0.07 * wh, 0.015 * ws + 0.02 * wh, 0.07 * ws - 0.06 * wh), 1.12)
        }
        "retro" -> add(saturate(map(c) { lifted(it, 0.08, 0.86, 2.5) }, 1.3), 0.02, 0.005, -0.02)
        "warmFilm" -> {
            val o = map(c) { lifted(it, 0.04, 0.92, 3.5) }
            // greens a touch quieter, everything slightly warm
            val green = maxOf(0.0, o[1] - maxOf(o[0], o[2]))
            saturate(add(o, 0.03, 0.008 - green * 0.25, -0.03), 0.94)
        }
        "coolNight" -> {
            val base = map(c) { s(it * 0.93, 3.5) }
            val l = luma(base); val ws = (1 - l) * (1 - l)
            // skin (warm, moderately saturated) keeps its color
            val k = 1 - skinWeight(c) * 0.8
            saturate(add(base, -(0.03 + 0.03 * ws) * k, -0.005 * k, (0.04 + 0.07 * ws) * k), 0.9)
        }
        "bleach" -> { val gray = s(luma(c), 7.5) * 0.15; map(saturate(c, 0.45)) { s(it, 7.5) * 0.85 + gray } }
        "matte" -> saturate(map(c) { lifted(it, 0.12, 0.8, 2.0) }, 0.85)
        // a tape copy: washed out, blacks lifted to a dull gray, whites dimmed, colors a bit thin and warm-magenta
        "vhs" -> {
            val o = map(c) { lifted(it, 0.07, 0.84, 2.2) }
            val red = maxOf(0.0, o[0] - maxOf(o[1], o[2]))
            saturate(add(o, 0.012 + red * 0.08, -0.012, 0.01), 0.78)
        }
        // more color where there is little, contrast
        "vivid" -> { val o = map(c) { s(it, 5.0) }; saturate(o, 1.15 + 0.35 * (1 - chroma(o))) }
        else -> c
    }

    /** Contrast k, then the range squeezed into black..black + span (lifted shadows, softer whites). */
    private fun lifted(x: Double, black: Double, span: Double, k: Double) = black + s(x, k) * span
    private fun add(c: DoubleArray, r: Double, g: Double, b: Double) = doubleArrayOf(c[0] + r, c[1] + g, c[2] + b)
    private fun clamp(x: Double) = x.coerceIn(0.0, 1.0)
    fun luma(c: DoubleArray) = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    private fun map(c: DoubleArray, f: (Double) -> Double) = doubleArrayOf(f(c[0]), f(c[1]), f(c[2]))
    private fun saturate(c: DoubleArray, k: Double): DoubleArray { val l = luma(c); return map(c) { l + (it - l) * k } }
    private fun chroma(c: DoubleArray) = maxOf(c[0], c[1], c[2]) - minOf(c[0], c[1], c[2])

    /** S-curve contrast around the middle (k about 0 flat, bigger is harder), ends kept at 0 and 1. */
    fun s(value: Double, k: Double): Double {
        val x = clamp(value)
        if (k <= 0.01) return x
        fun f(v: Double) = 1 / (1 + exp(-k * (v - 0.5)))
        val a = f(0.0); val b = f(1.0)
        return (f(x) - a) / (b - a)
    }

    /** How much a color looks like skin: warm hue (red to orange) with some but not much saturation. */
    private fun skinWeight(c: DoubleArray): Double {
        val mx = maxOf(c[0], c[1], c[2]); val mn = minOf(c[0], c[1], c[2]); val range = mx - mn
        if (mx <= 0.08 || range <= 0.04 || c[0] < c[1] || c[1] < c[2]) return 0.0
        val sat = range / mx
        val hue = (c[1] - c[2]) / maxOf(range, 1e-6) * 60
        val h = maxOf(0.0, 1 - abs(hue - 25) / 25)
        val w = maxOf(0.0, 1 - abs(sat - 0.4) / 0.35)
        return h * w
    }
}
