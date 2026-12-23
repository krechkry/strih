package cz.krechler.bombocut

import cz.krechler.bombocut.app.KeepAwake
import cz.krechler.bombocut.editor.EditorAwakeRule
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

class KeepAwakeTest {
    @Test fun theScreenGoesDarkOnlyAfterTheLastOneIsDone() {
        assertTrue(KeepAwake.hold())
        assertFalse(KeepAwake.hold())
        assertFalse(KeepAwake.release())
        assertTrue(KeepAwake.on)
        assertTrue(KeepAwake.release())
        assertFalse(KeepAwake.on)
        assertFalse(KeepAwake.release())
    }

    @Test fun whatKeepsTheEditorAwake() {
        assertFalse(EditorAwakeRule.on(playing = false, captions = false, translating = false, analysing = false, busy = false))
        for (k in 0 until 5) assertEquals(true, EditorAwakeRule.on(k == 0, k == 1, k == 2, k == 3, k == 4))
    }
}
