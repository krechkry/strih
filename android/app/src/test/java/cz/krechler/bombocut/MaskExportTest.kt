package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.useMaskFileAsOverlay
import cz.krechler.bombocut.engine.MaskExporter
import cz.krechler.bombocut.engine.MaskOut
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SubjectMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The cut-out / matte as a file (iOS MaskExporter) and back in as a layer (iOS useAsOverlay). */
class MaskExportTest {
    private val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0, outPoint = 2.0, mask = SubjectMask(), volume = 1.0, fadeIn = 0.3)
    private val b = Clip(mediaFile = "b.mp4", sourceDuration = 2.0)
    private val p = Project(name = "t", clips = listOf(b, a), overlays = listOf(Overlay(kind = OverlayKind.Text("x"), start = 0.0, duration = 1.0)),
                            background = listOf(0.2, 0.2, 0.2))

    @Test fun theClipAloneOnBlackOrGreen() {
        val m = MaskExporter.project(p, a, MaskOut.matte)
        assertEquals(listOf(a.id), m.clips.map { it.id })
        assertTrue(m.overlays.isEmpty())
        assertEquals(0.0, m.clips[0].volume, 0.0)
        assertEquals(0.0, m.clips[0].fadeIn, 0.0)
        assertEquals(a.mask, m.clips[0].mask)
        assertEquals(listOf(0.0, 0.0, 0.0), m.background)
        assertEquals(MaskExporter.screen, MaskExporter.project(p, a, MaskOut.cutout).background)
        // the green goes away with the layer's key
        val k = MaskExporter.screenKey
        assertEquals(0.0, k.key(0.0, 1.0, 0.0)[0], 1e-9)
        assertEquals(1.0, k.key(0.2, 0.2, 0.2)[0], 1e-9)
    }

    @Test fun usedAsALayerOverItsClip() {
        val dir = java.nio.file.Files.createTempDirectory("bc").toFile()
        Paths.docs = dir
        Paths.ensure()
        val f = java.io.File.createTempFile("cut", ".mp4").apply { writeText("x") }
        val m = EditorModel(p, null)
        assertTrue(m.useMaskFileAsOverlay(f, MaskOut.cutout, a.id))
        val o = m.project.overlays.last()
        assertEquals(2.0, o.start, 1e-9)
        assertEquals(2.0, o.duration, 1e-9)
        assertEquals(MaskExporter.screenKey, o.key)
        assertTrue(Paths.mediaFile((o.kind as OverlayKind.Video).file).exists())
        assertTrue(m.useMaskFileAsOverlay(f, MaskOut.matte, a.id))
        assertNull(m.project.overlays.last().key)
        assertEquals(BlendMode.multiply, m.project.overlays.last().blend)
        dir.deleteRecursively(); f.delete()
    }
}
