// The Android side of FontCatalog.font (iOS b0b0c78): a stored font name and weight as a Typeface, from the font
// files in assets/fonts (copied from Bombocut/Fonts at build time). Weight axes through font variation settings.
package cz.krechler.bombocut.engine

import android.content.res.AssetManager
import android.graphics.Typeface
import cz.krechler.bombocut.model.FontCatalog
import java.util.concurrent.ConcurrentHashMap

object Fonts {
    /** Set at app start (MainActivity); without it every text uses the old built-in looks. */
    @Volatile var assets: AssetManager? = null
    private val cache = ConcurrentHashMap<String, Typeface>()

    /** The typeface for a stored font, or null when the app has no such font (the caller falls back). */
    fun typeface(name: String?, weight: Double?): Typeface? {
        val am = assets ?: return null
        val src = FontCatalog.source(name, weight) ?: return null
        val key = "${src.file}|${src.weight}"
        cache[key]?.let { return it }
        return try {
            val b = if (src.disk) Typeface.Builder(java.io.File(src.file)) else Typeface.Builder(am, "fonts/" + src.file)
            src.weight?.let { w ->
                b.setFontVariationSettings("'wght' ${"%.1f".format(java.util.Locale.ROOT, w)}")
                b.setWeight(w.toInt().coerceIn(1, 1000))
            }
            b.setItalic(src.italic)
            b.build()?.also { cache[key] = it }
        } catch (e: Exception) {
            null
        }
    }
}
