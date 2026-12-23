// The language subtitle lines are written in (iOS CaptionImport.guessLanguage, which asks the system's language recognizer;
// Android has none on every phone). Offline: common words of the 25 languages, and which accented letters each one has.
package cz.krechler.bombocut.model

import java.text.Normalizer

object LanguageGuess {
    /** Words people say all the time. "nb" and "tr" are only here to be told apart: the app has no captions in them. */
    private val words: Map<String, Set<String>> = mapOf(
        "cs" to "a se je to že jsem si na v co tak ale jako jak jsi jsme být už by když jen mě mi ne ano tady dneska dnes nebo protože bych není jste dobře děkuji děkuju moc ještě pro který která já ty my jo prosím bylo byl byla za",
        "sk" to "a sa je to že som si na v čo tak ale ako sme byť už by keď len ma mi nie áno tu dnes alebo pretože ste dobre ďakujem veľmi ešte pre ktorý ktorá ja ty my prosím bolo bol bola za máš",
        "pl" to "i się jest to że jestem na w co tak ale jak jesteś być już by kiedy tylko mnie mi nie tu dzisiaj albo bo dobrze dziękuję bardzo jeszcze dla który która czy ja ty my pan proszę było był była za są",
        "sl" to "in se je to da sem si na v kaj tako ampak kot kako smo biti že bi ko samo me mi ne ja tukaj danes ali ker ni ste dobro hvala zelo še za ki nisem jaz ti prosim bilo bil bila so",
        "hr" to "i se je to da sam si na u što ali kao kako smo biti već bi kad samo me mi ne ovdje danas ili jer nije ste dobro hvala vrlo još za koji koja nisam ja ti molim bilo bio bila šta su",
        "hu" to "a az és hogy nem van ez egy én te mi vagy igen de is meg csak már még mit jó itt most ha köszönöm nagyon ma lesz volt kell azt vagyok ti ők kérem",
        "fi" to "ja on se ei että minä sinä mitä mutta niin kun olen olet ole tämä hän me te vain nyt kiitos hyvin hyvä tänään täällä oli mun sun kyllä jos ovat",
        "et" to "ja on see ei et ma sa mis aga nii kui olen oled ole tema me te ainult nüüd aitäh hästi hea täna siin oli jah kas ka väga mina sina palun",
        "lv" to "un ir ka es tu kas bet tā kā esmu esi nav viņš viņa mēs jūs tikai tagad paldies labi šodien šeit bija jā vai ļoti par ar no man lūdzu",
        "lt" to "ir yra kad aš tu kas bet taip kaip esu esi nėra jis ji mes jūs tik dabar ačiū gerai šiandien čia buvo ar labai apie su iš tai man prašau",
        "mt" to "u li huwa hija jien int inti dan din ma mhux x kif illum hawn kien imma jew grazzi tajjeb ħafna biss għal fuq iva le minn se aħna għandi il l",
        "ro" to "și este că eu tu ce nu da dar cum sunt ești el ea noi voi doar acum mulțumesc bine azi aici era foarte pentru cu din pe la un o am ai mai să în vă rog",
        "it" to "e è che di il la non un una sono sei cosa ma come ho hai io tu noi per con questo qui oggi grazie bene molto anche più se mi ti si lo della nel perché sì ciao",
        "es" to "y es que de el la no un una soy eres qué pero como he has yo tú nosotros por para con esto aquí hoy gracias bien muy también más si me te se lo los las está del en porque sí hola",
        "pt" to "e é que de o a não um uma sou és está mas como tenho tem eu você tu nós por para com isto aqui hoje obrigado obrigada bem muito também mais se me te os as do da em no na isso porque sim olá",
        "fr" to "et est que de le la ne pas un une suis es quoi mais comme ai as je tu nous vous pour avec ce ça ici aujourd hui merci bien très aussi plus si me te se les des du dans il elle c j qu parce oui bonjour",
        "de" to "und ist dass das der die nicht ein eine bin bist was aber wie habe hast ich du wir ihr für mit hier heute danke gut sehr auch mehr wenn mich dich sich es zu von den auf ja nein weil bitte hallo",
        "nl" to "en is dat het de niet een ben bent wat maar hoe heb hebt ik je jij wij we voor met hier vandaag dank goed heel ook meer als mij zich te van op ja nee dit er zijn omdat hallo",
        "da" to "og er at det den ikke en et jeg du hvad men som har vi i for med her dag tak godt meget også mere hvis mig dig sig til af på ja nej hvor hvordan var fordi hej",
        "sv" to "och är att det den inte en ett jag du vad men som har vi ni i för med här idag tack bra mycket också mer om mig dig sig till av på ja nej hur var hej",
        "nb" to "og er at det den ikke en et jeg du hva men som har vi i for med her dag takk bra veldig også mer hvis meg deg seg til av på ja nei hvor hvordan var fordi hei",
        "en" to "and is that the not a an am are what but how have i you he she we they for with this here today thank thanks well very also more if me my your to of in it s m don t do because yes hello was on so",
        "tr" to "ve bir bu ne için ama ben sen biz evet hayır çok iyi değil var yok teşekkür bugün burada gibi daha da de mi mı ederim merhaba",
        "ru" to "и это что я не в на он она мы вы ты как но да нет так все если уже только очень здесь сегодня спасибо хорошо был была быть есть меня мне когда или потому привет по",
        "uk" to "і це що я не в на він вона ми ви ти як але так ні все якщо вже тільки дуже тут сьогодні дякую добре був була бути є мене мені коли або тому привіт та й з",
        "bg" to "и това че аз не в на той тя ние вие ти как но да ли така всичко ако вече само много тук днес благодаря добре беше съм си е сме сте ме ми кога или защото здравей за се",
        "el" to "και είναι ότι εγώ δεν στο το τι αλλά πώς έχω εσύ για με εδώ σήμερα ευχαριστώ",
    ).mapValues { (_, v) -> v.split(' ').toSet() }

    /** Letters beyond a to z (and beyond the shared Cyrillic ones) each language writes with. */
    private val letters: Map<String, String> = mapOf(
        "cs" to "áčďéěíňóřšťúůýž", "sk" to "áäčďéíĺľňóôŕšťúýž", "pl" to "ąćęłńóśźż", "sl" to "čšž", "hr" to "čćđšž", "hu" to "áéíóöőúüű",
        "fi" to "äöå", "et" to "äõöüšž", "lv" to "āčēģīķļņšūž", "lt" to "ąčęėįšųūž", "mt" to "ċġħżàèìòù", "ro" to "ăâîșțşţ",
        "it" to "àèéìíòóùú", "es" to "áéíñóúü", "pt" to "áâãàçéêíóôõú", "fr" to "àâæçèéêëîïôœùûüÿ", "de" to "äöüß", "nl" to "éëïóöüèáí",
        "da" to "æøåé", "sv" to "åäöé", "nb" to "æøåéòô", "en" to "é", "tr" to "çğıöşüâî",
        "ru" to "ыэёъщ", "uk" to "іїєґщ", "bg" to "ъщ",
    )
    private val special = letters.values.joinToString("").toSet()
    private val cyrillic = setOf("ru", "uk", "bg")
    private val noCaptions = setOf("nb", "tr")

    private fun plain(w: String) = Normalizer.normalize(w, Normalizer.Form.NFD).filter { it.code < 128 && it.isLetter() }
    private val plainWords by lazy { words.mapValues { (_, v) -> v.map { plain(it) }.filter { it.isNotEmpty() }.toSet() } }

    /** One of the 25, or null when it can't be told (too few words, another language). */
    fun guess(text: String): String? {
        val all = Normalizer.normalize(text, Normalizer.Form.NFC).lowercase().split(Regex("[^\\p{L}\\p{M}]+")).filter { it.isNotEmpty() }
        val by = all.groupBy { w ->
            when (Character.UnicodeScript.of(w[0].code)) {
                Character.UnicodeScript.LATIN -> "latin"; Character.UnicodeScript.CYRILLIC -> "cyrillic"
                Character.UnicodeScript.GREEK -> "greek"; else -> "other"
            }
        }
        val (script, said) = by.maxByOrNull { (_, v) -> v.sumOf { it.length } } ?: return null
        if (script == "other") return null
        if (script == "greek") return "el"
        val codes = if (script == "cyrillic") cyrillic else words.keys - cyrillic - "el"
        // typed without any accents: the words without them too
        val known = if (script == "latin" && said.none { w -> w.any { it.code > 127 } }) plainWords else words
        val score = codes.associateWith { 0.0 }.toMutableMap()
        val hits = codes.associateWith { 0 }.toMutableMap()
        for (w in said) {
            val having = codes.filter { w in known.getValue(it) }
            // a word only one language has says more than one half of Europe says
            for (c in having) { score[c] = score.getValue(c) + 1.0 / having.size; hits[c] = hits.getValue(c) + 1 }
            for (ch in w.toSet()) if (ch in special) {
                val can = codes.filter { ch in letters.getValue(it) }
                for (c in codes) score[c] = score.getValue(c) + if (c in can) 0.6 / can.size else -0.6
            }
        }
        val best = codes.maxByOrNull { score.getValue(it) } ?: return null
        // enough to go by: a fifth of the words or a clear lead by the letters
        if (score.getValue(best) < 1 || hits.getValue(best) < maxOf(1.0, said.size * 0.12)) return null
        return best.takeIf { it !in noCaptions }
    }
}
