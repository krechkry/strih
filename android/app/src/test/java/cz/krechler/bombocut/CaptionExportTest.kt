package cz.krechler.bombocut

import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionExport
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import org.junit.Assert.assertEquals
import org.junit.Test

/** Captions out as SRT and plain text (iOS CaptionExport.swift). */
class CaptionExportTest {
    @Test fun srtAndText() {
        val w = listOf(CaptionWord("Ahoj,", 0.5, 0.9), CaptionWord("světe", 1.0, 1.5))
        val caps = Captions("cs", w, listOf(CaptionCue(start = 0.5, end = 1.6, text = "Ahoj\nsvěte", words = w)), CaptionStyle(caps = true))
        assertEquals("1\r\n00:00:00,500 --> 00:00:01,600\r\nAHOJ\r\nSVĚTE\r\n", CaptionExport.srt(caps, 10.0))
        assertEquals("01:02:05,500", CaptionExport.timestamp(3725.5))
        assertEquals("My-project (cs).srt", CaptionExport.fileName("My/project", "cs"))
        assertEquals("Captions.srt", CaptionExport.fileName("..."))
    }
}
