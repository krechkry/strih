package cz.krechler.bombocut

import cz.krechler.bombocut.model.CaptionLanguage
import cz.krechler.bombocut.model.LanguageGuess
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class LanguageGuessTest {
    /** iOS CaptionImportTests.testGuessLanguage. */
    @Test fun guessLanguage() {
        assertEquals("cs", LanguageGuess.guess("Dobrý den, jak se dneska máte? Já se mám docela dobře, děkuji za optání."))
        assertEquals("en", LanguageGuess.guess("Hello there, how are you doing today? I am doing quite well, thank you for asking."))
    }

    /** The first subtitles of a video, in each of the 25 languages. */
    private val samples = mapOf(
        "bg" to "Здравейте, днес ще ви покажа как правя това видео. Не е трудно, но трябва малко време.",
        "cs" to "Ahoj, dneska vám ukážu, jak dělám tohle video. Není to těžké, ale chce to trochu času.",
        "da" to "Hej, i dag vil jeg vise jer, hvordan jeg laver denne video. Det er ikke svært, men det tager lidt tid.",
        "de" to "Hallo, heute zeige ich euch, wie ich dieses Video mache. Es ist nicht schwer, aber es braucht etwas Zeit.",
        "el" to "Γεια σας, σήμερα θα σας δείξω πώς φτιάχνω αυτό το βίντεο.",
        "en" to "Hi, today I will show you how I make this video. It is not hard, but it takes a little time.",
        "es" to "Hola, hoy os voy a enseñar cómo hago este vídeo. No es difícil, pero lleva un poco de tiempo.",
        "et" to "Tere, täna ma näitan teile, kuidas ma seda videot teen. See ei ole raske, aga võtab natuke aega.",
        "fi" to "Hei, tänään näytän teille, miten teen tämän videon. Se ei ole vaikeaa, mutta se vie vähän aikaa.",
        "fr" to "Salut, aujourd'hui je vais vous montrer comment je fais cette vidéo. Ce n'est pas difficile, mais ça prend un peu de temps.",
        "hr" to "Bok, danas ću vam pokazati kako radim ovaj video. Nije teško, ali treba malo vremena jer sam sam.",
        "hu" to "Sziasztok, ma megmutatom, hogyan készítem ezt a videót. Nem nehéz, de egy kis idő kell hozzá.",
        "it" to "Ciao, oggi vi mostro come faccio questo video. Non è difficile, ma ci vuole un po' di tempo.",
        "lt" to "Labas, šiandien parodysiu, kaip aš darau šį vaizdo įrašą. Tai nėra sunku, bet reikia šiek tiek laiko.",
        "lv" to "Sveiki, šodien es jums parādīšu, kā es taisu šo video. Tas nav grūti, bet vajag mazliet laika.",
        "mt" to "Hello, illum se nurikom kif nagħmel dan il-vidjow. Mhux diffiċli, imma jieħu ftit tal-ħin.",
        "nl" to "Hoi, vandaag laat ik jullie zien hoe ik deze video maak. Het is niet moeilijk, maar het kost wat tijd.",
        "pl" to "Cześć, dzisiaj pokażę wam, jak robię ten film. To nie jest trudne, ale zajmuje trochę czasu.",
        "pt" to "Olá, hoje vou mostrar como faço este vídeo. Não é difícil, mas leva um pouco de tempo.",
        "ro" to "Salut, azi o să vă arăt cum fac acest video. Nu este greu, dar durează puțin timp.",
        "ru" to "Привет, сегодня я покажу вам, как я делаю это видео. Это не сложно, но нужно немного времени.",
        "sk" to "Ahojte, dnes vám ukážem, ako robím toto video. Nie je to ťažké, ale chce to trochu času.",
        "sl" to "Živjo, danes vam bom pokazal, kako delam ta video. Ni težko, ampak vzame malo časa, ker sem sam.",
        "sv" to "Hej, idag ska jag visa er hur jag gör den här videon. Det är inte svårt, men det tar lite tid.",
        "uk" to "Привіт, сьогодні я покажу вам, як я роблю це відео. Це не складно, але потрібно трохи часу.",
    )

    @Test fun allTwentyFive() {
        assertEquals(CaptionLanguage.all.map { it.code }.toSet(), samples.keys)
        for ((code, text) in samples) assertEquals(text, code, LanguageGuess.guess(text))
    }

    @Test fun withoutAccents() {
        assertEquals("cs", LanguageGuess.guess("Ahoj, dneska vam ukazu, jak delam tohle video. Neni to tezke, ale chce to trochu casu. Ja jsem to delal uz vcera."))
    }

    @Test fun whenItCantTell() {
        assertNull(LanguageGuess.guess(""))
        assertNull(LanguageGuess.guess("12:30 ... 42 !"))
        assertNull(LanguageGuess.guess("Bombocut Media3 Kotlin"))
        // languages the app has no captions in
        assertNull(LanguageGuess.guess("今日はこのビデオの作り方をお見せします"))
        assertNull(LanguageGuess.guess("Hei, i dag skal jeg vise dere hva jeg gjør med denne videoen. Det er ikke vanskelig, men det tar litt tid. Takk, jeg er veldig glad i deg."))
        assertNull(LanguageGuess.guess("Merhaba, bugün size bu videoyu nasıl yaptığımı göstereceğim. Çok zor değil ama biraz zaman alıyor."))
    }
}
