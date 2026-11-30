package cz.krechler.bombocut

import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionCutter
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Canvas
import cz.krechler.bombocut.model.CaptionPrefs
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.TemplateStore
import cz.krechler.bombocut.model.bestFrame
import cz.krechler.bombocut.model.cueTimed
import cz.krechler.bombocut.model.keepingOutside
import cz.krechler.bombocut.model.mergeCue
import cz.krechler.bombocut.model.moved
import cz.krechler.bombocut.model.next
import cz.krechler.bombocut.model.placementReset
import cz.krechler.bombocut.model.previous
import cz.krechler.bombocut.model.recut
import cz.krechler.bombocut.model.remembering
import cz.krechler.bombocut.model.splitCue
import cz.krechler.bombocut.model.styleFrame
import cz.krechler.bombocut.model.withCueOff
import cz.krechler.bombocut.model.withLines
import cz.krechler.bombocut.model.withTemplate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.UUID

/** Caption edits after they are made (iOS Captions.swift, CaptionsSheet.swift, EditorModel.swift). */
class CaptionEditsTest {
    private fun w(t: String, a: Double, b: Double) = CaptionWord(t, a, b)

    /** One stretch of speech, one line of 32 characters: everything on a single line. */
    private fun one(): Captions {
        val words = listOf(w("Ahoj", 0.2, 0.5), w("lidi", 0.6, 0.9), w("jak", 1.0, 1.2), w("se", 1.2, 1.3), w("máte", 1.4, 1.8))
        val style = CaptionStyle(lines = 1, maxChars = 32)
        return Captions("cs", words, CaptionCutter.cues(words, style), style)
    }

    @Test fun splitInTheGapNearestThePlayhead() {
        val c = one()
        assertEquals(1, c.cues.size)
        val id = c.cues[0].id
        // the gap between "lidi" (ends 0.9) and "jak" (starts 1.0) is at 0.95
        val (s, keep) = c.splitCue(id, 1.0)!!
        assertEquals(2, s.cues.size)
        assertEquals("Ahoj lidi", s.cues[0].text)
        assertEquals("jak se máte", s.cues[1].text)
        assertEquals(0.95, s.cues[0].end, 1e-9)
        assertEquals(0.95, s.cues[1].start, 1e-9)
        assertEquals(listOf(0.95), s.cuts)
        // the part under the playhead (1.0 is after the cut) is the new second one; the first keeps the id
        assertEquals(id, s.cues[0].id)
        assertEquals(s.cues[1].id, keep)
        assertEquals(listOf("jak", "se", "máte"), s.cues[1].words.map { it.text })
        // a new cut keeps the split
        val again = s.recut()
        assertEquals(listOf("Ahoj lidi", "jak se máte"), again.cues.map { it.text })
    }

    @Test fun splitNeedsTwoWords() {
        val c = Captions("cs", emptyList(), listOf(CaptionCue(start = 0.0, end = 1.0, text = "Ahoj lidi", words = emptyList())), CaptionStyle())
        assertNull(c.splitCue(c.cues[0].id, 0.5))
        assertNull(one().splitCue(UUID.randomUUID(), 0.5))
    }

    @Test fun mergeJoinsWithTheNextAndForgetsTheSplit() {
        val c = one()
        val (sp, _) = c.splitCue(c.cues[0].id, 1.0)!!
        assertEquals(2, sp.cues.size)
        val first = sp.cues[0]
        assertEquals(sp.cues[1].id, sp.next(first.id)?.id)
        assertEquals(first.id, sp.previous(sp.cues[1].id)?.id)
        assertNull(sp.previous(first.id))
        val m = sp.mergeCue(first.id)!!
        assertEquals(1, m.cues.size)
        assertEquals(first.id, m.cues[0].id)
        assertEquals("Ahoj lidi jak se máte", m.cues[0].text)
        assertEquals(sp.cues[1].end, m.cues[0].end, 1e-9)
        assertEquals(emptyList<Double>(), m.cuts)
        assertNull(m.mergeCue(first.id))   // nothing after it
    }

    @Test fun mergeWrapsByTheStyle() {
        val words = listOf(w("Titulky", 0.0, 0.5), w("z", 0.5, 0.6), w("iPhonu", 0.6, 1.0), w("jsou", 3.0, 3.3), w("tady", 3.3, 3.8))
        val style = CaptionStyle(lines = 2, maxChars = 12)
        val c = Captions("cs", words, CaptionCutter.cues(words, style), style)
        assertEquals(2, c.cues.size)
        val m = c.mergeCue(c.cues[0].id)!!
        assertEquals(CaptionCutter.wrap("Titulky z iPhonu jsou tady", 12, 2), m.cues[0].text)
        assertTrue(m.cues[0].text.contains("\n"))
    }

    @Test fun disabledLinesStayOffWhenCutAgain() {
        val c = one()
        val (s, _) = c.splitCue(c.cues[0].id, 1.0)!!
        val off = s.withCueOff(s.cues[1].id, true)
        assertEquals(true, off.cues[1].disabled)
        assertNull(off.cues[0].disabled)
        val again = off.recut()
        assertEquals(listOf(null, true), again.cues.map { it.disabled })
        assertNull(off.withCueOff(s.cues[1].id, false).cues[1].disabled)
    }

    @Test fun linesAndLengthCutAgainWithEditsKept() {
        val c = one()
        val edited = c.copy(cues = listOf(c.cues[0].withText("Ahoj lidi jak se mate")))
        val two = edited.withLines(2, 8)
        assertTrue(two.cues.size >= 2)
        assertTrue(two.cues.joinToString(" ") { it.text.replace("\n", " ") }.contains("mate"))
        assertEquals(8, two.style.maxChars)
        assertEquals(2, two.style.lines)
    }

    @Test fun lineMovedAndTrimmedStaysBetweenItsNeighbours() {
        val c = one()
        val (s, _) = c.splitCue(c.cues[0].id, 1.0)!!
        val a = s.cues[0]; val b = s.cues[1]
        // moved right into the next line: stops 0.02 before it, same length, words go along
        val moved = s.cueTimed(a.id, a.start + 5, a.end + 5, 10.0)
        val na = moved.cues[0]
        assertEquals(b.start - 0.02, na.end, 1e-9)
        assertEquals(a.end - a.start, na.end - na.start, 1e-9)
        assertEquals(na.start + (a.words[0].start - a.start), na.words[0].start, 1e-9)
        // trimmed: the end goes back, words squeeze
        val trimmed = s.cueTimed(b.id, b.start, b.start + 0.4, 10.0)
        assertEquals(b.start + 0.4, trimmed.cues[1].end, 1e-9)
        assertTrue(trimmed.cues[1].words.last().end <= b.start + 0.4 + 1e-9)
        // never shorter than 0.2 s, and 0.02 s after the line before (the split left them touching)
        val tiny = s.cueTimed(b.id, b.start, b.start + 0.05, 10.0)
        assertEquals(a.end + 0.02, tiny.cues[1].start, 1e-9)
        assertEquals(a.end + 0.22, tiny.cues[1].end, 1e-9)
        // unchanged: the same captions back (a split leaves the two touching, so take a line with room around it)
        assertEquals(c, c.cueTimed(c.cues[0].id, c.cues[0].start, c.cues[0].end, 10.0))
    }

    @Test fun placementReset() {
        val c = one().let { it.copy(style = it.style.copy(x = 0.1, rotation = 0.2, y = 0.5)) }
        assertTrue(c.moved)
        val r = c.placementReset()
        assertFalse(r.moved)
        assertEquals(0.5, r.style.y, 0.0)
    }

    @Test fun templateKeepsYourTextSettings() {
        val c = one().let { it.copy(style = it.style.copy(punctuation = true, naturalBreaks = false, behindSubject = true)) }
        val punch = CaptionTemplate.builtIns[1]
        val p = c.withTemplate(punch)
        assertEquals(punch.id, p.templateID)
        assertEquals(punch.style.maxChars, p.style.maxChars)
        assertEquals(CaptionAnim.highlight, p.style.anim)
        assertTrue(p.style.punctuation)
        assertFalse(p.style.naturalBreaks)
        assertTrue(p.style.behindSubject)
        // Punch is 16 characters on one line: the lines were cut again
        assertTrue(p.cues.all { it.text.length <= 16 || !it.text.contains(" ") })
        // Box keeps 2 x 32: no new cut, the lines stay (ids too)
        val box = one().let { it.copy(style = it.style.copy(lines = 2)) }
        val b = box.withTemplate(CaptionTemplate.builtIns[2])
        assertEquals(box.cues.map { it.id }, b.cues.map { it.id })
    }

    @Test fun yourPresetRemembersLines() {
        val mine = CaptionTemplate(name = "Mine", style = CaptionStyle())
        val list = listOf(CaptionTemplate.builtIns[0], mine)
        val r = list.remembering(1, 20, mine.id)
        assertEquals(1, r[1].style.lines)
        assertEquals(20, r[1].style.maxChars)
        assertEquals(list[0], r[0])
        assertEquals(list, list.remembering(1, 20, null))
    }

    @Test fun templatesSeededOnce() {
        Defaults.store = MemorySettings()
        val f = File.createTempFile("caption-templates", ".json").also { it.delete() }
        val first = TemplateStore.load(f)
        assertEquals(CaptionTemplate.builtIns.map { it.id }, first.map { it.id })
        assertTrue(first.none { it.builtIn })
        // deleted ones stay deleted
        TemplateStore.save(first.drop(1), f)
        assertEquals(2, TemplateStore.load(f).size)
        f.delete()
    }

    @Test fun newTrackOnATallCanvasIsShort() {
        Defaults.store = MemorySettings()
        CaptionPrefs.remember(punctuation = true)
        val s = CaptionPrefs.forNewTrack(CaptionStyle(), Canvas(9.0, 16.0))
        assertEquals(1, s.lines)
        assertEquals(CaptionPrefs.shortChars, s.maxChars)
        assertTrue(s.punctuation)
        assertEquals(2, CaptionPrefs.forNewTrack(CaptionStyle(), Canvas(16.0, 9.0)).lines)
    }

    @Test fun stylingShowsALineInFull() {
        val c = one()
        val cue = c.cues[0]
        // in the middle of a faded line: fine where it is
        assertNull(c.styleFrame((cue.start + cue.end) / 2))
        // at its very start (still fading in) or before it: to its middle
        assertEquals(bestFrame(cue, CaptionAnim.fade), c.styleFrame(cue.start + 0.01)!!, 1e-9)
        assertEquals((cue.start + cue.end) / 2, c.styleFrame(10.0)!!, 1e-9)
        val words = c.copy(style = c.style.copy(anim = CaptionAnim.words))
        assertEquals(cue.end - 0.15, words.styleFrame(0.0)!!, 1e-9)
    }

    @Test fun oneClipsCaptionsKeepTheOthers() {
        val old = Captions("cs", listOf(w("a", 0.1, 0.3), w("b", 5.1, 5.3)),
                           listOf(CaptionCue(start = 0.1, end = 0.5, text = "a", words = listOf(w("a", 0.1, 0.3))),
                                  CaptionCue(start = 5.1, end = 5.5, text = "b", words = listOf(w("b", 5.1, 5.3)))), CaptionStyle())
        val heard = Captions("cs", listOf(w("c", 5.2, 5.4)), listOf(CaptionCue(start = 5.2, end = 5.6, text = "c", words = listOf(w("c", 5.2, 5.4)))), CaptionStyle())
        val m = heard.keepingOutside(old, listOf(4.0..8.0))
        assertEquals(listOf("a", "c"), m.cues.map { it.text })
        assertEquals(listOf("a", "c"), m.words.map { it.text })
        assertNotNull(m)
    }
}
