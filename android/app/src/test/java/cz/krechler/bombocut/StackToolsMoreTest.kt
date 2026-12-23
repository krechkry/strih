package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.canSlip
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.selectedStack
import cz.krechler.bombocut.editor.setStackSpeed
import cz.krechler.bombocut.editor.slipTo
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.editor.selectAudio
import cz.krechler.bombocut.editor.stackSoundFromVideo
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Keyframe
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Stack Speed, Sound from video on a Stack, Slip on a video layer (iOS stackTools, overlay tools). */
class StackToolsMoreTest {
    private fun model(): EditorModel {
        val clips = (1..2).map { Clip(mediaFile = "$it.mp4", sourceDuration = 4.0, inPoint = 0.0, outPoint = 2.0) }
        return EditorModel(Project(name = "t", clips = clips), null).also { it.stackClips(clips.map { c -> c.id }.toSet()) }
    }

    @Test fun stackSpeed() {
        val m = model()
        m.mutate { p -> p.copy(stacks = p.stacks.map { it.copy(keyframes = listOf(Keyframe(t = 2.0, look = Look()))) }) }
        assertEquals(4.0, m.duration, 1e-6)
        m.setStackSpeed(2.0)
        assertEquals(2.0, m.selectedStack!!.speed, 1e-9)
        assertEquals(2.0, m.duration, 1e-3)
        // the keyframe stays on the same moment of the footage (half way)
        assertEquals(1.0, m.selectedStack!!.keyframes[0].t, 1e-6)
        m.undo()
        assertEquals(4.0, m.duration, 1e-6)
    }

    @Test fun stackSoundFromVideo() {
        val m = model()
        m.setStackSpeed(2.0)
        assertTrue(m.stackSoundFromVideo())
        assertEquals(2, m.project.audio.size)
        assertTrue(m.project.clips.all { it.volume == 0.0 })
        assertEquals(2.0, m.project.audio[0].speed, 1e-9)
        assertEquals(1.0, m.project.audio[1].start, 1e-3)
        assertEquals(m.project.audio[1].id, m.selectedAudioID); assertEquals(null, m.selectedStackID)
        // nothing left to take
        m.selectAudio(null); m.selectedStackID = m.project.stacks[0].id
        assertFalse(m.stackSoundFromVideo())
    }

    @Test fun layerSlip() {
        val v = Overlay(kind = OverlayKind.Video("v.mp4", 10.0, 1.0), start = 0.0, duration = 3.0)
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 4.0)), overlays = listOf(v)), null)
        m.selectOverlay(v.id)
        assertTrue(m.canSlip)
        m.slipTo(9.0)
        assertEquals(7.0, (m.project.overlays[0].kind as OverlayKind.Video).inPoint, 1e-9)
        assertEquals(0.0, m.project.overlays[0].start, 1e-9)
    }
}

class StackFreezeTest {
    @Test fun freezeInAStack() {
        val clips = (1..2).map { Clip(mediaFile = "$it.mp4", sourceDuration = 4.0, inPoint = 0.0, outPoint = 2.0) }
        val m = EditorModel(Project(name = "t", clips = clips), null)
        m.stackClips(clips.map { it.id }.toSet())
        val sid = m.selectedStackID!!
        m.mutate { p -> p.copy(stacks = p.stacks.map { it.copy(keyframes = listOf(Keyframe(t = 3.0, look = Look()))) }) }
        m.currentTime = 1.0
        val still = Clip(mediaFile = "still.mp4", sourceDuration = 2.0, inPoint = 0.0, outPoint = 2.0, still = true)
        m.insertFreeze(clips[0].id, 1.0, still)
        // the still and the second half are in the Stack, which stays picked
        assertEquals(4, m.project.stacks[0].clipIDs.size)
        assertEquals(sid, m.selectedStackID)
        // the keyframe after the frozen frame moved on by the held frame's length
        assertEquals(5.0, m.project.stacks[0].keyframes[0].t, 1e-6)
    }
}
