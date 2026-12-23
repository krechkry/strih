// Ported from Bombocut/Model/Languages.swift (iOS a28b16c): CaptionLanguage, the 25 languages Parakeet hears.
package cz.krechler.bombocut.model

object CaptionLanguage {
    data class Item(val code: String, val name: String, val flag: String)

    val all = listOf(
        Item("bg", "Български", "🇧🇬"), Item("cs", "Čeština", "🇨🇿"), Item("da", "Dansk", "🇩🇰"),
        Item("de", "Deutsch", "🇩🇪"), Item("el", "Ελληνικά", "🇬🇷"), Item("en", "English", "🇬🇧"),
        Item("es", "Español", "🇪🇸"), Item("et", "Eesti", "🇪🇪"), Item("fi", "Suomi", "🇫🇮"),
        Item("fr", "Français", "🇫🇷"), Item("hr", "Hrvatski", "🇭🇷"), Item("hu", "Magyar", "🇭🇺"),
        Item("it", "Italiano", "🇮🇹"), Item("lt", "Lietuvių", "🇱🇹"), Item("lv", "Latviešu", "🇱🇻"),
        Item("mt", "Malti", "🇲🇹"), Item("nl", "Nederlands", "🇳🇱"), Item("pl", "Polski", "🇵🇱"),
        Item("pt", "Português", "🇵🇹"), Item("ro", "Română", "🇷🇴"), Item("ru", "Русский", "🇷🇺"),
        Item("sk", "Slovenčina", "🇸🇰"), Item("sl", "Slovenščina", "🇸🇮"), Item("sv", "Svenska", "🇸🇪"),
        Item("uk", "Українська", "🇺🇦"),
    )

    fun item(code: String) = all.firstOrNull { it.code == code }

    /** Country (ISO alpha-2) to its main caption language. */
    private val byCountry = mapOf(
        "CZ" to "cs", "SK" to "sk", "PL" to "pl", "DE" to "de", "AT" to "de", "CH" to "de", "LI" to "de", "FR" to "fr",
        "BE" to "fr", "LU" to "fr", "MC" to "fr", "ES" to "es", "MX" to "es", "AR" to "es", "CO" to "es", "CL" to "es",
        "PE" to "es", "IT" to "it", "SM" to "it", "PT" to "pt", "BR" to "pt", "NL" to "nl", "DK" to "da", "SE" to "sv",
        "FI" to "fi", "EE" to "et", "LV" to "lv", "LT" to "lt", "MT" to "mt", "HU" to "hu", "RO" to "ro", "MD" to "ro",
        "BG" to "bg", "HR" to "hr", "SI" to "sl", "GR" to "el", "CY" to "el", "UA" to "uk", "RU" to "ru"
    )

    fun language(country: String?): String? = country?.let { byCountry[it.uppercase()] }

    /** English plus the language of the phone's country (iOS suggestedSet). */
    fun suggestedSet(country: String?): Set<String> = setOfNotNull("en", language(country))

    /** The phone's own language first when it is one of the 25, else English (iOS CaptionLanguage.suggested). */
    val suggested: String get() = java.util.Locale.getDefault().language.takeIf { item(it) != null } ?: "en"

    /** Your caption languages (iOS Prefs.languages, key captionLanguages, comma separated). */
    fun mine(s: SettingsStore): Set<String> =
        (s.string("captionLanguages") ?: suggested).split(",").filter { it.isNotEmpty() }.toSet()

    fun setMine(s: SettingsStore, codes: Set<String>) = s.set("captionLanguages", codes.sorted().joinToString(","))
    fun name(code: String) = item(code)?.name ?: code
}
