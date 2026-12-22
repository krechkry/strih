package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.setStackMembers
import cz.krechler.bombocut.editor.selectedStack
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKey
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test

/** iOS pinStackLayers: a trimmed Stack's layers stay on the frames they sit over (inbox 2026-11-29). */
class PinStackLayersTest {
    private fun model(vararg layers: Overlay): EditorModel {
        val clips = (1..3).map { Clip(mediaFile = "$it.mp4", sourceDuration = 4.0, inPoint = 0.0, outPoint = 2.0, aspect = 16.0 / 9) }
        val m = EditorModel(Project(name = "t", clips = clips, overlays = layers.toList()), null)
        m.stackClips(setOf(clips[0].id, clips[1].id))
        m.selectedStack!!.let { st -> m.setStackMembers(st.id, st.clipIDs.toSet() + layers.map { it.id }) }
        return m
    }

    private fun trimHead(m: EditorModel, by: Double) {
        val id = m.project.clips[0].id
        m.trimBegan(id); m.trimChanged(id, leading = true, delta0 = by); m.trimEnded()
    }

    @Test fun headTrimKeepsTheLayerOnItsFrames() {
        // a text over footage seconds 1.5...2.5 of the Stack (clip 1 at 1.5, clip 2 to 0.5)
        val t = Overlay(kind = OverlayKind.Text("hi"), start = 1.5, duration = 1.0)
        val m = model(t)
        trimHead(m, 0.5)
        val o = m.project.overlays.first { it.id == t.id }
        // the footage it was over moved 0.5 s earlier: so does the text, same length
        assertEquals(1.0, o.start, 1e-2)
        assertEquals(1.0, o.duration, 1e-2)
    }

    @Test fun layerOverCutFootageIsCutWithIt() {
        // a video over Stack seconds 0.2...1.2: the head trim takes 0.0...0.7 away
        val v = Overlay(kind = OverlayKind.Video("v.mp4", 10.0, 3.0), start = 0.2, duration = 1.0,
                        keys = listOf(OverlayKey(t = 0.0, transform = ClipTransform(x = 0.0), opacity = 1.0), OverlayKey(t = 1.0, transform = ClipTransform(x = 1.0), opacity = 1.0)))
        val gone = Overlay(kind = OverlayKind.Text("gone"), start = 0.1, duration = 0.4)
        val m = model(v, gone)
        trimHead(m, 0.7)
        assertNull(m.project.overlays.firstOrNull { it.id == gone.id })
        val o = m.project.overlays.first { it.id == v.id }
        assertEquals(0.0, o.start, 1e-2)
        assertEquals(0.5, o.duration, 2e-2)
        // the video starts later in its file, the picture keeps its place (x was 0.5 at the cut)
        assertEquals(3.5, (o.kind as OverlayKind.Video).inPoint, 2e-2)
        assertEquals(0.5, o.keys.first().transform.x, 5e-2)
    }

    @Test fun trimmed() {
        val o = Overlay(kind = OverlayKind.Text("x"), start = 1.0, duration = 2.0)
        assertNull(o.trimmed(1.0, 0.99))
        val m = o.trimmed(0.5, 0.5)
        assertNotNull(m)
        assertEquals(1.5, m!!.start, 1e-9); assertEquals(1.0, m.duration, 1e-9)
    }
}
