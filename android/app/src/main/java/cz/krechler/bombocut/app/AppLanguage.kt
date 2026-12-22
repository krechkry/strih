// Ported from Bombocut/Model/Languages.swift (AppLanguage), iOS base ad3827a.
// iOS reads its .lproj bundles; Android reads the same Localizable.xcstrings (copied into the assets by Gradle).
package cz.krechler.bombocut.app

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.util.Locale

/** English keys → the translation in one language. English is the key itself. */
class Strings(private val table: Map<String, String>, private val plurals: Map<String, Map<String, String>> = emptyMap()) {
    fun translate(key: String): String = table[key] ?: key
    /** The form that goes with `n` (Czech: 1 projekt, 2 projekty, 5 projektů); the only one when there is one. */
    fun translate(key: String, n: Long): String {
        val forms = plurals[key] ?: return translate(key)
        return forms[when (n) { 1L -> "one"; 2L, 3L, 4L -> "few"; else -> "other" }] ?: translate(key)
    }
    operator fun plus(o: Strings) = Strings(table + o.table, plurals + o.plurals)

    companion object {
        val english = Strings(emptyMap())

        /** The `code` translations of an .xcstrings file (of device variations the iPhone's one, see `phoneWords`). */
        fun fromXcstrings(json: String, code: String): Strings {
            if (code == "en") return english
            val root = Json.parseToJsonElement(json).jsonObject
            val all = root["strings"]?.jsonObject ?: return english
            val out = HashMap<String, String>(all.size)
            val plurals = HashMap<String, Map<String, String>>()
            fun JsonObject.value(): String? = (get("stringUnit") as? JsonObject)?.get("value")?.jsonPrimitive?.content
            fun JsonObject.child(name: String): JsonObject? = get(name) as? JsonObject
            for ((key, v) in all) {
                val here = (v as? JsonObject)?.child("localizations")?.child(code) ?: continue
                val kinds = here.child("variations")
                val forms = kinds?.child("plural")?.mapNotNull { (k, f) -> (f as? JsonObject)?.value()?.let { k to it } }?.toMap()
                if (forms != null) plurals[key] = forms
                (here.value() ?: kinds?.child("device")?.child("other")?.value() ?: forms?.get("other"))?.let { out[key] = it }
            }
            return Strings(out, plurals)
        }
    }
}

/** A text iOS writes about the iPhone, said about this phone ("your iPhone" is "your phone" here). */
fun phoneWords(s: String): String = s.replace("iPhone's", "phone's").replace("iPhonem", "telefonem").replace("iPhonu", "telefonu")
    .replace(Regex("(this|your|the|This|Your|The) iPhone"), "$1 phone").replace("iPhone", "telefon")

/** The translation of a text about the phone itself (iOS key with "iPhone" in it). */
fun locPhone(key: String): String = phoneWords(loc(key))

/** The language of the app's own buttons and texts (English or Czech). */
object AppLanguage {
    val options = listOf(Triple("en", "English", "🇬🇧"), Triple("cs", "Čeština", "🇨🇿"))
    const val KEY = "appLanguage"

    /** Compose state: every text on the screen changes with the language (iOS `.id(language)`). */
    var strings: Strings by mutableStateOf(Strings.english)
        private set
    var current: String by mutableStateOf("en")
        private set

    /** Picked in the app, or the phone's language when it is one we have. */
    fun load(context: Context) {
        val prefs = context.getSharedPreferences("bombocut", Context.MODE_PRIVATE)
        val picked = prefs.getString(KEY, null)?.takeIf { c -> options.any { it.first == c } }
        val phone = Locale.getDefault().language.let { if (it == "sk") "cs" else it }
        val code = picked ?: if (options.any { it.first == phone }) phone else "en"
        set(context, code, save = false)
    }

    fun set(context: Context, code: String, save: Boolean = true) {
        current = code
        strings = if (code == "en") Strings.english else {
            // the iOS app's strings, plus the few only Android has (same format, assets/strings-android.json)
            fun read(name: String) = context.assets.open(name).bufferedReader().use { it.readText() }
            Strings.fromXcstrings(read("Localizable.xcstrings"), code) + Strings.fromXcstrings(read("strings-android.json"), code)
        }
        if (save) context.getSharedPreferences("bombocut", Context.MODE_PRIVATE).edit().putString(KEY, code).apply()
    }
}
