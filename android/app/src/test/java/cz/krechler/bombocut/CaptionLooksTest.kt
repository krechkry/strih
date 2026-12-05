package cz.krechler.bombocut

import cz.krechler.bombocut.editor.CaptionMix
import cz.krechler.bombocut.engine.TextRenderer
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.RGBA
import cz.krechler.bombocut.model.TemplateStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Caption presets the second time (iOS 1.4 12 and 14): spoken word colors, two fonts, tight box. */
class CaptionLooksTest {
    @Test fun spokenWordColorsMatchIOS() {
        // printed by the iOS activePick (CaptionStyle.activePick, 3. 12. 2026)
        assertEquals(listOf(0, 2, 0, 2, 0, 1, 2, 1, 2, 0, 1, 0, 2, 1, 2, 1, 0, 2, 0, 1), (0 until 20).map { CaptionStyle.activePick(it, 3) })
        assertEquals(listOf(0, 1, 2, 0, 4, 2, 5, 2, 5, 3, 5, 3, 1, 2, 0, 2, 3, 2, 3, 5), (0 until 20).map { CaptionStyle.activePick(it, 6) })
        // never the same color twice in a row, and the same word always the same color
        for (n in 2..6) for (i in 1 until 300) assertNotEquals(CaptionStyle.activePick(i - 1, n), CaptionStyle.activePick(i, n))
        assertEquals(0, CaptionStyle.activePick(41, 1))
    }

    @Test fun spokenWordInkAndWordInk() {
        val s = CaptionTemplate.builtIns.first { it.name == "Brainrot" }.style
        assertEquals(RGBA.brainrotYellow, s.activeInk(0))
        assertEquals(RGBA.brainrotPurple, s.activeInk(1))
        assertNull(CaptionStyle().activeInk(3))
        // without word colors every word is the text color (white)
        assertEquals(RGBA.white, s.wordInk(5))
        val loud = CaptionStyle(wordColors = CaptionStyle.brainrotColors)
        assertEquals(RGBA.white, loud.wordInk(0)); assertEquals(RGBA.brainrotPurple, loud.wordInk(1)); assertEquals(RGBA.brainrotPurple, loud.wordInk(-3))
    }

    @Test fun theSpokenWordIsTrackedForColorsAndTheSecondFont() {
        assertTrue(TextRenderer.tracksSpoken(CaptionStyle(anim = CaptionAnim.highlight)))
        assertTrue(TextRenderer.tracksSpoken(CaptionStyle(activeColors = listOf(RGBA.red))))
        // Mixed font keeps its second font on the longest word, it does not follow the spoken word (iOS 27)
        assertEquals(false, TextRenderer.tracksSpoken(CaptionStyle(mixFontName = "InstrumentSerif-Italic")))
        assertEquals(false, TextRenderer.tracksSpoken(CaptionStyle(activeColors = emptyList())))
    }

    @Test fun theLongestWordWhereNothingIsSpoken() {
        assertEquals(2, CaptionStyle.mixWord(listOf("ahoj", "a", "světe!")))
        // the last of equals
        assertEquals(1, CaptionStyle.mixWord(listOf("abc", "def")))
        assertNull(CaptionStyle.mixWord(listOf("!", "")))
    }

    @Test fun addingAndTheDefaultSecondFont() {
        assertEquals("InstrumentSerif-Italic", CaptionMix.name)
        assertEquals(CaptionStyle.brainrotActive, CaptionMix.addColor(CaptionStyle.brainrotActive.take(2)))
        val full = CaptionMix.addColor(CaptionStyle.brainrotActive)
        assertEquals(RGBA.pink, full.last())
        val six = (1..10).fold(listOf(RGBA.red)) { s, _ -> CaptionMix.addColor(s) }
        assertEquals(CaptionStyle.maxActiveColors, six.size)
    }

    @Test fun savedPresetsGetTheNewLooksOnce() {
        val store = MemorySettings()
        // presets saved with the first looks (version 1): Brainrot kept its name, Popping was renamed
        val old = CaptionTemplate.builtIns.map { t -> t.copy(builtIn = false, style = t.style.copy(fontName = "Montserrat-Thin")) }
            .map { if (it.name == "Popping") it.copy(name = "Pop") else it }
        TemplateStore.save(old, store)
        store.set("presetsSeeded14", true); store.set("presetsLooks", 1.0)
        val now = TemplateStore.load(store)
        assertEquals("LuckiestGuy-Regular", now.first { it.name == "Brainrot" }.style.fontName)
        assertEquals("Montserrat-Thin", now.first { it.name == "Pop" }.style.fontName)
        assertEquals("Montserrat-Thin", now.first { it.name == "Clean" }.style.fontName)
        // only once: a later change of yours stays
        TemplateStore.save(now.map { if (it.name == "Brainrot") it.copy(style = it.style.copy(size = 0.1)) else it }, store)
        assertEquals(0.1, TemplateStore.load(store).first { it.name == "Brainrot" }.style.size, 1e-9)
    }
}
