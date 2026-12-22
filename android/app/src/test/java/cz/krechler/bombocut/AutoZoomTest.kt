package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.applyAutoZoomAll
import cz.krechler.bombocut.editor.autoZoomSpan
import cz.krechler.bombocut.editor.editAutoZoomFraming
import cz.krechler.bombocut.editor.editAutoZoomLive
import cz.krechler.bombocut.editor.editedAutoZoom
import cz.krechler.bombocut.editor.editsAutoZoom
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.setAutoZoom
import cz.krechler.bombocut.editor.setAutoZoomDirection
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipMap
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.BomboJson
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** AutoZoom (iOS AutoZoomSheet, setAutoZoom, the direction swap, the stored JSON). */
class AutoZoomTest {
    @Test fun editsLikeIOS() {
        val clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 2.0), Clip(mediaFile = "b.mp4", sourceDuration = 2.0))
        val m = EditorModel(Project(name = "t", clips = clips), null)
        m.tapClip(clips[0].id)
        m.setAutoZoom(AutoZoom())
        assertEquals(1.2, m.editedAutoZoom!!.end.zoom, 1e-9)
        // zoom out swaps the framings
        m.setAutoZoomDirection(false)
        assertEquals(1.2, m.editedAutoZoom!!.start.zoom, 1e-9)
        assertEquals(1.0, m.editedAutoZoom!!.end.zoom, 1e-9)
        m.editAutoZoomFraming(true) { it.copy(zoom = 1.0, x = 0.0) }
        // both just as close: zoom in makes the end a little closer
        m.editAutoZoomFraming(false) { it.copy(zoom = 1.0) }
        m.setAutoZoomDirection(true)
        assertTrue(m.editedAutoZoom!!.end.zoom >= m.editedAutoZoom!!.start.zoom)
        m.applyAutoZoomAll()
        assertEquals(m.project.clips[0].autoZoom, m.project.clips[1].autoZoom)
        m.setAutoZoom(null)
        assertNull(m.editedAutoZoom)
    }

    private fun layer(m: EditorModel, id: java.util.UUID) = m.project.overlays.first { it.id == id }
    private val pic = Overlay(kind = OverlayKind.Image("pic.png"), start = 1.0, duration = 4.0, aspect = 1.0)
    private val text = Overlay(kind = OverlayKind.Text("Hi"), start = 0.0, duration = 4.0)
    private val adj = Overlay(kind = OverlayKind.Adjustment, start = 0.0, duration = 4.0)
    private fun layers() = EditorModel(Project(name = "layer zoom", clips = listOf(Clip(mediaFile = "a.mov", sourceDuration = 6.0, outPoint = 6.0)),
                                               overlays = listOf(pic, text, adj)), null)

    /** The panel works on a picture or text layer, one undo step per change, not on an adjustment layer (iOS
     *  OverlayAutoZoomTests testAutoZoomOnALayer). */
    @Test fun worksOnALayer() {
        val m = layers()
        m.selectOverlay(pic.id)
        assertTrue(m.editsAutoZoom); assertNull(m.editedAutoZoom)
        m.setAutoZoom(AutoZoom())
        assertEquals(1.2, layer(m, pic.id).autoZoom!!.end.zoom, 1e-9)
        assertEquals(pic.start to pic.end, m.autoZoomSpan)
        for (z in listOf(1.3, 1.7, 2.0)) m.editAutoZoomLive(false) { it.copy(zoom = z) }
        assertEquals("shown while it moves", 2.0, m.editedAutoZoom!!.start.zoom, 1e-9)
        assertEquals(1.0, layer(m, pic.id).autoZoom!!.start.zoom, 1e-9)
        m.liveEnded()
        assertEquals(2.0, layer(m, pic.id).autoZoom!!.start.zoom, 1e-9)
        m.undo(); assertEquals(1.0, layer(m, pic.id).autoZoom!!.start.zoom, 1e-9)
        m.undo(); assertNull(layer(m, pic.id).autoZoom)
        m.selectOverlay(text.id); m.setAutoZoom(AutoZoom()); assertTrue(layer(m, text.id).autoZoom != null)
        m.selectOverlay(adj.id); assertTrue(!m.editsAutoZoom)
        m.setAutoZoom(AutoZoom()); assertNull(layer(m, adj.id).autoZoom)
    }

    /** Apply to all: a layer's AutoZoom goes to the other layers that take it, never to an adjustment layer. */
    @Test fun aLayersGoesToAllLayers() {
        val m = layers()
        m.selectOverlay(pic.id)
        val z = AutoZoom(end = AutoZoom.Framing(1.7))
        m.setAutoZoom(z); m.applyAutoZoomAll()
        assertEquals(z, layer(m, text.id).autoZoom); assertNull(layer(m, adj.id).autoZoom)
        assertNull(m.project.clips[0].autoZoom)
    }

    @Test fun drawnOverTheClip() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, aspect = 9.0 / 16,
                     autoZoom = AutoZoom(end = AutoZoom.Framing(2.0, 0.1, 0.0)))
        // first frame as placed, last frame twice as close, looking 0.1 to the right
        val first = ClipMap.map(c, 0.0, 9.0 / 16)
        val last = ClipMap.map(c, 4.0, 9.0 / 16)
        assertEquals(0.5, ClipMap.apply(first, 1.0, 0.5).first, 1e-6)
        assertEquals(-0.2, ClipMap.apply(last, 0.5, 0.5).first, 1e-6)
        assertEquals(1.0 - 0.2, ClipMap.apply(last, 1.0, 0.5).first, 1e-6)
    }

    @Test fun readsOlderProjects() {
        val z = BomboJson.decodeFromString(AutoZoom.serializer(), """{"zoomIn":true,"amount":0.5,"focusX":0.2,"focusY":0}""")
        assertEquals(1.0, z.start.zoom, 1e-9)
        assertEquals(1.5, z.end.zoom, 1e-9)
        assertEquals(0.2 * (1 - 1 / 1.5), z.end.x, 1e-9)
    }
}
