package cz.krechler.bombocut

import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Strings
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.Locale

/** Formatting and strings exactly as on iOS. */
class FmtTest {
    @Test fun speedsLikeSwift() {
        assertEquals("2x", Fmt.speed(2.0))
        assertEquals("1.5x", Fmt.speed(1.5))
        assertEquals("0.25x", Fmt.speed(0.25))
        assertEquals("0.5x", Fmt.speed(0.5))
        assertEquals("12x", Fmt.speed(12.0))
    }

    @Test fun timesUseADotEvenInCzech() {
        val before = Locale.getDefault()
        Locale.setDefault(Locale.forLanguageTag("cs-CZ"))
        try {
            assertEquals("0:03.2", Fmt.time(3.2))
            assertEquals("1:05.0", Fmt.time(65.0))
            assertEquals("4.5s", Fmt.duration(4.5))
            assertEquals("2:05", Fmt.duration(125.0))
            assertEquals("+0.40s", Fmt.delta(0.4))
            assertEquals("−1.25s", Fmt.delta(-1.25))
        } finally { Locale.setDefault(before) }
    }

    @Test fun czechComesFromTheIosStrings() {
        val json = File("../../Bombocut/Localizable.xcstrings").readText()
        val cs = Strings.fromXcstrings(json, "cs")
        assertEquals("Duplikovat", cs.translate("Duplicate"))
        assertEquals("Odstranit ticho", cs.translate("Remove silence"))
        assertEquals("not a key", cs.translate("not a key"))
        assertTrue(Strings.fromXcstrings(json, "en").translate("Duplicate") == "Duplicate")
    }

    @Test fun czechCountsAndThePhone() {
        val cs = Strings.fromXcstrings(java.io.File("../../Bombocut/Localizable.xcstrings").readText(), "cs")
        val key = "Delete %lld projects?"
        assertEquals("Smazat %lld projekt?", cs.translate(key, 1))
        assertEquals("Smazat %lld projekty?", cs.translate(key, 3))
        assertEquals("Smazat %lld projektů?", cs.translate(key, 12))
        assertEquals("Smazat %lld projektů?", cs.translate(key))
        // no plural forms: the one there is
        assertEquals(cs.translate("%lld of %lld"), cs.translate("%lld of %lld", 1))
        assertEquals("Tohle telefon neutáhne", cz.krechler.bombocut.app.phoneWords(cs.translate("Too heavy for this iPhone")))
        assertEquals("Too heavy for this phone", cz.krechler.bombocut.app.phoneWords("Too heavy for this iPhone"))
        assertEquals("Runs on your phone, offline.", cz.krechler.bombocut.app.phoneWords("Runs on your iPhone, offline."))
    }

    /** Czech counts the iPhone's texts have in one form only (Android's own strings win over them). */
    @Test fun czechCountsOfClips() {
        fun table(f: String) = Strings.fromXcstrings(File(f).readText(), "cs")
        val cs = table("../../Bombocut/Localizable.xcstrings") + table("src/main/assets/strings-android.json")
        assertEquals(listOf("%lld klip", "%lld klipy", "%lld klipy", "%lld klipů", "%lld klipů"), listOf(1L, 2L, 4L, 5L, 22L).map { cs.translate("%lld clips", it) })
        assertEquals("%lld klipy, efekty, titulky a zvuk", cs.translate("%lld clips, effects, captions and sound", 3))
        assertEquals("%lld videa v souboru nebyla.", cs.translate("%lld videos weren't in the file.", 2))
        assertEquals("%lld snímky", cs.translate("%lld frames", 2))
    }
}
