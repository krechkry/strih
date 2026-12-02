package cz.krechler.bombocut

import cz.krechler.bombocut.editor.FontSample
import org.junit.Assert.assertEquals
import org.junit.Test

/** The full-screen font picker's tiles show your words (iOS FontBrowser.shown). */
class FontSampleTest {
    @Test fun firstLineShortened() {
        assertEquals("Aa", FontSample.shown("", false))
        assertEquals("Ahoj", FontSample.shown("  Ahoj \nsvete", false))
        assertEquals("AHOJ", FontSample.shown("ahoj", true))
        assertEquals("Tohle je moc …", FontSample.shown("Tohle je moc dlouhy text", false))
    }
}
