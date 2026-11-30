// Ported from Bombocut/Model/Filter.swift (iOS 1.3.2), part 2: the filter library (FilterDef, FilterLibrary), your saved
// filters (MyFilterStore), imported LUTs (LUTLibrary), .cube files (CubeLUT) and the built-in looks as formulas
// (FilterLooks). Same ids, same numbers, so a project looks the same on both phones. Part 1 (what a clip stores) is
// Filter.kt.
package cz.krechler.bombocut.model

import kotlinx.serialization.builtins.ListSerializer
import java.io.File
import kotlin.math.abs
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min

/** What a filter is: its colors (a 3D LUT from a formula or a .cube file, or a look saved from Adjust) and film effects. */
data class FilterDef(
    val id: String,
    val name: String,
    val colors: FilterColors,
    val fx: FilterFX = FilterFX(),
    /** Black and white (the gallery groups them). */
    val mono: Boolean = false,
)

sealed class FilterColors {
    /** A FilterLooks formula. */
    data class BuiltIn(val name: String) : FilterColors()
    /** A file in LUTLibrary.folder. */
    data class Lut(val file: String) : FilterColors()
    /** A .cube that ships in the app (assets/luts), name without extension. */
    data class Bundled(val name: String) : FilterColors()
    /** A look saved from Adjust (`LookFilter.own`). */
    data object Own : FilterColors()
}

object FilterLibrary {
    /** The filters that come with the app, in gallery order. */
    val builtIn: List<FilterDef> = listOf(
        FilterDef("bw", "BW", FilterColors.BuiltIn("bw"), mono = true),
        FilterDef("bwPunch", "BW Punchy", FilterColors.BuiltIn("bwPunch"), mono = true),
        FilterDef("bwVintage", "BW Vintage", FilterColors.BuiltIn("bwVintage"),
                  FilterFX(grain = 0.45, grainSize = 0.5, vignette = 0.45, halation = 0.35), mono = true),
        FilterDef("orangeTeal", "Orange / Teal", FilterColors.BuiltIn("orangeTeal")),
        FilterDef("retro", "Retro", FilterColors.BuiltIn("retro"), FilterFX(grain = 0.2, vignette = 0.2)),
        FilterDef("warmFilm", "Warm Film", FilterColors.BuiltIn("warmFilm"), FilterFX(grain = 0.25, grainSize = 0.35)),
        FilterDef("coolNight", "Cool Night", FilterColors.BuiltIn("coolNight"), FilterFX(vignette = 0.3)),
        FilterDef("bleach", "Bleach Bypass", FilterColors.BuiltIn("bleach")),
        FilterDef("matte", "Faded Matte", FilterColors.BuiltIn("matte")),
        FilterDef("vivid", "Vivid Pop", FilterColors.BuiltIn("vivid")),
        FilterDef("vhs", "VHS", FilterColors.BuiltIn("vhs"), FilterFX(grain = 0.15, grainSize = 0.6)),
    )

    /** Grading for iPhone ProRes Log (Apple Log) footage: the flat log picture to a finished Rec. 709 one. */
    val appleLog: List<FilterDef> = listOf(
        FilterDef("logNeutral", "Log Neutral", FilterColors.Bundled("LogNeutral")),
        FilterDef("logCinematic", "Log Cinematic", FilterColors.Bundled("LogCinematic")),
        FilterDef("logFilm", "Log Film", FilterColors.Bundled("LogFilm"),
                  FilterFX(grain = 0.35, grainSize = 0.4, vignette = 0.15, halation = 0.4)),
    )

    val logIDs: Set<String> get() = appleLog.map { it.id }.toSet()

    fun lutID(file: String): String = "lut:$file"

    /** Any filter by its key (an imported LUT whose file is gone: null, the picture stays as it is). */
    fun def(id: String): FilterDef? {
        (builtIn.firstOrNull { it.id == id } ?: appleLog.firstOrNull { it.id == id })?.let { return it }
        if (id.startsWith("my:")) return MyFilterStore.filter(id)?.let { def(it) }
        if (!id.startsWith("lut:")) return null
        val file = id.removePrefix("lut:")
        if (!LUTLibrary.exists(file)) return null
        return FilterDef(id, LUTLibrary.title(file), FilterColors.Lut(file))
    }

    fun def(f: MyFilter): FilterDef = FilterDef(f.id, f.name, FilterColors.Own)

    /** The filter as it goes on a clip (a saved one carries its look). */
    fun pick(id: String): LookFilter = LookFilter(id = id, own = if (id.startsWith("my:")) MyFilterStore.filter(id) else null)
}

/** The film effects this filter draws (at full strength): your changes, or the filter's own (Swift `shownFX`). */
val LookFilter.shownFX: FilterFX? get() = fx ?: FilterLibrary.def(id)?.fx

/** Which effects a filter comes with, so its Adjust menu shows a slider for each (and only those). */
val FilterFX.usesGrain: Boolean get() = grain > 0.001
val FilterFX.usesVignette: Boolean get() = vignette > 0.001
val FilterFX.usesHalation: Boolean get() = halation > 0.001

/** Your saved filters (my-filters.json next to the projects, like iOS Documents), shared by all projects. */
object MyFilterStore {
    const val FILE_NAME = "my-filters.json"
    /** Tests point this somewhere else; the app uses Paths.docs. */
    var folder: File? = null
    private val dir: File? get() = folder ?: runCatching { Paths.docs }.getOrNull()
    private val serializer = ListSerializer(MyFilter.serializer())

    fun load(): List<MyFilter> {
        val f = dir?.let { File(it, FILE_NAME) } ?: return emptyList()
        if (!f.exists()) return emptyList()
        return runCatching { BomboJson.decodeFromString(serializer, f.readText()) }.getOrDefault(emptyList())
    }

    fun save(list: List<MyFilter>) {
        val d = dir ?: return
        runCatching {
            val f = File(d, FILE_NAME)
            val tmp = File(f.path + ".tmp")
            tmp.writeText(BomboJson.encodeToString(serializer, list))
            tmp.renameTo(f)
        }
    }

    /** Newest first. */
    fun add(f: MyFilter) = save(listOf(f) + load().filter { it.id != f.id })
    fun remove(id: String) = save(load().filter { it.id != id })
    fun filter(id: String): MyFilter? = load().firstOrNull { it.id == id }
}

/** Imported .cube LUTs, kept as their text in LUTs/ (iOS: Application Support/LUTs), id "lut:<file>". */
object LUTLibrary {
    /** Tests point this somewhere else; the app uses Paths.docs/LUTs. */
    var root: File? = null
    val folder: File? get() = root ?: runCatching { File(Paths.docs, "LUTs") }.getOrNull()

    fun exists(file: String): Boolean = folder?.let { File(it, file).isFile } ?: false

    fun read(file: String): String? = folder?.let { dir -> runCatching { File(dir, file).readText() }.getOrNull() }

    /** The imported files, newest first. */
    fun files(): List<String> {
        val dir = folder ?: return emptyList()
        val cubes = dir.listFiles { f -> f.isFile && f.extension.lowercase() == "cube" } ?: return emptyList()
        return cubes.sortedByDescending { it.lastModified() }.map { it.name }
    }

    fun title(file: String): String = file.substringBeforeLast('.', file).replace("_", " ")

    /**
     * One picked file's text in (only one that reads as a LUT), under its own name or "name 2.cube" when that is taken.
     * Returns the file name it was saved as, null when it isn't a LUT.
     */
    fun add(name0: String, text: String): String? {
        if (CubeLUT.parse(text) == null) return null
        val dir = folder ?: return null
        dir.mkdirs()
        var name = name0.substringAfterLast('/').ifEmpty { "LUT" }
        if (!name.lowercase().endsWith(".cube")) name += ".cube"
        var dest = File(dir, name)
        var k = 2
        while (dest.exists()) {
            dest = File(dir, "${name.substringBeforeLast('.')} $k.cube")
            k += 1
        }
        return runCatching { dest.writeText(text); dest.name }.getOrNull()
    }

    fun remove(file: String) { folder?.let { File(it, file).delete() } }
}

/** A 3D LUT as Core Image wants it: size³ RGBA floats, red changing fastest, over the 0...1 domain. */
class CubeLUT(val size: Int, val data: FloatArray) {
    /** The color this LUT gives `rgb` (0...1), trilinear between its points like the GPU. */
    fun sample(rgb: DoubleArray): DoubleArray {
        val n = size
        val top = (n - 1).toDouble()
        val u = DoubleArray(3) { rgb[it].coerceIn(0.0, 1.0) * top }
        val i0 = IntArray(3) { min(u[it].toInt(), n - 2) }
        val f = DoubleArray(3) { u[it] - i0[it] }
        val out = DoubleArray(3)
        for (corner in 0 until 8) {
            val dr = corner and 1; val dg = (corner shr 1) and 1; val db = (corner shr 2) and 1
            val w = (if (dr == 1) f[0] else 1 - f[0]) * (if (dg == 1) f[1] else 1 - f[1]) * (if (db == 1) f[2] else 1 - f[2])
            if (w == 0.0) continue
            val k = ((i0[0] + dr) + n * ((i0[1] + dg) + n * (i0[2] + db))) * 4
            out[0] += data[k] * w; out[1] += data[k + 1] * w; out[2] += data[k + 2] * w
        }
        return out
    }

    companion object {
        /**
         * Reads a .cube file (Resolve and others): a 3D LUT up to 65 points, or a 1D LUT (made into 3D), with
         * DOMAIN_MIN / DOMAIN_MAX (other domains are resampled onto 0...1).
         */
        fun parse(text: String): CubeLUT? {
            var size3 = 0; var size1 = 0
            var lo = listOf(0.0, 0.0, 0.0); var hi = listOf(1.0, 1.0, 1.0)
            val rows = ArrayList<DoubleArray>(36_000)
            for (raw in text.split('\n', '\r')) {
                val line = raw.trim(' ', '\t')
                if (line.isEmpty() || line.startsWith("#")) continue
                val parts = line.split(' ', '\t').filter { it.isNotEmpty() }
                val head = parts.firstOrNull() ?: continue
                when (head.uppercase()) {
                    "TITLE" -> continue
                    "LUT_3D_SIZE" -> size3 = parts.getOrNull(1)?.toIntOrNull() ?: 0
                    "LUT_1D_SIZE" -> size1 = parts.getOrNull(1)?.toIntOrNull() ?: 0
                    "DOMAIN_MIN" -> lo = parts.drop(1).mapNotNull { number(it) }
                    "DOMAIN_MAX" -> hi = parts.drop(1).mapNotNull { number(it) }
                    "LUT_3D_INPUT_RANGE", "LUT_1D_INPUT_RANGE" -> {
                        val v = parts.drop(1).mapNotNull { number(it) }
                        if (v.size == 2) { lo = listOf(v[0], v[0], v[0]); hi = listOf(v[1], v[1], v[1]) }
                    }
                    else -> {
                        val v = parts.mapNotNull { number(it) }
                        if (v.size == 3) rows.add(doubleArrayOf(v[0], v[1], v[2]))
                    }
                }
            }
            if (lo.size != 3 || hi.size != 3) return null
            if (size3 in 2..65 && rows.size >= size3 * size3 * size3) {
                val n = size3
                val plain = lo == listOf(0.0, 0.0, 0.0) && hi == listOf(1.0, 1.0, 1.0)
                if (plain) {
                    val d = FloatArray(n * n * n * 4) { 1f }
                    for (i in 0 until n * n * n) {
                        d[i * 4] = rows[i][0].toFloat(); d[i * 4 + 1] = rows[i][1].toFloat(); d[i * 4 + 2] = rows[i][2].toFloat()
                    }
                    return CubeLUT(n, d)
                }
                // another input domain: sample it over 0...1
                val top = (n - 1).toDouble()
                return make(33) { c ->
                    val u = DoubleArray(3) { unit(c[it], lo[it], hi[it]) * top }
                    trilinear(u, n) { r, g, b -> rows[r + n * (g + n * b)] }
                }
            }
            if (size1 >= 2 && rows.size >= size1) {
                val n = size1
                fun curve(v: Double, k: Int): Double {
                    val x = unit(v, lo[k], hi[k]) * (n - 1)
                    val i = min(x.toInt(), n - 2)
                    val f = x - i
                    val a = rows[i][k]; val b = rows[i + 1][k]
                    return a + (b - a) * f
                }
                return make(33) { c -> doubleArrayOf(curve(c[0], 0), curve(c[1], 1), curve(c[2], 2)) }
            }
            return null
        }

        /** Swift's Double(String): plain decimal numbers only (Java also takes "1f", hex and the like). */
        private fun number(s: String): Double? {
            if (s.isEmpty() || s.any { !(it.isDigit() || it == '.' || it == '-' || it == '+' || it == 'e' || it == 'E') }) return null
            return s.toDoubleOrNull()
        }

        /** Where v sits between lo and hi, as 0...1. */
        private fun unit(v: Double, lo: Double, hi: Double): Double {
            val span = max(hi - lo, 1e-9)
            return ((v - lo) / span).coerceIn(0.0, 1.0)
        }

        private fun clamp01(v: Double): Float = v.coerceIn(0.0, 1.0).toFloat()

        /** A cube of `n` points from a formula on 0...1 values. */
        fun make(n: Int, f: (DoubleArray) -> DoubleArray): CubeLUT {
            val d = FloatArray(n * n * n * 4) { 1f }
            val s = 1.0 / (n - 1)
            var i = 0
            for (b in 0 until n) for (g in 0 until n) for (r in 0 until n) {
                val o = f(doubleArrayOf(r * s, g * s, b * s))
                d[i] = clamp01(o[0]); d[i + 1] = clamp01(o[1]); d[i + 2] = clamp01(o[2])
                i += 4
            }
            return CubeLUT(n, d)
        }

        private fun trilinear(u: DoubleArray, n: Int, at: (Int, Int, Int) -> DoubleArray): DoubleArray {
            val i0 = IntArray(3) { min(u[it].toInt(), n - 2) }
            val f = DoubleArray(3) { u[it] - i0[it] }
            var r = 0.0; var g = 0.0; var b = 0.0
            for (corner in 0 until 8) {
                val dr = corner and 1; val dg = (corner shr 1) and 1; val db = (corner shr 2) and 1
                val w = (if (dr == 1) f[0] else 1 - f[0]) * (if (dg == 1) f[1] else 1 - f[1]) * (if (db == 1) f[2] else 1 - f[2])
                val v = at(i0[0] + dr, i0[1] + dg, i0[2] + db)
                r += v[0] * w; g += v[1] * w; b += v[2] * w
            }
            return doubleArrayOf(r, g, b)
        }
    }
}

/** The built-in looks as formulas on display values (0...1), 1:1 with iOS FilterLooks. */
object FilterLooks {
    fun lut(name: String): CubeLUT = CubeLUT.make(33) { c -> apply(name, c) }

    fun apply(name: String, c: DoubleArray): DoubleArray = when (name) {
        "bw" -> { val l = s(luma(c), 1.5); doubleArrayOf(l, l, l) }
        "bwPunch" -> {
            // crushed blacks, blown whites, hard contrast
            val x = (luma(c) - 0.07) / 0.83
            val l = s(clamp(x), 7.0)
            doubleArrayOf(l, l, l)
        }
        "bwVintage" -> {
            val l = 0.09 + s(luma(c), 3.5) * 0.83
            add(doubleArrayOf(l, l, l), 0.012, 0.0, -0.018)
        }
        "orangeTeal" -> {
            val o = map(c) { s(it, 4.5) }
            val l = luma(o)
            val ws = (1 - l) * (1 - l)
            val wh = l * l
            val r = -0.05 * ws + 0.07 * wh
            val g = 0.015 * ws + 0.02 * wh
            val b = 0.07 * ws - 0.06 * wh
            saturate(add(o, r, g, b), 1.12)
        }
        "retro" -> {
            val o = saturate(map(c) { lifted(it, 0.08, 0.86, 2.5) }, 1.3)
            add(o, 0.02, 0.005, -0.02)
        }
        "warmFilm" -> {
            val o = map(c) { lifted(it, 0.04, 0.92, 3.5) }
            // greens a touch quieter, everything slightly warm
            val green = max(0.0, o[1] - max(o[0], o[2]))
            saturate(add(o, 0.03, 0.008 - green * 0.25, -0.03), 0.94)
        }
        "coolNight" -> {
            val base = map(c) { s(it * 0.93, 3.5) }
            val l = luma(base)
            val ws = (1 - l) * (1 - l)
            // skin (warm, moderately saturated) keeps its color
            val k = 1 - skinWeight(c) * 0.8
            val r = -(0.03 + 0.03 * ws) * k
            val b = (0.04 + 0.07 * ws) * k
            saturate(add(base, r, -0.005 * k, b), 0.9)
        }
        "bleach" -> {
            val gray = s(luma(c), 7.5) * 0.15
            map(saturate(c, 0.45)) { s(it, 7.5) * 0.85 + gray }
        }
        "matte" -> saturate(map(c) { lifted(it, 0.12, 0.8, 2.0) }, 0.85)
        "vhs" -> {
            // a tape copy: washed out, blacks lifted to a dull gray, whites dimmed, colors a bit thin and warm-magenta
            val o = map(c) { lifted(it, 0.07, 0.84, 2.2) }
            val red = maxOf(0.0, o[0] - maxOf(o[1], o[2]))
            saturate(add(o, 0.012 + red * 0.08, -0.012, 0.01), 0.78)
        }
        "vivid" -> {
            // more color where there is little, contrast
            val o = map(c) { s(it, 5.0) }
            val more = 1.15 + 0.35 * (1 - chroma(o))
            saturate(o, more)
        }
        else -> c.copyOf()
    }

    /** Contrast k, then the range squeezed into black...black + span (lifted shadows, softer whites). */
    private fun lifted(x: Double, black: Double, span: Double, k: Double) = black + s(x, k) * span

    private fun add(c: DoubleArray, r: Double, g: Double, b: Double) = doubleArrayOf(c[0] + r, c[1] + g, c[2] + b)
    private fun clamp(x: Double) = min(max(x, 0.0), 1.0)
    private fun luma(c: DoubleArray): Double = 0.2126 * c[0] + 0.7152 * c[1] + 0.0722 * c[2]
    private fun map(c: DoubleArray, f: (Double) -> Double) = doubleArrayOf(f(c[0]), f(c[1]), f(c[2]))

    private fun saturate(c: DoubleArray, k: Double): DoubleArray {
        val l = luma(c)
        return doubleArrayOf(l + (c[0] - l) * k, l + (c[1] - l) * k, l + (c[2] - l) * k)
    }

    private fun chroma(c: DoubleArray) = max(c[0], max(c[1], c[2])) - min(c[0], min(c[1], c[2]))

    /** S-curve contrast around the middle (k about 0 flat, bigger is harder), ends kept at 0 and 1. */
    private fun s(value: Double, k: Double): Double {
        val x = clamp(value)
        if (k <= 0.01) return x
        fun f(v: Double) = 1 / (1 + exp(-k * (v - 0.5)))
        val a = f(0.0); val b = f(1.0)
        return (f(x) - a) / (b - a)
    }

    /** How much a color looks like skin: warm hue (red to orange) with some but not much saturation. */
    private fun skinWeight(c: DoubleArray): Double {
        val mx = max(c[0], max(c[1], c[2]))
        val mn = min(c[0], min(c[1], c[2]))
        val range = mx - mn
        if (!(mx > 0.08 && range > 0.04 && c[0] >= c[1] && c[1] >= c[2])) return 0.0
        val sat = range / mx
        val hue = (c[1] - c[2]) / max(range, 1e-6) * 60       // 0 (red) ... 60 (yellow)
        val h = max(0.0, 1 - abs(hue - 25) / 25)
        val w = max(0.0, 1 - abs(sat - 0.4) / 0.35)
        return h * w
    }
}
