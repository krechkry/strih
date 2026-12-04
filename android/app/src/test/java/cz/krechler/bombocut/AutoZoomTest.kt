package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.applyAutoZoomAll
import cz.krechler.bombocut.editor.editAutoZoomFraming
import cz.krechler.bombocut.editor.editedAutoZoom
import cz.krechler.bombocut.editor.setAutoZoom
import cz.krechler.bombocut.editor.setAutoZoomDirection
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipMap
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
