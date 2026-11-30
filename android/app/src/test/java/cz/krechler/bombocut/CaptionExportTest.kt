package cz.krechler.bombocut

import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionExport
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import org.junit.Assert.assertEquals
import org.junit.Test

/** CAP-01: the same .srt and text as the iPhone (the cases and answers of Tests/CaptionExportTests.swift). */
class CaptionExportTest {
    private fun caps(cues: List<CaptionCue>, words: List<CaptionWord>? = null, caps: Boolean = false) =
        Captions("cs", words ?: cues.flatMap { it.words }, cues, CaptionStyle(caps = caps))

    private fun cue(s: Double, e: Double, text: String) = CaptionCue(start = s, end = e, text = "", words = emptyList()).withText(text)

    @Test fun timestamp() {
        assertEquals("00:00:00,000", CaptionExport.timestamp(0.0))
        assertEquals("01:02:05,500", CaptionExport.timestamp(3725.5))
        assertEquals("00:01:00,000", CaptionExport.timestamp(59.9996))
        assertEquals("00:00:00,000", CaptionExport.timestamp(-1.0))
    }

    /** Numbered blocks, CRLF, line breaks kept, Czech letters intact, sorted by time. */
    @Test fun srtBlocks() {
        val c = caps(listOf(cue(2.5, 4.0, "a půl mega\nza Vetements"), cue(0.25, 2.0, "Žluťoučký kůň")))
        val srt = CaptionExport.srt(c, 10.0)
        val want = "1\r\n00:00:00,250 --> 00:00:02,000\r\nŽluťoučký kůň\r\n\r\n" +
            "2\r\n00:00:02,500 --> 00:00:04,000\r\na půl mega\r\nza Vetements\r\n"
        assertEquals(want, srt)
        assertEquals(srt, String(srt.toByteArray(Charsets.UTF_8), Charsets.UTF_8))
    }

    /** CAPS style shows in the file; lines past the video's end are cut there or dropped. */
    @Test fun srtCapsAndEnd() {
        val c = caps(listOf(cue(1.0, 3.0, "ahoj řeko"), cue(4.5, 6.0, "pryč")), caps = true)
        assertEquals("1\r\n00:00:01,000 --> 00:00:02,000\r\nAHOJ ŘEKO\r\n", CaptionExport.srt(c, 2.0))
    }

    @Test fun emptyLinesSkipped() {
        val c = caps(listOf(cue(0.0, 1.0, " "), cue(1.0, 2.0, "jo")))
        assertEquals("1\r\n00:00:01,000 --> 00:00:02,000\r\njo\r\n", CaptionExport.srt(c, 5.0))
        assertEquals("", CaptionExport.srt(caps(emptyList()), 5.0))
    }

    /** Plain text: one line of words, the full stops a style hides come back for untouched lines, edits win. */
    @Test fun plainText() {
        val words = listOf(CaptionWord("Ahoj,", 0.0, 0.5), CaptionWord("lidi.", 0.5, 1.0),
                           CaptionWord("Jak", 1.2, 1.5), CaptionWord("se", 1.5, 1.7), CaptionWord("máte?", 1.7, 2.0))
        // style hides commas and full stops: the cue shows the words without them
        val first = CaptionCue(start = 0.0, end = 1.0, text = "Ahoj lidi",
                               words = listOf(CaptionWord("Ahoj", 0.0, 0.5), CaptionWord("lidi", 0.5, 1.0)))
        val second = CaptionCue(start = 1.2, end = 2.0, text = "", words = emptyList()).withText("Jak se\nmáš?")   // typed by hand
        assertEquals("Ahoj, lidi. Jak se máš?", CaptionExport.plainText(caps(listOf(first, second), words)))
    }

    @Test fun fileName() {
        assertEquals("My project.srt", CaptionExport.fileName("My project"))
        assertEquals("a-b- c (English).srt", CaptionExport.fileName("a/b: c", "English"))
        assertEquals("Captions.srt", CaptionExport.fileName("  "))
        assertEquals("hidden.srt", CaptionExport.fileName(".hidden"))
    }

    /** "Čeština", "Čeština 2", "English": the first track of a language keeps the plain name (iOS captionExportTracks). */
    @Test fun trackNames() {
        val t = listOf(caps(emptyList()), caps(emptyList()).copy(language = "en"), caps(emptyList()))
        val names = t.indices.map { CaptionExport.trackName(t, it) { c -> if (c == "cs") "Čeština" else "English" } }
        assertEquals(listOf("Čeština", "English", "Čeština 2"), names)
    }
}
