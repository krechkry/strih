package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.deleteSelectedStack
import cz.krechler.bombocut.editor.selectedStack
import cz.krechler.bombocut.editor.setStackTransform
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.editor.unstackSelected
import cz.krechler.bombocut.engine.ClipPlacement
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Stacks (iOS stackClips, unstackSelected, the Stack's placement on top of its clips). */
class StackTest {
    private fun model(): EditorModel {
        val clips = (1..3).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
        return EditorModel(Project(name = "t", clips = clips), null)
    }

    @Test fun pickStackTapAndUnstack() {
        val m = model()
        val (a, b, c) = m.project.clips
        // one clip makes no Stack
        assertFalse(m.stackClips(setOf(a.id)))
        // a and c: b between them joins
        assertTrue(m.stackClips(setOf(a.id, c.id)))
        assertEquals(listOf(a.id, b.id, c.id), m.selectedStack!!.clipIDs)
        // a tap on a stacked clip picks the Stack, the next one opens its quick menu, the third lets go
        m.selectedStackID = null
        m.tapClip(b.id)
        assertEquals(m.project.stacks[0].id, m.selectedStackID)
        m.tapClip(b.id)
        assertEquals(m.project.stacks[0].id, m.quickMenu)
        m.tapClip(b.id)
        assertEquals(null, m.selectedStackID)
        // while choosing a Stack, taps add and take away
        m.stackPick = emptySet(); m.tapClip(a.id); m.tapClip(b.id); m.tapClip(a.id)
        assertEquals(setOf(b.id), m.stackPick)
        m.stackPick = null
        m.selectedStackID = m.project.stacks[0].id
        m.unstackSelected()
        assertTrue(m.project.stacks.isEmpty())
        assertEquals(3, m.project.clips.size)
    }

    @Test fun stackPlacementGoesOnTop() {
        val m = model()
        m.stackClips(m.project.clips.map { it.id }.toSet())
        m.setStackTransform { it.copy(scale = 2.0) }
        val st = m.project.stacks[0]
        assertEquals(2.0, st.transform.scale, 0.0)
        // a clip with no placement of its own in a zoomed Stack: the Stack's matrix
        val e = ClipPlacement.effect(m.project.clips[1], 2.0, 1080, 1920, st, 0.0)
        assertTrue(e != null)
        val v = ClipPlacement.times(ClipPlacement.values(st.transform, 1080, 1920), ClipPlacement.values(m.project.clips[1].transform, 1080, 1920))
        assertEquals(2f, v[0], 1e-6f)
        m.deleteSelectedStack()
        assertTrue(m.project.clips.isEmpty())
    }
}
