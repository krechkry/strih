// Ported from Bombocut/Model/Filter.swift (CubeLUT, LUTLibrary; iOS b0b0c78): .cube files as filters. A 3D LUT up to
// 65 points or a 1D LUT, with DOMAIN_MIN / DOMAIN_MAX; read back by trilinear sampling. The three Apple Log looks come
// with the app (Bombocut/Resources, copied into assets/luts at build time), the ones for Sony S-Log3 are made from them
// (SLog3); your own .cube files go into LUTs/.
package cz.krechler.bombocut.model

import java.io.File

/** `n3`: points a side of a 3D LUT (0: a 1D one with `n1` points); `rows`: three numbers a point, red changing fastest. */
class CubeLUT(private val n3: Int, private val n1: Int, private val rows: FloatArray,
              private val lo: DoubleArray, private val hi: DoubleArray) {
    /** How many points a side. */
    val size: Int get() = maxOf(n3, n1)

    private fun unit(v: Double, k: Int) = ((v - lo[k]) / maxOf(hi[k] - lo[k], 1e-9)).coerceIn(0.0, 1.0)

    /** What the color (0..1) becomes. */
    fun apply(c: DoubleArray): DoubleArray {
        if (n3 >= 2) {
            val n = n3; val top = n - 1.0
            val u = DoubleArray(3) { unit(c[it], it) * top }
            val i0 = IntArray(3) { minOf(u[it].toInt(), n - 2) }
            val f = DoubleArray(3) { u[it] - i0[it] }
            val out = DoubleArray(3)
            for (corner in 0 until 8) {
                val dr = corner and 1; val dg = (corner shr 1) and 1; val db = (corner shr 2) and 1
                val w = (if (dr == 1) f[0] else 1 - f[0]) * (if (dg == 1) f[1] else 1 - f[1]) * (if (db == 1) f[2] else 1 - f[2])
                val at = 3 * ((i0[0] + dr) + n * ((i0[1] + dg) + n * (i0[2] + db)))
                out[0] += rows[at] * w; out[1] += rows[at + 1] * w; out[2] += rows[at + 2] * w
            }
            return out
        }
        val n = n1
        return DoubleArray(3) { k ->
            val x = unit(c[k], k) * (n - 1)
            val i = minOf(x.toInt(), n - 2); val f = x - i
            rows[3 * i + k] + (rows[3 * i + 3 + k] - rows[3 * i + k]) * f
        }
    }

    companion object {
        fun parse(text: String): CubeLUT? {
            var size3 = 0; var size1 = 0
            var lo = doubleArrayOf(0.0, 0.0, 0.0); var hi = doubleArrayOf(1.0, 1.0, 1.0)
            var rows = FloatArray(3 * 36_000); var count = 0
            for (raw in text.lineSequence()) {
                val line = raw.trim()
                if (line.isEmpty() || line.startsWith("#")) continue
                val parts = line.split(' ', '\t').filter { it.isNotEmpty() }
                when (parts.first().uppercase()) {
                    "TITLE" -> continue
                    "LUT_3D_SIZE" -> size3 = parts.getOrNull(1)?.toIntOrNull() ?: 0
                    "LUT_1D_SIZE" -> size1 = parts.getOrNull(1)?.toIntOrNull() ?: 0
                    "DOMAIN_MIN" -> lo = parts.drop(1).mapNotNull { it.toDoubleOrNull() }.toDoubleArray()
                    "DOMAIN_MAX" -> hi = parts.drop(1).mapNotNull { it.toDoubleOrNull() }.toDoubleArray()
                    "LUT_3D_INPUT_RANGE", "LUT_1D_INPUT_RANGE" -> {
                        val v = parts.drop(1).mapNotNull { it.toDoubleOrNull() }
                        if (v.size == 2) { lo = doubleArrayOf(v[0], v[0], v[0]); hi = doubleArrayOf(v[1], v[1], v[1]) }
                    }
                    else -> {
                        val v = parts.mapNotNull { it.toDoubleOrNull() }
                        if (v.size == 3) {
                            if (3 * count + 3 > rows.size) rows = rows.copyOf(rows.size * 2)
                            for (k in 0..2) rows[3 * count + k] = v[k].toFloat()
                            count++
                        }
                    }
                }
            }
            if (lo.size != 3 || hi.size != 3) return null
            if (size3 in 2..65 && count >= size3 * size3 * size3) return CubeLUT(size3, 0, rows, lo, hi)
            if (size1 >= 2 && count >= size1) return CubeLUT(0, size1, rows, lo, hi)
            return null
        }

        /** A cube of `n` points from a formula on 0..1 values (called from several threads). */
        fun make(n: Int, f: (DoubleArray) -> DoubleArray): CubeLUT {
            val d = FloatArray(n * n * n * 3)
            val s = 1 / (n - 1.0)
            java.util.stream.IntStream.range(0, n).parallel().forEach { b ->
                var i = b * n * n * 3
                for (g in 0 until n) for (r in 0 until n) {
                    val o = f(doubleArrayOf(r * s, g * s, b * s))
                    for (k in 0..2) d[i++] = o[k].coerceIn(0.0, 1.0).toFloat()
                }
            }
            return CubeLUT(n, 0, d, doubleArrayOf(0.0, 0.0, 0.0), doubleArrayOf(1.0, 1.0, 1.0))
        }
    }
}

object LUTLibrary {
    val folder: File get() = File(Paths.docs, "LUTs")
    @Volatile var assets: android.content.res.AssetManager? = null
    private val cache = java.util.concurrent.ConcurrentHashMap<String, CubeLUT>()

    fun lutID(file: String) = "lut:$file"
    fun title(file: String) = file.substringBeforeLast('.').replace('_', ' ')

    /** Your imported .cube files, newest first. */
    fun files(): List<String> = (folder.listFiles { f -> f.extension.equals("cube", true) } ?: emptyArray())
        .sortedByDescending { it.lastModified() }.map { it.name }

    /** A filter id that is a LUT (bundled or imported). */
    fun isLut(id: String) = FilterLibrary.def(id)?.cube != null || id.startsWith("lut:")

    /** A .cube that ships in the app, as text (tests read it from the iOS app's folder). */
    var bundled: (String) -> String? = { name -> runCatching { assets?.open("luts/$name.cube")?.use { it.bufferedReader().readText() } }.getOrNull() }

    /** The LUT for a filter id, null when it is not one (or its file is gone). Made or read once and kept. */
    fun cube(id: String): CubeLUT? {
        cache[id]?.let { return it }
        val def = FilterLibrary.def(id)
        val text = when {
            def?.cube != null -> bundled(def.cube)
            id.startsWith("lut:") -> runCatching { File(folder, id.removePrefix("lut:")).readText() }.getOrNull()
            else -> null
        } ?: return null
        val lut = CubeLUT.parse(text) ?: return null
        return (def?.sony?.let { SLog3.lut(it, lut, neutral = def.cube == "LogNeutral") } ?: lut).also { cache[id] = it }
    }

    /** Copies a .cube in (only one that reads as a LUT); its file name, or null. */
    fun add(name: String, text: String): String? {
        if (CubeLUT.parse(text) == null) return null
        folder.mkdirs()
        var base = name.substringBeforeLast('.').ifBlank { "LUT" }
        var dest = File(folder, "$base.cube"); var k = 2
        while (dest.exists()) { dest = File(folder, "$base $k.cube"); k++ }
        dest.writeText(text)
        return dest.name
    }
}
