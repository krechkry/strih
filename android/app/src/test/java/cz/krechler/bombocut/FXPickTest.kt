package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.applyCrossAll
import cz.krechler.bombocut.editor.finishApplyPick
import cz.krechler.bombocut.editor.startCrossPick
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.CopyProp
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.VHSFX
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** The Effects panel's Apply to (iOS Tests/FXPickTests.swift): All clips, or Pick clips in the timeline. The effect comes
 *  along with its settings, in one undo step. */
class FXPickTest {
    private fun model(n: Int, fx: Map<Int, ClipFX>, source: Int) = EditorModel(Project(name = "FX", clips = (0 until n).map { k ->
        Clip(mediaFile = "$k.mp4", sourceDuration = 2.0).let { c -> fx[k]?.let { c.withFXs(listOf(it)) } ?: c }
    }), null).also { it.selectedClipID = it.project.clips[source].id }

    @Test fun pickClipsGivesTheEffectOnlyToThePickedClips() {
        val vhs = ClipFX.factory(FXKind.vhs).copy(vhs = VHSFX(noise = 0.9))
        val m = model(4, mapOf(1 to vhs, 3 to ClipFX.factory(FXKind.censor)), source = 1)
        m.startCrossPick(CopyProp.fx)
        assertEquals(m.project.clips[1].id, m.applyPick?.source)
        m.tapClip(m.project.clips[1].id)   // the source itself can't be picked
        m.tapClip(m.project.clips[2].id)
        m.finishApplyPick()
        assertNull(m.applyPick)
        assertEquals(listOf(null, vhs, vhs, ClipFX.factory(FXKind.censor)), m.project.clips.map { it.fx })
        // one undo step takes it back off
        m.undo()
        assertNull(m.project.clips[2].fx)
    }

    @Test fun allClipsGivesEveryClipTheEffect() {
        val shake = ClipFX.factory(FXKind.cameraShake)
        val m = model(3, mapOf(0 to shake, 2 to ClipFX.factory(FXKind.dropShadow)), source = 0)
        m.applyCrossAll(CopyProp.fx)
        assertEquals(listOf(shake, shake, shake), m.project.clips.map { it.fx })
        m.undo()
        assertNull(m.project.clips[1].fx)
        assertEquals(FXKind.dropShadow, m.project.clips[2].fx?.kind)
    }
}
