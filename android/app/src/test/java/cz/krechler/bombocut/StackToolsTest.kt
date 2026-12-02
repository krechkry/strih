package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.duplicateStack
import cz.krechler.bombocut.editor.fitStack
import cz.krechler.bombocut.editor.resetStackTransform
import cz.krechler.bombocut.editor.selectedStack
import cz.krechler.bombocut.editor.setStackTransform
import cz.krechler.bombocut.editor.setStackVolume
import cz.krechler.bombocut.editor.splitStack
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The clip tools on a whole Stack (iOS splitStack, duplicateStack, fitStack, resetStackTransform, the Stack volume). */
class StackToolsTest {
    private fun model(): EditorModel {
        val clips = (1..3).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0, aspect = 16.0 / 9) }
        return EditorModel(Project(name = "t", clips = clips), null).also { it.stackClips(setOf(clips[0].id, clips[1].id)) }
    }

    @Test fun splitInTheMiddleOfAClipMakesTwoStacks() {
        val m = model()
        m.currentTime = 3.0   // in the middle of the second clip
        assertTrue(m.splitStack())
        assertEquals(4, m.project.clips.size)
        assertEquals(2, m.project.stacks.size)
        assertEquals(m.project.stacks[1].id, m.selectedStackID)
        assertEquals(listOf(m.project.clips[2].id), m.project.stacks[1].clipIDs)
        // at the Stack's edge nothing happens
        m.currentTime = 0.05
        m.selectedStackID = m.project.stacks[0].id
        assertFalse(m.splitStack())
        m.undo(); assertEquals(1, m.project.stacks.size); assertEquals(3, m.project.clips.size)
    }

    @Test fun duplicateCopiesClipsAndSettings() {
        val m = model()
        m.setStackVolume(0.5)
        m.duplicateStack()
        assertEquals(5, m.project.clips.size)
        assertEquals(2, m.project.stacks.size)
        val copy = m.selectedStack!!
        assertEquals(0.5, copy.volume, 1e-9)
        assertEquals(listOf(m.project.clips[2].id, m.project.clips[3].id), copy.clipIDs)
    }

    @Test fun fillAndReset() {
        val m = model()
        m.fitStack(fill = true)
        assertEquals((16.0 / 9) / (9.0 / 16), m.project.clips[0].transform.scale, 1e-9)
        assertEquals(1.0, m.project.clips[2].transform.scale, 1e-9)
        m.setStackTransform { it.copy(x = 0.3) }
        assertEquals(0.3, m.selectedStack!!.transform.x, 1e-9)
        m.resetStackTransform()
        assertTrue(m.selectedStack!!.transform.isIdentity)
    }
}
