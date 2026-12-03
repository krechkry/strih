package cz.krechler.bombocut

import cz.krechler.bombocut.editor.AdjustMath
import cz.krechler.bombocut.editor.CurveEdit
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.HslText
import cz.krechler.bombocut.editor.adjustLook
import cz.krechler.bombocut.editor.applyAdjustAll
import cz.krechler.bombocut.editor.editLook
import cz.krechler.bombocut.editor.lookEditBegan
import cz.krechler.bombocut.editor.lookEditEnded
import cz.krechler.bombocut.editor.resetLookTabs
import cz.krechler.bombocut.editor.resetParam
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.Keyframe
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.LookParam
import cz.krechler.bombocut.model.LookTab
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Adjust like iOS 1.4: Advanced (curves, HSL), live changes with one undo step, keyframes, Stacks, reset, Apply to. */
class AdjustAdvancedTest {
    private fun clip() = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)

    @Test fun liveChangeIsOneUndoStep() {
        val c = clip()
        val m = EditorModel(Project(name = "t", clips = listOf(c)), null)
        m.selectedClipID = c.id
        m.lookEditBegan()
        for (v in listOf(0.1, 0.2, 0.3)) m.editLook { LookParam.exposure.set(it, v) }
        // under the finger: shown, not yet in the project
        assertEquals(0.3, LookParam.exposure.get(m.adjustLook()), 1e-9)
        assertEquals(0.0, m.project.clips[0].effects.exposure, 1e-9)
        assertFalse(m.canUndo)
        m.lookEditEnded()
        assertNull(m.draft)
        assertEquals(0.3, m.project.clips[0].effects.exposure, 1e-9)
        m.undo()
        assertEquals(0.0, m.project.clips[0].effects.exposure, 1e-9)
        assertFalse(m.canUndo)
    }

    @Test fun curvesAndHslGoIntoTheLook() {
        val c = clip()
        val m = EditorModel(Project(name = "t", clips = listOf(c)), null)
        m.selectedClipID = c.id
        val curve = listOf(0.0, 0.0, 0.5, 0.7, 1.0, 1.0)
        m.lookEditBegan()
        m.editLook { it.copy(effects = it.effects.copy(curveR = curve, hslSat = Effects.flatHSL.toMutableList().also { a -> a[2] = 0.5 })) }
        m.lookEditEnded()
        val e = m.project.clips[0].effects
        assertEquals(curve, e.curveR)
        assertEquals(0.5, e.hslSat[2], 1e-9)
        assertTrue(e.hasCurves && e.hasHSL && e.hasColor)
        // Reset on Advanced puts back only curves and HSL
        m.editLook { LookParam.contrast.set(it, 0.4) }; m.lookEditEnded()
        m.resetLookTabs(listOf(LookTab.advanced))
        val r = m.project.clips[0].effects
        assertFalse(r.hasCurves || r.hasHSL)
        assertEquals(0.4, r.contrast, 1e-9)
    }

    @Test fun keyframedClipChangesTheKeyUnderThePlayhead() {
        val c = clip().copy(keyframes = listOf(Keyframe(t = 0.0, look = Look()), Keyframe(t = 2.0, look = Look())))
        val m = EditorModel(Project(name = "t", clips = listOf(c)), null)
        m.selectedClipID = c.id
        m.currentTime = 2.0
        m.editLook { LookParam.saturation.set(it, 0.5) }; m.lookEditEnded()
        val k = m.project.clips[0].keyframes
        assertEquals(2, k.size)
        assertEquals(0.5, k[1].look.effects.saturation, 1e-9)
        assertEquals(0.0, k[0].look.effects.saturation, 1e-9)
        // between keys: a new keyframe there
        m.currentTime = 1.0
        m.editLook { LookParam.saturation.set(it, -0.5) }; m.lookEditEnded()
        assertEquals(3, m.project.clips[0].keyframes.size)
        assertEquals(-0.5, m.project.clips[0].keyframes[1].look.effects.saturation, 1e-9)
        // the reset of a value: only where the playhead is
        m.resetParam(LookParam.saturation)
        assertEquals(0.0, m.project.clips[0].keyframes[1].look.effects.saturation, 1e-9)
        assertEquals(0.5, m.project.clips[0].keyframes[2].look.effects.saturation, 1e-9)
    }

    @Test fun stackTakesAdjust() {
        val a = clip(); val b = clip()
        val st = ClipStack(clipIDs = listOf(a.id, b.id))
        val m = EditorModel(Project(name = "t", clips = listOf(a, b), stacks = listOf(st)), null)
        m.selectedStackID = st.id
        m.editLook { LookParam.exposure.set(it, 0.25) }; m.lookEditEnded()
        assertEquals(0.25, m.project.stacks[0].effects.exposure, 1e-9)
        assertEquals(0.0, m.project.clips[0].effects.exposure, 1e-9)
    }

    @Test fun applyToAllClips() {
        val a = clip(); val b = clip().copy(keyframes = listOf(Keyframe(t = 1.0, look = Look())))
        val m = EditorModel(Project(name = "t", clips = listOf(a, b)), null)
        m.selectedClipID = a.id
        m.editLook { LookParam.vignette.set(LookParam.exposure.set(it, 0.2), 0.6) }; m.lookEditEnded()
        val f = LookFilter("bw")
        m.mutate { p -> p.copy(clips = p.clips.map { if (it.id == a.id) it.copy(filter = f) else it }) }
        m.applyAdjustAll()
        val o = m.project.clips[1]
        assertEquals(0.2, o.effects.exposure, 1e-9)
        assertEquals(0.6, o.keyframes[0].look.effects.vignette, 1e-9)
        assertEquals(f, o.filter)
    }

    @Test fun curveEditing() {
        val p = listOf(0.0 to 0.0, 1.0 to 1.0)
        assertEquals(1, CurveEdit.insertAt(p, 0.5))
        assertNull(CurveEdit.insertAt(p, 0.01))
        assertNull(CurveEdit.insertAt(p, 1.0))
        val three = listOf(0.0 to 0.0, 0.5 to 0.5, 1.0 to 1.0)
        // a middle point can't pass its neighbours, nothing leaves the square
        assertEquals(0.99 to 1.0, CurveEdit.move(three, 1, 2.0, 3.0))
        assertEquals(0.01 to 0.0, CurveEdit.move(three, 1, -1.0, -1.0))
        assertEquals(1, CurveEdit.nearest(three, 0.52f, 0.5f, 200f, 200f, 30f))
        assertNull(CurveEdit.nearest(three, 0.25f, 0.8f, 200f, 200f, 30f))
        assertEquals("+12", HslText.format(0.12)); assertEquals("-5", HslText.format(-0.05)); assertEquals("0", HslText.format(0.0))
    }

    @Test fun resetTabsOnEveryKeyframe() {
        val l = Look(effects = Effects(exposure = 0.3, grain = 0.5))
        val c = clip().copy(effects = l.effects, keyframes = listOf(Keyframe(t = 0.0, look = l), Keyframe(t = 1.0, look = l)))
        val r = AdjustMath.resetTabs(c, listOf(LookTab.basic))
        assertEquals(0.0, r.effects.exposure, 1e-9)
        assertTrue(r.keyframes.all { it.look.effects.exposure == 0.0 && it.look.effects.grain == 0.5 })
    }
}
