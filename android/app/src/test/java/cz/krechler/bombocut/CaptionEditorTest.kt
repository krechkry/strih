package cz.krechler.bombocut

import cz.krechler.bombocut.editor.CaptionStyling
import cz.krechler.bombocut.editor.CaptionTabs
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.TemplateStore
import cz.krechler.bombocut.model.withTemplate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The tabbed captions panel (iOS CaptionsSheet editor: tabs, showCaptionForStyling, TemplateStore, templateCard). */
class CaptionEditorTest {
    private fun w(t: String, a: Double, b: Double) = CaptionWord(t, a, b)
    private val cue1 = CaptionCue(start = 1.0, end = 3.0, text = "ahoj světe", words = listOf(w("ahoj", 1.0, 1.6), w("světe", 1.8, 2.6)))
    private val cue2 = CaptionCue(start = 5.0, end = 6.0, text = "dobrý", words = listOf(w("dobrý", 5.0, 5.8)))
    private fun caps(anim: CaptionAnim) = Captions("cs", cue1.words + cue2.words, listOf(cue1, cue2),
                                                  CaptionTemplate.builtIns[0].style.copy(anim = anim))

    @Test fun theTabsAreTextStyleTranslatePresets() {
        assertEquals(listOf(0 to "Text", 1 to "Style", 3 to "Translate", 4 to "Presets"), CaptionTabs.shown)
    }

    @Test fun styleShowsACaptionInFull() {
        // between lines: the nearest line, in the middle (fade)
        assertEquals(2.0, CaptionStyling.frameFor(caps(CaptionAnim.fade), 3.5)!!, 1e-9)
        assertEquals(5.5, CaptionStyling.frameFor(caps(CaptionAnim.fade), 4.6)!!, 1e-9)
        // on a line where it shows in full: stays
        assertNull(CaptionStyling.frameFor(caps(CaptionAnim.fade), 2.0))
        // just after it came in (still fading): to where it is whole
        assertEquals(2.0, CaptionStyling.frameFor(caps(CaptionAnim.fade), 1.05)!!, 1e-9)
        // word by word: near the end, once every word is there
        val t = CaptionStyling.frameFor(caps(CaptionAnim.words), 1.2)!!
        assertEquals(2.85, t, 1e-9)
        assertTrue(t >= cue1.words.last().start)
        assertNull(CaptionStyling.frameFor(caps(CaptionAnim.none), 1.02))
    }

    @Test fun theStartingPresetsAreCopiedInOnce() {
        val store = MemorySettings()
        val first = TemplateStore.load(store)
        assertEquals(CaptionTemplate.builtIns.map { it.id }, first.map { it.id })
        assertTrue(first.none { it.builtIn })
        // your own one, an update, a deleted starting one: all kept
        val mine = TemplateStore.made(first, "  ", CaptionTemplate.builtIns[2].style)
        assertEquals("Mine 13", mine.name)
        TemplateStore.save(first.drop(1) + mine, store)
        val again = TemplateStore.load(store)
        assertEquals(12, again.size)
        assertEquals(mine, again.last())
        assertTrue(again.none { it.id == CaptionTemplate.cleanID })
    }

    @Test fun newLooksReachCopiesThatKeptTheirName() {
        val old = CaptionTemplate.builtIns.map { it.copy(builtIn = false, style = it.style.copy(size = 0.2)) }
        val renamed = old.mapIndexed { i, t -> if (i == 2) t.copy(name = "Moje") else t }
        val fresh = TemplateStore.refreshLooks(renamed)
        assertEquals(CaptionTemplate.builtIns[1].style, fresh[1].style)
        assertEquals(0.2, fresh[2].style.size, 1e-9)        // renamed: yours
        assertEquals(0.2, fresh[0].style.size, 1e-9)        // Clean: yours
    }

    @Test fun aPresetKeepsYourTextSettingsAndBehindSubject() {
        val c = caps(CaptionAnim.fade).let { it.copy(style = it.style.copy(punctuation = true, naturalBreaks = false, behindSubject = true)) }
        val t = CaptionTemplate.builtIns.first { it.name == "Cinematic" }
        val n = c.withTemplate(t)
        assertEquals(t.id, n.templateID)
        assertEquals(t.style.anim, n.style.anim)
        assertEquals(t.style.fontName, n.style.fontName)
        assertTrue(n.style.punctuation)
        assertEquals(false, n.style.naturalBreaks)
        assertTrue(n.style.behindSubject)
        assertNotEquals(c.style, n.style)
    }
}
