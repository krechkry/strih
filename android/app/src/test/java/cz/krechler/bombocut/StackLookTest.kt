package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.editedCrop
import cz.krechler.bombocut.editor.setCrop
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.editor.stackPoint
import cz.krechler.bombocut.editor.selectedStack
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Effects
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** A Stack's crop (iOS stack.crop) and film effects on pictures drawn on the CPU (iOS OverlayRenderer). */
class StackLookTest {
    @Test fun stackCrop() {
        val clips = (1..2).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
        val m = EditorModel(cz.krechler.bombocut.model.Project(name = "t", clips = clips), null)
        m.stackClips(clips.map { it.id }.toSet())
        m.setCrop { it.copy(left = 0.2) }
        assertEquals(0.2, m.selectedStack!!.crop!!.left, 1e-9)
        assertEquals(0.2, m.editedCrop!!.left, 1e-9)
        assertTrue(m.project.clips.all { it.crop == null })
        m.setCrop { it.copy(left = 0.0) }
        assertNull(m.selectedStack!!.crop)
        // a spot on the preview back through the Stack's placement: unmoved = the same spot
        val (x, y) = m.stackPoint(m.selectedStack!!, 0.3, 0.7)
        assertEquals(0.3, x, 1e-9); assertEquals(0.7, y, 1e-9)
        val moved = m.selectedStack!!.copy(transform = ClipTransform(x = 0.1, scale = 2.0))
        val (x2, y2) = m.stackPoint(moved, 0.7, 0.5)
        assertEquals(0.55, x2, 1e-9); assertEquals(0.5, y2, 1e-9)
    }
}
