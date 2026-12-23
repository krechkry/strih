package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.editOverlayOpacity
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.setOverlayBlend
import cz.krechler.bombocut.editor.setOverlaySpeed
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKey
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Test

/** Composite (blend mode, opacity) and a video layer's speed (iOS OverlaySheet blend and speed tabs). */
class LayerToolsTest {
    private val video = Overlay(kind = OverlayKind.Video("v.mp4", 20.0, 2.0), start = 1.0, duration = 4.0,
                                keys = listOf(OverlayKey(t = 0.0, transform = cz.krechler.bombocut.model.ClipTransform(), opacity = 1.0), OverlayKey(t = 4.0, transform = cz.krechler.bombocut.model.ClipTransform(), opacity = 1.0)))
    private fun model() = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 30.0)), overlays = listOf(video)), null)
        .also { it.selectOverlay(video.id) }

    @Test fun opacityWithKeyframesAddsOneAtThePlayhead() {
        val m = model()
        m.currentTime = 3.0
        m.editOverlayOpacity(0.4)
        val o = m.project.overlays[0]
        assertEquals(3, o.keys.size)
        assertEquals(0.4, o.pose(3.0).second, 1e-9)
        m.setOverlayBlend(BlendMode.screen)
        assertEquals(BlendMode.screen, m.project.overlays[0].blend)
    }

    @Test fun doubleSpeedHalvesTheLengthAndKeys() {
        val m = model()
        m.setOverlaySpeed(2.0)
        val o = m.project.overlays[0]
        assertEquals(2.0, o.speed, 1e-9)
        assertEquals(2.0, o.duration, 1e-9)
        assertEquals(2.0, o.keys.last().t, 1e-9)
    }

}
