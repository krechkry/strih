// Ported from Bombocut/Model/Filter.swift (CubeLUT, LUTLibrary; iOS b0b0c78): .cube files as filters. A 3D LUT up to
// 65 points or a 1D LUT, with DOMAIN_MIN / DOMAIN_MAX; read back by trilinear sampling. The three Apple Log looks come
// with the app (Bombocut/Resources, copied into assets/luts at build time); your own .cube files go into LUTs/.
package cz.krechler.bombocut.model

import java.io.File

class CubeLUT(private val n3: Int, private val n1: Int, private val rows: List<DoubleArray>,
              private val lo: DoubleArray, private val hi: DoubleArray) {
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
                val v = rows[(i0[0] + dr) + n * ((i0[1] + dg) + n * (i0[2] + db))]
                out[0] += v[0] * w; out[1] += v[1] * w; out[2] += v[2] * w
            }
            return out
        }
        val n = n1
        return DoubleArray(3) { k ->
            val x = unit(c[k], k) * (n - 1)
            val i = minOf(x.toInt(), n - 2); val f = x - i
            rows[i][k] + (rows[i + 1][k] - rows[i][k]) * f
        }
    }

    companion object {
        fun parse(text: String): CubeLUT? {
            var size3 = 0; var size1 = 0
            var lo = doubleArrayOf(0.0, 0.0, 0.0); var hi = doubleArrayOf(1.0, 1.0, 1.0)
            val rows = ArrayList<DoubleArray>(36_000)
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
                    else -> { val v = parts.mapNotNull { it.toDoubleOrNull() }; if (v.size == 3) rows.add(v.toDoubleArray()) }
                }
            }
            if (lo.size != 3 || hi.size != 3) return null
            if (size3 in 2..65 && rows.size >= size3 * size3 * size3) return CubeLUT(size3, 0, rows, lo, hi)
            if (size1 >= 2 && rows.size >= size1) return CubeLUT(0, size1, rows, lo, hi)
            return null
        }
    }
}

object LUTLibrary {
    /** The Apple Log looks that come with the app (iOS FilterLibrary.appleLog). */
    val appleLog = listOf(FilterDef("logNeutral", "Log Neutral"), FilterDef("logCinematic", "Log Cinematic"), FilterDef("logFilm", "Log Film"))
    private val bundled = mapOf("logNeutral" to "LogNeutral", "logCinematic" to "LogCinematic", "logFilm" to "LogFilm")

    val folder: File get() = File(Paths.docs, "LUTs")
    @Volatile var assets: android.content.res.AssetManager? = null
    private val cache = java.util.concurrent.ConcurrentHashMap<String, CubeLUT>()

    fun lutID(file: String) = "lut:$file"
    fun title(file: String) = file.substringBeforeLast('.').replace('_', ' ')

    /** Your imported .cube files, newest first. */
    fun files(): List<String> = (folder.listFiles { f -> f.extension.equals("cube", true) } ?: emptyArray())
        .sortedByDescending { it.lastModified() }.map { it.name }

    /** A filter id that is a LUT (bundled or imported). */
    fun isLut(id: String) = id in bundled || id.startsWith("lut:")

    /** The LUT for a filter id, null when it is not one (or its file is gone). */
    fun cube(id: String): CubeLUT? {
        cache[id]?.let { return it }
        val text = when {
            id in bundled -> runCatching { assets?.open("luts/${bundled[id]}.cube")?.use { it.bufferedReader().readText() } }.getOrNull()
            id.startsWith("lut:") -> runCatching { File(folder, id.removePrefix("lut:")).readText() }.getOrNull()
            else -> null
        } ?: return null
        return CubeLUT.parse(text)?.also { cache[id] = it }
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
