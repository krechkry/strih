// Ported from Bombocut/Model/FontCatalog.swift FontLibrary (iOS 1.4): your own .ttf / .otf fonts, kept in the app's
// Fonts folder (like iOS Application Support/Fonts), grouped into families with their weights and italics. iOS reads
// the files with Core Text; Android reads the font's own tables (name, OS/2, fvar) here, so the PostScript names a
// project stores match the iPhone's.
package cz.krechler.bombocut.model

import java.io.File
import java.nio.ByteBuffer

/** What a font file says about itself: family, PostScript name, weight (or weight axis), italic. */
data class FontFileFace(val family: String, val ps: String, val weight: Double, val italic: Boolean,
                        val range: ClosedFloatingPointRange<Double>? = null)

object FontFileInfo {
    /** The faces in a .ttf / .otf (a .ttc collection too); empty when it isn't a font. */
    fun read(bytes: ByteArray): List<FontFileFace> = runCatching {
        val b = ByteBuffer.wrap(bytes)
        if (bytes.size < 12) return emptyList()
        if (b.getInt(0) == 0x74746366) {   // 'ttcf'
            val n = b.getInt(8)
            (0 until minOf(n, 64)).mapNotNull { k -> face(b, b.getInt(12 + 4 * k)) }
        } else listOfNotNull(face(b, 0))
    }.getOrDefault(emptyList())

    private fun face(b: ByteBuffer, at: Int): FontFileFace? {
        val tag = b.getInt(at)
        if (tag != 0x00010000 && tag != 0x4F54544F && tag != 0x74727565) return null   // TrueType, 'OTTO', 'true'
        val n = b.getShort(at + 4).toInt() and 0xFFFF
        val tables = HashMap<String, Int>()
        for (i in 0 until n) {
            val r = at + 12 + 16 * i
            val t = String(ByteArray(4) { b.get(r + it) }, Charsets.ISO_8859_1)
            tables[t] = b.getInt(r + 8)
        }
        val names = names(b, tables["name"] ?: return null)
        val family = names[16] ?: names[1] ?: return null
        val sub = names[17] ?: names[2] ?: ""
        val ps = names[6] ?: (family + "-" + sub).replace(" ", "")
        var weight = 400.0
        var italic = sub.contains("italic", true) || sub.contains("oblique", true)
        tables["OS/2"]?.let { o ->
            weight = (b.getShort(o + 4).toInt() and 0xFFFF).toDouble().takeIf { it in 1.0..1000.0 } ?: 400.0
            if ((b.getShort(o + 62).toInt() and 0x1) != 0) italic = true
        }
        var range: ClosedFloatingPointRange<Double>? = null
        tables["fvar"]?.let { f ->
            val axesAt = f + (b.getShort(f + 4).toInt() and 0xFFFF)
            val count = b.getShort(f + 8).toInt() and 0xFFFF
            val size = b.getShort(f + 10).toInt() and 0xFFFF
            for (k in 0 until count) {
                val a = axesAt + k * size
                if (b.getInt(a) == 0x77676874) {   // 'wght'
                    val lo = b.getInt(a + 4) / 65536.0; val def = b.getInt(a + 8) / 65536.0; val hi = b.getInt(a + 12) / 65536.0
                    if (hi > lo) { range = lo..hi; weight = def }
                }
            }
        }
        return FontFileFace(family, ps, weight, italic, range)
    }

    /** The name table's strings by name id (Windows Unicode first, then Mac Roman). */
    private fun names(b: ByteBuffer, at: Int): Map<Int, String> {
        val count = b.getShort(at + 2).toInt() and 0xFFFF
        val strings = at + (b.getShort(at + 4).toInt() and 0xFFFF)
        val out = HashMap<Int, String>()
        val mac = HashMap<Int, String>()
        for (i in 0 until count) {
            val r = at + 6 + 12 * i
            val platform = b.getShort(r).toInt() and 0xFFFF
            val lang = b.getShort(r + 4).toInt() and 0xFFFF
            val id = b.getShort(r + 6).toInt() and 0xFFFF
            val len = b.getShort(r + 8).toInt() and 0xFFFF
            val off = strings + (b.getShort(r + 10).toInt() and 0xFFFF)
            val raw = ByteArray(len) { b.get(off + it) }
            when {
                (platform == 3 || platform == 0) && (platform == 0 || lang == 0x409 || !out.containsKey(id)) ->
                    out[id] = String(raw, Charsets.UTF_16BE)
                platform == 1 -> mac.putIfAbsent(id, String(raw, Charsets.ISO_8859_1))
            }
        }
        for ((k, v) in mac) out.putIfAbsent(k, v)
        return out.mapValues { it.value.trim() }.filterValues { it.isNotEmpty() }
    }
}

object FontLibrary {
    val folder: File get() = File(Paths.docs, "Fonts")

    /** Your imported families (id "imported.<family>", like iOS). */
    @Volatile var families: List<FontFamily> = emptyList()
        private set

    fun storedFiles(): List<File> = (folder.listFiles { f -> f.extension.lowercase() in setOf("ttf", "otf") } ?: emptyArray()).toList()

    /** Copies a picked font in (its file name kept). Returns how many fonts were added (0: not a font or already there). */
    fun add(name: String, bytes: ByteArray): Int {
        val ext = name.substringAfterLast('.', "").lowercase()
        if (ext !in setOf("ttf", "otf")) return 0
        val faces = FontFileInfo.read(bytes)
        if (faces.isEmpty()) return 0
        folder.mkdirs()
        val dst = File(folder, name.replace('/', '_'))
        if (dst.exists()) return 0
        dst.writeBytes(bytes)
        reload()
        return faces.size
    }

    /** Removes an imported family's files (videos that used it fall back to the default font). */
    fun remove(family: FontFamily) {
        val ps = family.faces.map { it.ps }.toSet()
        for (f in storedFiles()) if (FontFileInfo.read(f.readBytes()).any { it.ps in ps }) f.delete()
        reload()
    }

    fun reload() {
        if (!runCatching { Paths.docs }.isSuccess) return
        val by = sortedMapOf<String, MutableList<FontFace>>()
        for (f in storedFiles()) for (face in FontFileInfo.read(runCatching { f.readBytes() }.getOrDefault(ByteArray(0)))) {
            by.getOrPut(face.family) { mutableListOf() } += FontFace(face.ps, f.path, face.weight, face.italic, face.range)
        }
        families = by.map { (name, list) ->
            val faces = list.sortedWith(compareBy({ if (it.italic) 1 else 0 }, { it.weight }))
            val upright = faces.filter { !it.italic }
            val start = if (upright.any { it.range != null }) 700.0
                        else upright.minByOrNull { kotlin.math.abs(it.weight - 400) }?.weight ?: 400.0
            FontFamily("imported.$name", name, emptyList(), start, faces, imported = true)
        }
        FontCatalog.changed()
    }
}

/** Liked fonts (iOS FontPicking, stored as "likedFonts": family ids, "builtin.<font>" for the phone's own). */
object FontLikes {
    const val key = "likedFonts"

    fun parse(raw: String?): List<String> {
        val out = mutableListOf<String>()
        for (k in (raw ?: "").split(',').map { it.trim() }.filter { it.isNotEmpty() }) {
            // older likes were single files: they count for their family
            val id = if (k.startsWith("builtin.") || FontCatalog.families.any { it.id == k }) k
                     else FontCatalog.lookup(k, null)?.first?.id ?: k
            if (id !in out) out += id
        }
        return out
    }

    fun toggled(raw: String?, key: String): String {
        val l = parse(raw).toMutableList()
        if (!l.remove(key)) l += key
        return l.joinToString(",")
    }
}
