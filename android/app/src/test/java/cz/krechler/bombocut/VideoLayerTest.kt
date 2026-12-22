package cz.krechler.bombocut

import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Test

/** Video layers in the compositor: which ones play and in which order. */
class VideoLayerTest {
    private fun layer(start: Double, dur: Double) = Overlay(kind = OverlayKind.Video("v.mp4", 10.0, 1.0), start = start, duration = dur)

    @Test fun orderAndTime() {
        val a = layer(0.5, 1.0); val b = layer(1.0, 1.0)
        val past = layer(9.0, 1.0)  // starts after the clips end: not played
        val text = Overlay(kind = OverlayKind.Text("hi"))
        val p = Project(name = "t", clips = listOf(Clip(mediaFile = "c.mp4", sourceDuration = 4.0)), overlays = listOf(a, text, b, past))
        // the last in the list is drawn on top, so it comes first
        assertEquals(listOf(b.id, a.id), CompositionBuilder.videoLayers(p).map { it.id })
        assertEquals(true, CompositionBuilder.blends(p))
    }
}
