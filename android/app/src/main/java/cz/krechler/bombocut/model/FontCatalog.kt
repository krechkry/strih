// Ported from Bombocut/Model/FontCatalog.swift and the picker's shared part of Editor/FontPicker.swift (FontChoice,
// FontTab, FontPicking): the families that come with the app (FontCatalogData) and the ones imported from Files,
// their weights and italics, and how a stored font (CaptionStyle.fontName = a PostScript name, fontWeight = the
// weight on its axis) is found again. Pure; the typefaces themselves are made in engine/Fonts.kt.
package cz.krechler.bombocut.model

import kotlin.math.abs
import kotlin.math.roundToInt

/** How a family looks, for the font picker's tabs (a family can be in several). */
enum class FontLook {
    light, fat, clean, round, technical, elegant, handwritten, wacky;

    val title: String
        get() = when (this) {
            light -> "Light"; fat -> "Fat"; clean -> "Clean"; round -> "Round"; technical -> "Technical"
            elegant -> "Elegant"; handwritten -> "Handwritten"; wacky -> "Wacky"
        }
}

/**
 * One font file of a family: a fixed weight, or a weight axis (`range`) when the file is variable. `ps` is what
 * CaptionStyle.fontName stores; `file`: the asset (bundled) or the imported file's name.
 */
data class FontFace(val ps: String, val weight: Double, val italic: Boolean,
                    val range: ClosedFloatingPointRange<Double>? = null, val file: String = "")

/** A typeface with its weights and italics. `defaultWeight`: the cut it starts with when picked (suits captions). */
data class FontFamily(val id: String, val title: String, val looks: List<FontLook>, val defaultWeight: Double,
                      val faces: List<FontFace>, val imported: Boolean = false) {
    val hasItalic: Boolean get() = faces.any { it.italic }

    /** The weights that can be picked (named steps of 100 on a weight axis, or the files there are). */
    fun weights(italic: Boolean): List<Double> {
        val pool = faces.filter { it.italic == italic }
        val use = pool.ifEmpty { faces }
        val out = sortedSetOf<Double>()
        for (f in use) {
            val r = f.range
            if (r != null) {
                for (w in 100..900 step 100) if (w.toDouble() in r) out.add(w.toDouble())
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
        return (use.minByOrNull { abs(it.weight - weight) } ?: faces[0]) to null
    }
}

/** A font the picker found for a style: its family, the weight it is set to and whether it is the italic. */
data class FontPick(val family: FontFamily, val weight: Double, val italic: Boolean)

object FontCatalog {
    /** The imported families (engine/Fonts.kt reads the Fonts folder and sets these). */
    @Volatile var imported: List<FontFamily> = emptyList()

    /** Every family to pick from: the bundled ones and the imported ones. */
    val families: List<FontFamily> get() = FontCatalogData.bundled + imported

    /** A stored name as it is now: older projects' names (one file per cut) point into today's families. */
    fun current(name: String, weight: Double?): Pair<String, Double?> {
        val l = FontCatalogData.legacy[name] ?: return name to weight
        return l.first to (weight ?: l.second)
    }

    /** The face a stored PostScript name is, with its family. */
    fun face(ps: String): Pair<FontFamily, FontFace>? {
        for (fam in families) fam.faces.firstOrNull { it.ps == ps }?.let { return fam to it }
        return null
    }

    /** The family a stored font belongs to, with the weight and slant it is set to. */
    fun lookup(name: String?, weight: Double?): FontPick? {
        name ?: return null
        val (ps, w) = current(name, weight)
        val (fam, f) = face(ps) ?: return null
        return FontPick(fam, w ?: f.weight, f.italic)
    }
}

/** A font picked in the picker: a built-in kind, or a family's file (PostScript name) at a weight. */
data class FontChoice(val font: CaptionFont, val name: String?, val weight: Double?) {
    fun apply(s: CaptionStyle): CaptionStyle = s.copy(font = font, fontName = name, fontWeight = weight)
}

/** The picker's tabs: your liked fonts, your imported fonts, then by look (iOS FontTab, same keys). */
sealed class FontTab(val key: String) {
    object Liked : FontTab("liked")
    object Imported : FontTab("imported")
    data class Look(val look: FontLook) : FontTab(look.name)

    val title: String get() = when (this) { Liked -> "Liked"; Imported -> "Imported"; is Look -> look.title }

    companion object {
        fun of(key: String): FontTab = when (key) {
            "liked" -> Liked
            "imported" -> Imported
            else -> Look(FontLook.entries.firstOrNull { it.name == key } ?: FontLook.clean)
        }
        val all: List<FontTab> get() = listOf(Liked, Imported) + FontLook.entries.map { Look(it) }
    }
}

/** What the picker's parts share: likes, the current font's key, the weight names (iOS FontPicking). */
object FontPicking {
    const val likedKey = "likedFonts"
    const val tabKey = "fontTab"

    /**
     * The phone's own fonts, each with the look it fits (iOS FontPicking.builtIn, named for what they are on Android).
     * Avenir and Futura are iPhone fonts: Android has no face like them, so they aren't offered (a text set to one
     * from the iPhone draws in the system font).
     */
    val builtIn: List<Triple<CaptionFont, String, FontLook>> = listOf(
        Triple(CaptionFont.heavy, "System", FontLook.clean), Triple(CaptionFont.rounded, "Rounded", FontLook.round),
        Triple(CaptionFont.condensed, "Condensed", FontLook.fat), Triple(CaptionFont.serif, "Serif", FontLook.elegant),
        Triple(CaptionFont.typewriter, "Typewriter", FontLook.technical), Triple(CaptionFont.mono, "Mono", FontLook.technical),
    )

    fun key(f: CaptionFont): String = "builtin." + f.name

    /** Liked fonts as family ids (older likes were single files: they count for their family). */
    fun liked(raw: String): List<String> {
        val out = mutableListOf<String>()
        for (k in raw.split(",").filter { it.isNotEmpty() }) {
            val id = if (k.startsWith("builtin.") || FontCatalog.families.any { it.id == k }) k
                     else FontCatalog.lookup(k, null)?.family?.id ?: k
            if (id !in out) out.add(id)
        }
        return out
    }

    /** The key of the font a style uses (its family, or the built-in kind). */
    fun currentKey(s: CaptionStyle): String = FontCatalog.lookup(s.fontName, s.fontWeight)?.family?.id ?: key(s.font)

    fun weightName(w: Double): String = when (w.roundToInt()) {
        100 -> "Thin"; 200 -> "Extra Light"; 300 -> "Light"; 400 -> "Regular"; 500 -> "Medium"
        600 -> "Semi Bold"; 700 -> "Bold"; 800 -> "Extra Bold"; 900 -> "Black"
        else -> "${w.roundToInt()}"
    }

    /** Light shows each family at its light end, Fat at its heaviest, the others at the weight it starts with. */
    fun previewWeight(fam: FontFamily, look: FontLook): Double {
        val ws = fam.weights(false)
        return when (look) {
            FontLook.light -> ws.firstOrNull { it >= 300 } ?: ws.firstOrNull() ?: fam.defaultWeight
            FontLook.fat -> ws.lastOrNull() ?: fam.defaultWeight
            else -> fam.defaultWeight
        }
    }

    /** What a tap on a family's tile picks: the weight the tab shows; the italic stays when the family has one. */
    fun pickFamily(style: CaptionStyle, fam: FontFamily, tabWeight: Double?): FontChoice {
        val cur = FontCatalog.lookup(style.fontName, style.fontWeight)
        val keepItalic = (cur?.italic ?: false) && fam.hasItalic
        val target = tabWeight ?: if (cur?.family?.id == fam.id) cur.weight else fam.defaultWeight
        val (face, w) = fam.resolve(target, keepItalic)
        return FontChoice(style.font, face.ps, w)
    }
}

/**
 * The fonts in a .ttf / .otf / .ttc file (iOS FontLibrary.faces): family name, PostScript name, weight from the
 * OS/2 table, italic, and the weight axis when the font is variable. Read straight from the font's tables.
 */
object FontFile {
    data class Info(val family: String, val face: FontFace)

    fun read(b: ByteArray, fileName: String): List<Info> = runCatching {
        if (b.size < 12) return emptyList()
        val tag = String(b, 0, 4, Charsets.ISO_8859_1)
        val starts = if (tag == "ttcf") (0 until u32(b, 8).toInt()).map { u32(b, 12 + 4 * it).toInt() } else listOf(0)
        starts.mapNotNull { one(b, it, fileName) }
    }.getOrDefault(emptyList())

    private fun u16(b: ByteArray, o: Int) = ((b[o].toInt() and 0xFF) shl 8) or (b[o + 1].toInt() and 0xFF)
    private fun u32(b: ByteArray, o: Int) = (u16(b, o).toLong() shl 16) or u16(b, o + 2).toLong()
    private fun fixed(b: ByteArray, o: Int) = (u32(b, o).toInt()).toDouble() / 65536.0

    private fun one(b: ByteArray, at: Int, fileName: String): Info? {
        val n = u16(b, at + 4)
        val tables = HashMap<String, Int>()
        for (i in 0 until n) {
            val r = at + 12 + 16 * i
            tables[String(b, r, 4, Charsets.ISO_8859_1)] = u32(b, r + 8).toInt()
        }
        val names = names(b, tables["name"] ?: return null)
        val ps = names[6] ?: return null
        val family = names[16] ?: names[1] ?: ps
        val style = names[17] ?: names[2] ?: ""
        var weight = 400.0
        var italic = style.contains("italic", true) || style.contains("oblique", true)
        tables["OS/2"]?.let { os2 ->
            weight = u16(b, os2 + 4).toDouble()
            if (u16(b, os2 + 62) and 1 != 0) italic = true
        }
        var range: ClosedFloatingPointRange<Double>? = null
        tables["fvar"]?.let { fv ->
            val axesAt = fv + u16(b, fv + 4)
            val count = u16(b, fv + 8)
            val size = u16(b, fv + 10)
            for (i in 0 until count) {
                val a = axesAt + i * size
                if (String(b, a, 4, Charsets.ISO_8859_1) == "wght") {
                    val lo = fixed(b, a + 4); val def = fixed(b, a + 8); val hi = fixed(b, a + 12)
                    if (hi > lo) { range = lo..hi; weight = def }
                }
            }
        }
        return Info(family, FontFace(ps, weight, italic, range, fileName))
    }

    /** The name table: Windows (Unicode) names first, Mac Roman ones when that's all there is. */
    private fun names(b: ByteArray, off: Int): Map<Int, String> {
        val count = u16(b, off + 2)
        val strings = off + u16(b, off + 4)
        val out = HashMap<Int, String>()
        for (i in 0 until count) {
            val r = off + 6 + 12 * i
            val platform = u16(b, r); val id = u16(b, r + 6); val len = u16(b, r + 8); val o = u16(b, r + 10)
            val s = when (platform) {
                0, 3 -> String(b, strings + o, len, Charsets.UTF_16BE)
                1 -> if (id in out) continue else String(b, strings + o, len, Charsets.ISO_8859_1)
                else -> continue
            }
            if (platform == 3 || platform == 0 || id !in out) out[id] = s
        }
        return out
    }

    /** Families from the faces in the imported files (iOS FontLibrary.reload): sorted, upright first by weight. */
    fun families(all: List<Info>): List<FontFamily> =
        all.groupBy { it.family }.toSortedMap().map { (name, infos) ->
            val faces = infos.map { it.face }.distinctBy { it.ps }.sortedWith(compareBy({ if (it.italic) 1 else 0 }, { it.weight }))
            val upright = faces.filter { !it.italic }
            val start = if (upright.any { it.range != null }) 700.0 else upright.minByOrNull { abs(it.weight - 400) }?.weight ?: 400.0
            FontFamily("imported.$name", name, emptyList(), start, faces, imported = true)
        }
}
