package cz.krechler.bombocut

import cz.krechler.bombocut.engine.TextRenderer
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.TemplateStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS 23 and 27 (SUBS-01 to 04): Yellow Box, Stacked emphasis, Box karaoke, VHS retro on Android. */
class CaptionSubsTest {
    private val b = CaptionTemplate.builtIns.associateBy { it.name }

    @Test fun bigWordsAndRowsLikeTheIPhone() {
        val w = listOf("tohle", "je", "naprosto", "šílený", "nápad")
        // at most two non-filler words, the longest (first of equals)
        assertEquals(listOf(false, false, true, true, false), CaptionStyle.bigWords(w))
        assertEquals(listOf(listOf(0, 1), listOf(2), listOf(3), listOf(4)), CaptionStyle.stackRows(CaptionStyle.bigWords(w)))
        // a tapped word keeps what you set
        assertEquals(listOf(true, false, true, false, false), CaptionStyle.bigWords(w, listOf(true, null, null, false, null)))
        // only fillers: the longest still big
        assertEquals(listOf(false, true), CaptionStyle.bigWords(listOf("a", "jsme")))
    }

    @Test fun tappingAWordFlipsItAndKeepsItUnderTheLine() {
        val words = listOf(CaptionWord("je", 0.0, 0.3), CaptionWord("naprosto", 0.3, 0.8))
        val cue = CaptionCue(start = 0.0, end = 0.8, text = "je naprosto", words = words)
        val c = Captions("cs", words, listOf(cue), b["Stacked emphasis"]!!.style).toggledBig(cue.id, 1)
        assertEquals(false, c.cues[0].words[1].big)
        assertEquals(false, c.words[1].big)
    }

    @Test fun rowStartsAndRendering() {
        val st = b["Stacked emphasis"]!!.style
        assertEquals(listOf(0, 2, 3, 4), TextRenderer.rowStarts("tohle je naprosto šílený nápad", emptyList(), st))
        assertEquals(listOf(0, 2), TextRenderer.rowStarts("a b\nc", emptyList(), CaptionStyle()))
        assertTrue(b["VHS retro"]!!.style.vhs == true && b["VHS retro"]!!.style.rules != null)
        assertTrue(b["Box karaoke"]!!.style.wordBoxSlide == true)
        assertEquals(0.28, b["Yellow Box"]!!.style.boxPadX!!, 0.0)
        // the jitter stays small and is fixed by the time
        assertEquals(TextRenderer.vhsJitter(1.0, 100.0), TextRenderer.vhsJitter(1.01, 100.0), 0.0)
        assertTrue(kotlin.math.abs(TextRenderer.vhsJitter(2.3, 100.0)) <= 4.5)
    }

    @Test fun laterPresetsComeAfterTheStartingOnesOnce() {
        val starting = CaptionTemplate.builtIns.take(8).map { it.copy(builtIn = false) }
        val mine = CaptionTemplate(name = "Mine 1", style = CaptionStyle())
        val ids = CaptionTemplate.builtIns.drop(8).map { it.id }
        val out = TemplateStore.addMissing(starting + mine, ids)
        assertEquals(listOf("Popping", "Yellow Box", "Stacked emphasis", "Box karaoke", "VHS retro", "Mine 1"), out.drop(7).map { it.name })
        assertEquals(out, TemplateStore.addMissing(out, ids))
    }
}
