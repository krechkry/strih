package cz.krechler.bombocut

import cz.krechler.bombocut.model.CaptionCutter
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionWord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** Short one-row captions keep the end of a sentence and the start of the next one apart (iOS CaptionSplitTests). */
class CaptionSentencesTest {
    @Test fun shortRowsKeepSentencesApart() {
        var t = 0.0
        val words = "Ahoj, já jsem Krištof. Dneska jdeme ven. Bude to dobrý. Uvidíš sám.".split(" ").map { w ->
            CaptionWord(w, t, t + 0.3).also { t += 0.35 }
        }
        val rows = CaptionCutter.cues(words, CaptionStyle(lines = 1, maxChars = 18, punctuation = false)).map { it.text }
        assertFalse(rows.toString(), rows.any { "Krištof Dneska" in it || "ven Bude" in it || "dobrý Uvidíš" in it })
        assertEquals("Ahoj já jsem Krištof Dneska jdeme ven Bude to dobrý Uvidíš sám", rows.joinToString(" "))
    }

    @Test fun aVeryShortSentenceDoesNotBlink() {
        val words = listOf(CaptionWord("Jo.", 0.0, 0.14), CaptionWord("Dneska", 0.16, 0.5), CaptionWord("jdeme", 0.52, 0.9), CaptionWord("ven.", 0.92, 1.3))
        assertEquals(listOf("Jo Dneska jdeme ven"), CaptionCutter.cues(words, CaptionStyle(lines = 1, maxChars = 22, punctuation = false)).map { it.text })
    }
}
