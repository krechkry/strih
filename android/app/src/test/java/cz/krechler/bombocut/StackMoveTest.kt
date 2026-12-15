package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.addSelectedToStack
import cz.krechler.bombocut.editor.addToStackTarget
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** iOS 1.5 24: a clip moves cleanly into another Stack (putStack), Join stack takes the clips between too. */
class StackMoveTest {
    private val clips = (0 until 5).map { Clip(mediaFile = "c$it.mp4", sourceDuration = 2.0) }

    @Test fun movingOutOfTheMiddleSplitsTheOldStack() {
        val old = ClipStack(clipIDs = clips.subList(0, 5).map { it.id })
        val p = Project(name = "p", clips = clips, stacks = listOf(old))
        val n = p.putStack(ClipStack(clipIDs = listOf(clips[2].id)).copy(clipIDs = listOf(clips[2].id)))
        val sets = n.stacks.map { it.clipIDs }.sortedBy { ids -> clips.indexOfFirst { it.id == ids[0] } }
        assertEquals(listOf(clips.subList(0, 2).map { it.id }, listOf(clips[2].id), clips.subList(3, 5).map { it.id }), sets)
    }

    @Test fun joinStackTakesTheClipsBetween() {
        val st = ClipStack(clipIDs = listOf(clips[0].id, clips[1].id))
        val m = EditorModel(Project(name = "p", clips = clips, stacks = listOf(st)), null)
        m.selectedClipID = clips[3].id
        assertEquals(st.id, m.addToStackTarget?.id)
        m.addSelectedToStack()
        assertEquals(clips.subList(0, 4).map { it.id }, m.project.stacks.single().clipIDs)
        m.selectedStackID = null; m.selectedClipID = clips[1].id
        assertNull(m.addToStackTarget)
    }
}
