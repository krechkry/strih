// The app's own fonts as Android typefaces (iOS FontCatalog.font + FontLibrary): the bundled families from the
// assets (assets/fonts, copied from Bombocut/Fonts at build), the imported ones from the Fonts folder, at a weight
// on their weight axis when the file is variable. A style without a font name uses the phone's own faces
// (TextRenderer.typeface). Typefaces are made once per (font, weight) and kept.
package cz.krechler.bombocut.engine

import android.content.Context
import android.content.res.AssetManager
import android.graphics.Typeface
import android.net.Uri
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.FontCatalog
import cz.krechler.bombocut.model.FontFamily
import cz.krechler.bombocut.model.FontFile
import cz.krechler.bombocut.model.Paths
import java.io.File
import kotlin.math.abs
import kotlin.math.roundToInt

object Fonts {
    private var assets: AssetManager? = null
    private val cache = HashMap<String, Typeface?>()

    /** Imported fonts live here (iOS: Application Support/Fonts). */
    val folder: File get() = File(Paths.docs, "Fonts")

    fun attach(context: Context) {
        if (assets == null) assets = context.applicationContext.assets
        reload()
    }

    /** Reads the imported files again (after an import or a removal). */
    fun reload() {
        val files = runCatching { folder.listFiles()?.filter { it.extension.lowercase() in setOf("ttf", "otf", "ttc") } }.getOrNull().orEmpty()
        FontCatalog.imported = FontFile.families(files.flatMap { f -> runCatching { FontFile.read(f.readBytes(), f.name) }.getOrDefault(emptyList()) })
        synchronized(cache) { cache.clear() }
    }

    /** The typeface a style draws with: its app font at its weight, or the phone's face for its kind. */
    fun typeface(s: CaptionStyle): Typeface = s.fontName?.let { typeface(it, s.fontWeight) } ?: TextRenderer.typeface(s.font)

    /** A font by PostScript name at a weight on its axis (null when it is missing). Older names are found where they live now. */
    fun typeface(name: String, weight: Double?): Typeface? {
        val (ps, w0) = FontCatalog.current(name, weight)
        val key = "$ps|${w0?.roundToInt()}"
        synchronized(cache) { if (key in cache) return cache[key] }
        val made = runCatching { make(ps, w0) }.getOrNull()
        synchronized(cache) { cache[key] = made }
        return made
    }

    private fun make(ps: String, weight: Double?): Typeface? {
        val (fam, face) = FontCatalog.face(ps) ?: return null
        val b = if (fam.imported) Typeface.Builder(File(folder, face.file))
                else Typeface.Builder(assets ?: return null, "fonts/${face.file}")
        val r = face.range
        var w = weight ?: face.weight
        if (r != null) {
            w = w.coerceIn(r.start, r.endInclusive)
            b.setFontVariationSettings("'wght' ${w.roundToInt()}")
        }
        b.setWeight(w.roundToInt().coerceIn(1, 1000))
        b.setItalic(face.italic)
        return b.build()
    }

    /** iOS FontLibrary.add: copies the picked .ttf / .otf files in. Returns how many fonts were added. */
    fun add(context: Context, uris: List<Uri>): Int {
        folder.mkdirs()
        var added = 0
        for (u in uris) runCatching {
            val name = context.contentResolver.query(u, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)
                ?.use { c -> if (c.moveToFirst()) c.getString(0) else null } ?: return@runCatching
            if (name.substringAfterLast('.', "").lowercase() !in setOf("ttf", "otf", "ttc")) return@runCatching
            val dst = File(folder, name.replace('/', '_'))
            if (dst.exists()) return@runCatching
            val bytes = context.contentResolver.openInputStream(u)?.use { it.readBytes() } ?: return@runCatching
            // only files that really are fonts, with a name to store
            if (FontFile.read(bytes, dst.name).isEmpty()) return@runCatching
            dst.writeBytes(bytes)
            added++
        }
        reload()
        return added
    }

    /** Removes an imported family's files (texts that used it fall back to the default font). */
    fun remove(fam: FontFamily) {
        val files = fam.faces.map { it.file }.toSet()
        for (f in files) runCatching { File(folder, f).delete() }
        reload()
    }

    /** The named weight closest to a value (Light, Regular, Bold...). */
    fun nearestStep(w: Double): Double = (w / 100).roundToInt() * 100.0

    fun nearest(w: Double, ws: List<Double>): Double = ws.minByOrNull { abs(it - w) } ?: w
}
