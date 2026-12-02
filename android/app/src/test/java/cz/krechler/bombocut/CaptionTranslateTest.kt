package cz.krechler.bombocut

import cz.krechler.bombocut.engine.TranslationPacks
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionTranslate
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.jsonArray
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS Tests/AdjustTests.swift CaptionTranslateTests, plus the parts iOS covers through the app. */
class CaptionTranslateTest {
    private fun w(t: String, s: Double, e: Double) = CaptionWord(t, s, e)

    @Test fun sentencesSplitAtFullStopsAndPauses() {
        val words = listOf(w("Ahoj,", 0.0, 0.3), w("jak", 0.35, 0.5), w("se", 0.5, 0.6), w("máš?", 0.6, 0.9),
                           w("Dobře", 1.0, 1.3), w("díky", 3.0, 3.3), w("moc", 3.35, 3.6))
        assertEquals(listOf("Ahoj, jak se máš?", "Dobře", "díky moc"), CaptionTranslate.sentences(words).map { it.text })
    }

    @Test fun translationFillsTheSpokenTimeAndSkipsPauses() {
        val out = CaptionTranslate.words("one two", listOf(w("Jedna", 1.0, 1.5), w("dva", 3.0, 3.5)))
        assertEquals(2, out.size)
        assertEquals(1.0, out[0].start, 1e-6)
        assertTrue(out[1].end <= 3.5 + 1e-6)
        assertTrue(out[1].start >= 3.0 - 1e-6)
    }

    @Test fun pairsGoThroughEnglish() {
        assertEquals("zh-Hans", TranslationPacks.code("zh"))
        assertEquals("nb", TranslationPacks.code("no"))
        val cat = listOf("csen", "ende", "encs").associateWith { TranslationPacks.Pack(it, "1.0", emptyList()) }
        assertEquals(listOf("csen"), TranslationPacks.directions("cs", "en", cat))
        assertEquals(listOf("csen", "ende"), TranslationPacks.directions("cs", "de", cat))
        assertNull(TranslationPacks.directions("cs", "pl", cat))
        assertNull(TranslationPacks.directions("cs", "cs", cat))
    }

    @Test fun catalogKeepsTheNewestReleasePack() {
        val records = Json.parseToJsonElement("""[
          {"fromLang":"cs","toLang":"en","fileType":"model","version":"1.0","attachment":{"filename":"model.bin.gz","location":"a/1","size":10}},
          {"fromLang":"cs","toLang":"en","fileType":"lex","version":"1.0","attachment":{"filename":"lex.bin.gz","location":"a/2","size":5}},
          {"fromLang":"cs","toLang":"en","fileType":"model","version":"2.0","attachment":{"filename":"model2.bin.gz","location":"b/1","size":20}},
          {"fromLang":"cs","toLang":"en","fileType":"lex","version":"2.0","attachment":{"filename":"lex2.bin","location":"b/2","size":7}},
          {"fromLang":"cs","toLang":"en","fileType":"model","version":"3.0a1","filter_expression":"env.channel == 'nightly'","attachment":{"filename":"m3","location":"c/1","size":1}},
          {"fromLang":"cs","toLang":"en","fileType":"lex","version":"3.0a1","filter_expression":"env.channel == 'nightly'","attachment":{"filename":"l3","location":"c/2","size":1}}
        ]""").jsonArray
        val p = TranslationPacks.parse(records)["csen"]!!
        assertEquals("2.0", p.version)
        assertEquals(27L, p.size)
        assertEquals(listOf("model2.bin", "lex2.bin"), p.files.map { it.name })
    }

    @Test fun hintWordsGoThroughUntouched() {
        val p = CaptionTranslate.protect("Jedeme s Bombocutem do Prahy.", listOf("Bombocut"))
        assertEquals("Jedeme s ZQ0X do Prahy.", p.text)
        assertEquals("We go with Bombocut to Prague.", CaptionTranslate.restore("We go with ZQ0X to Prague.", p.names))
        assertNull(CaptionTranslate.restore("We go to Prague.", p.names))
    }

    @Test fun splitKeepsOrderAndGivesEachPieceAWord() {
        val s = CaptionTranslate.split("one two, three four five", listOf(1.0, 1.0, 1.0))
        assertEquals(3, s.size)
        assertTrue(s.all { it.isNotEmpty() })
        assertEquals("one two, three four five", s.joinToString(" "))
        assertEquals("one two\nthree", CaptionTranslate.twoLines("one two three"))
    }

    @Test fun translatedLinesKeepTheirTimes() {
        val words = listOf(w("Ahoj", 0.0, 0.4), w("všichni.", 0.5, 1.0), w("Jak", 2.0, 2.3), w("je?", 2.4, 2.8))
        val cues = listOf(CaptionCue(start = 0.0, end = 1.0, text = "Ahoj všichni.", words = words.take(2)),
                          CaptionCue(start = 2.0, end = 2.8, text = "Jak je?", words = words.drop(2)))
        val caps = Captions("cs", words, cues, CaptionStyle(punctuation = true))
        val s = CaptionTranslate.sentences(caps.words)
        val c = CaptionTranslate.captions(caps, s, listOf("Hello everyone.", "How is it?"), "en")
        assertEquals("en", c.language)
        assertEquals(listOf("Hello everyone.", "How is it?"), c.cues.map { it.text })
        assertEquals(listOf(0.0 to 1.0, 2.0 to 2.8), c.cues.map { it.start to it.end })
    }
}
