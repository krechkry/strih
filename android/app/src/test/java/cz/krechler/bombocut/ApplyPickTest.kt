package cz.krechler.bombocut

import cz.krechler.bombocut.editor.ApplyKind
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.copier
import cz.krechler.bombocut.editor.finishApplyPick
import cz.krechler.bombocut.editor.startApplyPick
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Apply to > Pick clips (iOS PickSession): taps choose, ✓ applies in one undo step. */
class ApplyPickTest {
    @Test fun pickTwoOfThree() {
        val clips = (1..4).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
        val m = EditorModel(Project(name = "t", clips = clips.mapIndexed { k, c -> if (k == 0) c.copy(volume = 0.3) else c }), null)
        m.selectedClipID = clips[0].id
        m.startApplyPick(m.copier(ApplyKind.volume)!!)
        m.tapClip(clips[1].id); m.tapClip(clips[3].id); m.tapClip(clips[0].id)   // the source can't be picked
        m.tapClip(clips[2].id); m.tapClip(clips[2].id)                           // twice: let go
        m.finishApplyPick()
        assertNull(m.applyPick)
        assertEquals(listOf(0.3, 0.3, 1.0, 0.3), m.project.clips.map { it.volume })
        assertEquals(clips[0].id, m.selectedClipID)
        m.undo()
        assertEquals(1.0, m.project.clips[1].volume, 1e-9)
    }
}
