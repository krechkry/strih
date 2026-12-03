package cz.krechler.bombocut

import cz.krechler.bombocut.editor.ApplyKind
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.applyToAll
import cz.krechler.bombocut.editor.setSmoothSlowMo
import cz.krechler.bombocut.engine.SmoothSlowMo
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Smooth slow motion in Speed (iOS SpeedSheet, setSmoothSlowMo, FrameCompositor smoothSlowMo). */
class SmoothSlowMoTest {
    @Test fun framesBetween() {
        // 30 fps footage at 0.25x: a source frame every 133 ms, three new frames between, a quarter apart
        val f = SmoothSlowMo.fill(0, 133_333, 30.0)
        assertEquals(3, f.size)
        assertEquals(listOf(0.25f, 0.5f, 0.75f), f.map { it.second })
        assertEquals(33_333L, f[0].first)
        // 0.5x: one frame in the middle
        assertEquals(listOf(0.5f), SmoothSlowMo.fill(1_000_000, 1_066_667, 30.0).map { it.second })
        // normal speed, 24 fps footage, backwards, a jump: nothing
        assertTrue(SmoothSlowMo.fill(0, 33_333, 30.0).isEmpty())
        assertTrue(SmoothSlowMo.fill(0, 41_667, 30.0).isEmpty())
        assertTrue(SmoothSlowMo.fill(100_000, 33_333, 30.0).isEmpty())
        assertTrue(SmoothSlowMo.fill(0, 2_000_000, 30.0).isEmpty())
    }

    @Test fun neighboursOnly() {
        // 12 fps footage at 0.38x (what the emulator gave): source frames 219 ms apart, handed over out of order
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, speed = 0.38, smoothSlowMo = true)
        val step = SmoothSlowMo.step(c, 12.0)
        assertTrue(219_297L in step)
        assertTrue(438_595L !in step)
        assertTrue(SmoothSlowMo.fill(219_297, 657_895, 30.0, step).isEmpty())     // two frames apart: no mix
        assertEquals(6, SmoothSlowMo.fill(219_297, 438_595, 30.0, step).size)     // neighbours: 7 parts
    }

    @Test fun onlyWhenSlowed() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, speed = 0.5)
        assertFalse(SmoothSlowMo.wanted(c))
        assertTrue(SmoothSlowMo.wanted(c.copy(smoothSlowMo = true)))
        assertFalse(SmoothSlowMo.wanted(c.copy(smoothSlowMo = true, speed = 2.0)))
    }

    @Test fun toggleAndApplyAll() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, speed = 0.5)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 4.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a, b)), null)
        m.selectedClipID = a.id
        m.setSmoothSlowMo(true)
        assertTrue(m.project.clips[0].smoothSlowMo)
        m.applyToAll(ApplyKind.speed)
        assertTrue(m.project.clips[1].smoothSlowMo)
        m.undo(); m.undo()
        assertFalse(m.project.clips[0].smoothSlowMo)
    }
}
