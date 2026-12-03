package cz.krechler.bombocut

import cz.krechler.bombocut.editor.CaptionTabs
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Test

/** The Translate tab glows once after captions are made (iOS hintTranslate, glowTranslate). */
class TranslateGlowTest {
    @Test fun glowsTranslate() {
        assertEquals("Translate", CaptionTabs.shown.first { it.first == CaptionTabs.TRANSLATE }.second)
        assertEquals(350L, CaptionTabs.GLOW_DELAY_MS)
        // nothing glows until captions are made
        assertFalse(EditorModel(Project(name = "t"), null).hintTranslate)
    }
}
