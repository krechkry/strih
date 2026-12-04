package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.anyKeyframeHere
import cz.krechler.bombocut.editor.canEase
import cz.krechler.bombocut.editor.currentEase
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.selectedKeyframeTimes
import cz.krechler.bombocut.editor.setEasing
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.editor.toggleKeyframe
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Ease
import cz.krechler.bombocut.model.EaseDir
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** The keyframe diamond and Easing (Plynulost) on a Stack and on a layer, like on a clip (iOS). */
class EaseEverywhereTest {
    @Test fun stackKeyframesAndEasing() {
        val clips = (1..2).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
        val m = EditorModel(Project(name = "t", clips = clips), null)
        m.stackClips(clips.map { it.id }.toSet())
        m.currentTime = 0.5; m.toggleKeyframe()
        m.currentTime = 3.0; m.toggleKeyframe()
        assertEquals(listOf(0.5, 3.0), m.project.stacks[0].keyframes.map { it.t })
        assertTrue(m.anyKeyframeHere)
        assertEquals(listOf(0.5, 3.0), m.selectedKeyframeTimes)
        m.currentTime = 1.0
        assertTrue(m.canEase)
        m.setEasing(Ease.linear, EaseDir.`in`)
        assertEquals(Ease.linear to EaseDir.`in`, m.currentEase)
        assertEquals(EaseDir.`in`, m.project.stacks[0].keyframes[0].easeDir)
        // the diamond again on a keyframe takes it away
        m.currentTime = 3.0; m.toggleKeyframe()
        assertEquals(1, m.project.stacks[0].keyframes.size)
    }

    @Test fun layerKeysAndEasing() {
        val o = Overlay(kind = OverlayKind.Text("hi"), start = 1.0, duration = 2.0)
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 4.0)), overlays = listOf(o)), null)
        m.selectOverlay(o.id)
        assertFalse(m.canEase)
        m.currentTime = 1.0; m.toggleKeyframe()
        m.currentTime = 2.5; m.toggleKeyframe()
        assertEquals(listOf(0.0, 1.5), m.project.overlays[0].keys.map { it.t })
        assertEquals(listOf(1.0, 2.5), m.selectedKeyframeTimes)
        m.setEasing(Ease.quad, EaseDir.both, all = true)
        assertTrue(m.project.overlays[0].keys.all { it.ease == Ease.quad && it.easeDir == null })
    }
}
