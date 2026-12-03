package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.editFilterFX
import cz.krechler.bombocut.editor.editFilterStrength
import cz.krechler.bombocut.editor.editFilterTweak
import cz.krechler.bombocut.editor.editedFilter
import cz.krechler.bombocut.editor.resetFilterSettings
import cz.krechler.bombocut.editor.setFilter
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FilterEffects
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.LookParam
import cz.krechler.bombocut.model.MyFilter
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/** The filter's own menu (iOS FilterAdjustMenu): strength, a saved filter's sliders, a built-in filter's film effects. */
class FilterAdjustTest {
    private fun model(): Pair<EditorModel, Clip> {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 3.0)
        return EditorModel(Project(name = "t", clips = listOf(c)), null).also { it.selectedClipID = c.id } to c
    }

    @Test fun ownFilterSlidersTweakOnlyThisClip() {
        val (m, _) = model()
        val own = MyFilter("my:A", "Warm", Effects(exposure = 0.2, temperature = 0.5), listOf("exposure"))
        m.setFilter(LookFilter(own.id, own = own))
        m.editFilterTweak(LookParam.exposure, 0.6)
        // live: shown, not stored, no undo step yet
        assertEquals(0.6, m.editedFilter!!.ownValue(LookParam.exposure)!!, 1e-9)
        assertNull(m.project.clips[0].filter!!.tweaks)
        m.liveEnded()
        val f = m.project.clips[0].filter!!
        assertEquals(0.6, f.ownEffects!!.exposure, 1e-9)
        assertEquals(0.5, f.ownEffects!!.temperature, 1e-9)   // the rest as saved
        assertEquals(0.2, own.effects.exposure, 1e-9)          // the saved filter stays as it was
        m.undo()
        assertNull(m.project.clips[0].filter!!.tweaks)
        m.redo()
        m.resetFilterSettings()
        assertNull(m.project.clips[0].filter!!.tweaks)
    }

    @Test fun builtInFilterEffectsAndStrength() {
        val def = FilterLibrary.builtIn.first { it.fx?.usesGrain == true }
        val (m, _) = model()
        m.setFilter(LookFilter(def.id))
        m.editFilterFX { it.copy(grain = 0.9) }
        m.editFilterStrength(0.5)
        m.liveEnded()
        val f = m.project.clips[0].filter!!
        assertEquals(0.9, f.shownFX!!.grain, 1e-9)
        assertEquals(0.5, f.strength, 1e-9)
        assertEquals(0.45, FilterEffects.effects(Effects(), f).grain, 1e-9)
        m.resetFilterSettings()
        assertEquals(def.fx, m.project.clips[0].filter!!.shownFX)
        assertEquals(1.0, m.project.clips[0].filter!!.strength, 1e-9)
    }

    @Test fun stackTakesEveryFilter() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 3.0); val b = Clip(mediaFile = "b.mp4", sourceDuration = 3.0)
        val st = ClipStack(clipIDs = listOf(a.id, b.id))
        val m = EditorModel(Project(name = "t", clips = listOf(a, b), stacks = listOf(st)), null)
        m.selectedStackID = st.id
        val own = MyFilter("my:B", "Mine", Effects(contrast = 0.3), emptyList())
        m.setFilter(LookFilter(own.id, own = own))
        assertEquals(own, m.project.stacks[0].filter!!.own)
        assertFalse(m.project.clips.any { it.filter != null })
    }
}
