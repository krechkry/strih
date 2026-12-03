// Ported from Bombocut/Model/FontCatalog.swift (iOS b0b0c78): the families that come with the app, their
// weights and italics, and how a stored font name (CaptionStyle.fontName, a PostScript name) and weight find
// their file. Imported fonts: FontLibrary.kt.
package cz.krechler.bombocut.model

import kotlin.math.abs

/** How a family looks, for the font picker's tabs (a family can be in several). */
enum class FontLook(val title: String) {
    light("Light"), fat("Fat"), clean("Clean"), round("Round"), technical("Technical"), elegant("Elegant"),
    handwritten("Handwritten"), wacky("Wacky")
}

/** One font file of a family: a fixed weight, or a weight axis (`range`) when the file is variable. */
data class FontFace(
    val ps: String,            // PostScript name, what CaptionStyle.fontName stores
    val file: String,          // the file in the app's assets
    val weight: Double,        // the file's own weight (a variable file's default)
    val italic: Boolean,
    val range: ClosedFloatingPointRange<Double>? = null,
)

/** A typeface with its weights and italics. */
data class FontFamily(
    val id: String,
    val title: String,
    val looks: List<FontLook>,
    /** The weight it starts with when picked (the cut that suits captions best). */
    val defaultWeight: Double,
    val faces: List<FontFace>,
    /** One of your own fonts (FontLibrary): its faces' `file` is a path on the phone. */
    val imported: Boolean = false,
) {
    val hasItalic: Boolean get() = faces.any { it.italic }

    /** The weights that can be picked (named steps of 100 on a weight axis, or the files there are). */
    fun weights(italic: Boolean): List<Double> {
        val pool = faces.filter { it.italic == italic }
        val use = pool.ifEmpty { faces }
        val out = sortedSetOf<Double>()
        for (f in use) {
            val r = f.range
            if (r != null) {
                var w = 100.0
                while (w <= 900.0) { if (w in r) out.add(w); w += 100.0 }
                if (out.isEmpty()) out.add(f.weight)
            } else out.add(f.weight)
        }
        return out.toList()
    }

    /** The file and the axis value for a weight and slant (the nearest there is). */
    fun resolve(weight: Double, italic: Boolean): Pair<FontFace, Double?> {
        val pool = faces.filter { it.italic == italic }
        val use = pool.ifEmpty { faces }
        use.firstOrNull { it.range != null }?.let { v ->
            val r = v.range!!
            return v to weight.coerceIn(r.start, r.endInclusive)
        }
        val f = use.minByOrNull { abs(it.weight - weight) } ?: faces[0]
        return f to null
    }
}

/** Where a stored font draws from: the asset file, its weight-axis value (null: the file's own), italic. */
data class FontSource(val file: String, val weight: Double?, val italic: Boolean, val variable: Boolean,
                      /** `file` is a font you imported (a path on the phone), not one in the app's assets. */
                      val disk: Boolean = false)

object FontCatalog {
    /** The app's families, then your imported ones (iOS: bundled + FontLibrary). */
    val families: List<FontFamily> get() = FontCatalogData.bundled + FontLibrary.families

    @Volatile private var psIndex: Map<String, Pair<FontFamily, FontFace>>? = null
    private val byPs: Map<String, Pair<FontFamily, FontFace>>
        get() = psIndex ?: buildMap { for (fam in families) for (f in fam.faces) put(f.ps, fam to f) }.also { psIndex = it }

    /** Imported fonts changed: names are looked up again. */
    fun changed() { psIndex = null }

    /** The family a stored font belongs to, with the weight and slant it is set to (Swift: lookup). */
    fun lookup(name: String?, weight: Double?): Triple<FontFamily, Double, Boolean>? {
        if (name == null) return null
        var ps = name
        var w = weight
        FontCatalogData.legacy[name]?.let { (lps, lw) -> ps = lps; if (w == null) w = lw }
        val (fam, f) = byPs[ps] ?: return null
        return Triple(fam, w ?: f.weight, f.italic)
    }

    /** The weight a named cut means ("Oswald-Bold" = 700), for names inside variable files that are not faces. */
    fun nameWeight(ps: String): Double? {
        val style = ps.substringAfterLast('-').lowercase().removeSuffix("italic")
        return mapOf("thin" to 100.0, "hairline" to 100.0, "extralight" to 200.0, "ultralight" to 200.0, "light" to 300.0,
            "regular" to 400.0, "" to 400.0, "book" to 400.0, "medium" to 500.0, "semibold" to 600.0, "demibold" to 600.0,
            "bold" to 700.0, "extrabold" to 800.0, "ultrabold" to 800.0, "black" to 900.0, "heavy" to 900.0)[style]
    }

    /** The file for a stored font name and weight (null when the app has no such font: the old `font` is used). */
    fun source(name: String?, weight: Double?): FontSource? {
        if (name == null) return null
        var ps: String = name
        var w = weight
        FontCatalogData.legacy[name]?.let { (lps, lw) -> ps = lps; if (w == null) w = lw }
        byPs[ps]?.let { (fam, f) ->
            val r = f.range
            return FontSource(f.file, if (r != null) (w ?: f.weight).coerceIn(r.start, r.endInclusive) else null, f.italic, r != null, fam.imported)
        }
        val file = FontCatalogData.instances[ps] ?: return null
        // a named cut of a variable file: the variable face of that file tells the axis
        val face = FontCatalogData.bundled.asSequence().flatMap { it.faces }.firstOrNull { it.file == file }
        val italic = ps.contains("Italic", ignoreCase = true)
        val r = face?.range ?: return FontSource(file, null, italic, false)
        return FontSource(file, (w ?: nameWeight(ps) ?: face.weight).coerceIn(r.start, r.endInclusive), italic, true)
    }
}
