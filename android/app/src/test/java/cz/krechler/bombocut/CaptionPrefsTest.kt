package cz.krechler.bombocut

import cz.krechler.bombocut.model.Canvas
import cz.krechler.bombocut.model.CaptionPrefs
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.SettingsStore
import org.junit.Assert.assertEquals
import org.junit.Test

/** iOS CaptionPrefs: a new captions track takes the remembered text settings and one short line on a tall canvas. */
class CaptionPrefsTest {
    private class Mem : SettingsStore {
        val m = HashMap<String, Any?>()
        override fun double(key: String) = m[key] as? Double
        override fun bool(key: String) = m[key] as? Boolean
        override fun string(key: String) = m[key] as? String
        override fun set(key: String, value: Any?) { m[key] = value }
    }

    @Test fun tallCanvasGetsOneShortLine() {
        val s = Mem()
        val base = CaptionTemplate.builtIns[0].style
        val tall = CaptionPrefs.forNewTrack(base, Canvas(9.0, 16.0), s)
        assertEquals(1, tall.lines); assertEquals(18, tall.maxChars)
        assertEquals(false, tall.punctuation); assertEquals(true, tall.naturalBreaks)
        val wide = CaptionPrefs.forNewTrack(base, Canvas(16.0, 9.0), s)
        assertEquals(base.lines, wide.lines); assertEquals(base.maxChars, wide.maxChars)
    }

    @Test fun rememberedTextSettings() {
        val s = Mem()
        CaptionPrefs.remember(s, punctuation = true, natural = false)
        val st = CaptionPrefs.forNewTrack(CaptionTemplate.builtIns[0].style, Canvas(16.0, 9.0), s)
        assertEquals(true, st.punctuation); assertEquals(false, st.naturalBreaks)
        assertEquals(true, s.bool("captionPunctuation"))
    }
}
