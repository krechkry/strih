// Swift's String.localizedStringWithFormat with an .xcstrings plural (one / few / many / other) for a count.
// AppLanguage keeps each plural form as "key#form"; English is the key itself.
package cz.krechler.bombocut.app

/** The plural form a count takes in a language (Czech: 1 den, 2 až 4 dny, 5 dní; English: 1 day, 2 days). */
fun pluralForm(language: String, n: Long): String = when (language) {
    "cs", "sk" -> when (n) { 1L -> "one"; in 2L..4L -> "few"; else -> "other" }
    else -> if (n == 1L) "one" else "other"
}

/** `key` (with %lld) in the app language, in the form that fits `n`. */
fun locp(key: String, n: Int): String {
    val form = pluralForm(AppLanguage.current, n.toLong())
    val s = AppLanguage.strings
    val text = s.translate("$key#$form").takeIf { it != "$key#$form" }
        ?: s.translate("$key#other").takeIf { it != "$key#other" }
        ?: s.translate(key)
    return fmt(text.replace("%lld", "%d").replace("%ld", "%d"), n)
}
