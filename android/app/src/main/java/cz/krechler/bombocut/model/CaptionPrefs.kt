// Ported from Prefs in Bombocut/Engine/Speech.swift and CaptionLanguage.suggestedSet in Bombocut/Model/Languages.swift
// (iOS 1.3.2): the caption languages picked on first start (Settings > Subtitles too). Same key as iOS.
package cz.krechler.bombocut.model

object Prefs {
    private const val key = "captionLanguages"

    /** Caption languages picked on first start (only a preference: they come first when you make captions). */
    var languages: Set<String>
        get() = (Defaults.store.string(key) ?: CaptionLanguage.suggested(java.util.Locale.getDefault().language))
            .split(",").filter { it.isNotEmpty() }.toSet()
        set(v) = Defaults.store.set(key, v.sorted().joinToString(","))

    /** Nothing was picked yet (the first start suggests a set). */
    val picked: Boolean get() = Defaults.store.string(key) != null
}

/** Country (ISO alpha-2 or alpha-3) to its main caption language (iOS CaptionLanguage.byCountry). */
private val byCountry = mapOf(
    "CZ" to "cs", "CZE" to "cs", "SK" to "sk", "SVK" to "sk", "PL" to "pl", "POL" to "pl", "DE" to "de", "DEU" to "de",
    "AT" to "de", "AUT" to "de", "CH" to "de", "CHE" to "de", "LI" to "de", "LIE" to "de", "FR" to "fr", "FRA" to "fr",
    "BE" to "fr", "BEL" to "fr", "LU" to "fr", "LUX" to "fr", "MC" to "fr", "MCO" to "fr", "ES" to "es", "ESP" to "es",
    "MX" to "es", "MEX" to "es", "AR" to "es", "ARG" to "es", "CO" to "es", "COL" to "es", "CL" to "es", "CHL" to "es",
    "PE" to "es", "PER" to "es", "IT" to "it", "ITA" to "it", "SM" to "it", "SMR" to "it", "PT" to "pt", "PRT" to "pt",
    "BR" to "pt", "BRA" to "pt", "NL" to "nl", "NLD" to "nl", "DK" to "da", "DNK" to "da", "SE" to "sv", "SWE" to "sv",
    "FI" to "fi", "FIN" to "fi", "EE" to "et", "EST" to "et", "LV" to "lv", "LVA" to "lv", "LT" to "lt", "LTU" to "lt",
    "MT" to "mt", "MLT" to "mt", "HU" to "hu", "HUN" to "hu", "RO" to "ro", "ROU" to "ro", "MD" to "ro", "MDA" to "ro",
    "BG" to "bg", "BGR" to "bg", "HR" to "hr", "HRV" to "hr", "SI" to "sl", "SVN" to "sl", "GR" to "el", "GRC" to "el",
    "CY" to "el", "CYP" to "el", "UA" to "uk", "UKR" to "uk", "RU" to "ru", "RUS" to "ru",
)

fun CaptionLanguage.language(forCountry: String?): String? = forCountry?.let { byCountry[it.uppercase()] }

/** English plus the language of the phone's country (iOS: the App Store country first; Android has the region). */
fun CaptionLanguage.suggestedSet(region: String?): Set<String> = setOfNotNull("en", language(region))

/** The phone's own language when it is one of the 25, else English. */
fun CaptionLanguage.suggested(phoneLanguage: String?): String =
    phoneLanguage?.takeIf { item(it) != null } ?: "en"
