package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.LaneDrag
import cz.krechler.bombocut.editor.addText
import cz.krechler.bombocut.editor.canRoll
import cz.krechler.bombocut.editor.deleteOverlay
import cz.krechler.bombocut.editor.dragAudio
import cz.krechler.bombocut.editor.dragOverlay
import cz.krechler.bombocut.editor.openingGaps
import cz.krechler.bombocut.editor.splitAll
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.TimelineSnap
import cz.krechler.bombocut.model.cutButtons
import cz.krechler.bombocut.model.edgeButtons
import cz.krechler.bombocut.model.footage
import cz.krechler.bombocut.model.hasGaps
import cz.krechler.bombocut.model.isGap
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

/** The timeline begins and ends with a text, picture, video or GIF (iOS 1.6 05, GapTests.swift). */
class GapTest {
    private fun text(start: Double, length: Double) = Overlay(kind = OverlayKind.Text("Title"), start = start, duration = length)

    /** Two clips of 5 s, a text from 1 to 3 s. */
    private fun project() = Project(name = "ends", clips = listOf("a.mp4", "b.mp4").map { Clip(mediaFile = it, sourceDuration = 5.0) }, overlays = listOf(text(1.0, 2.0)))

    private fun track(p: Project) = p.clips.joinToString(" ") { (if (it.isGap) "gap" else it.mediaFile.take(1)) + "%.1f".format(java.util.Locale.US, it.duration) }

    private fun EditorModel.drag(id: UUID, dt: Double, mode: LaneDrag = LaneDrag.move) { laneDragBegan(); dragOverlay(id, mode, dt); laneDragEnded() }
    private fun EditorModel.layer(id: UUID) = project.overlays.first { it.id == id }

    @Test fun aProjectWithoutGapsStaysAsItWas() {
        val p = project().let { it.copy(overlays = it.overlays + text(8.0, 6.0), audio = listOf(AudioItem(file = "s.m4a", name = "s", sourceDuration = 60.0, start = 0.0, duration = 60.0))) }
        assertEquals(10.0, p.duration, 1e-9)
        val m = EditorModel(p, null)
        m.mutate { q -> q.copy(clips = q.clips.map { it.copy(volume = 0.4) }) }
        m.trimBegan(p.clips[1].id); m.trimChanged(p.clips[1].id, false, -2.0); m.trimEnded()
        assertEquals("a5.0 b3.0", track(m.project))
        m.currentTime = 2.0
        m.splitAll()
        m.selectedClipID = m.project.clips[0].id
        m.deleteSelected()
        m.currentTime = 1.0
        m.addText("in")
        m.laneDragBegan(); m.dragAudio(p.audio[0].id, LaneDrag.move, 3.0); m.laneDragEnded()
        assertFalse(m.project.hasGaps)
        assertFalse(BomboJson.encodeToString(Project.serializer(), m.project).contains("\"gap\""))
    }

    @Test fun aTextInFrontOfTheFirstClip() {
        val p = project().let { it.copy(overlays = it.overlays + text(6.0, 1.0), audio = listOf(AudioItem(file = "s.m4a", name = "s", sourceDuration = 60.0, start = 1.0, duration = 6.0))) }
        val m = EditorModel(p, null); val id = p.overlays[0].id
        m.currentTime = 4.0
        m.laneDragBegan(); m.dragOverlay(id, LaneDrag.move, -3.0)
        assertEquals(listOf(-2.0..0.0), m.openingGaps)
        m.laneDragEnded()
        assertEquals("gap2.0 a5.0 b5.0", track(m.project))
        assertEquals(0.0, m.layer(id).start, 1e-6)
        assertEquals(8.0, m.layer(p.overlays[1].id).start, 1e-6)
        assertEquals(3.0, m.project.audio[0].start, 1e-6)
        assertEquals("the playhead stays on the same moment", 6.0, m.currentTime, 1e-6)
        m.drag(id, 5.0)
        assertEquals("a5.0 b5.0", track(m.project))
        assertEquals(3.0, m.layer(id).start, 1e-6)
        m.undo(); m.undo()
        assertEquals(p.clips, m.project.clips)
        m.redo()
        assertEquals("gap2.0 a5.0 b5.0", track(m.project))
        m.deleteOverlay(id)
        assertEquals("nothing shows there any more", "a5.0 b5.0", track(m.project))
    }

    @Test fun aTextPastTheLastClip() {
        val p = project(); val m = EditorModel(p, null); val id = p.overlays[0].id
        m.drag(id, 8.0)
        assertEquals("a5.0 b5.0 gap1.0", track(m.project))
        m.drag(id, 2.0, LaneDrag.tail)
        assertEquals(13.0, m.duration, 1e-6)
        m.selectedClipID = p.clips[0].id
        m.deleteSelected()
        assertEquals("b5.0 gap3.0", track(m.project))
        m.currentTime = 8.0 - 1.0 / 30
        m.addText("after")
        assertEquals(8.0 + Defaults.layerLength, m.duration, 1e-6)
    }

    @Test fun anEmptyProjectBegunWithAText() {
        val m = EditorModel(Project(name = "empty"), null)
        m.addText("first")
        val id = m.project.overlays[0].id
        assertEquals(Defaults.layerLength, m.duration, 1e-6)
        m.drag(id, 5.0)
        assertEquals(0.0, m.layer(id).start, 1e-6)
        m.selectOverlayNone()
        m.tapClip(m.project.clips[0].id)
        assertFalse("a video of layers only is as long as they are", m.canCloseGap)
        m.currentTime = 0.0
        m.addClips(listOf(Clip(mediaFile = "a.mp4", sourceDuration = 5.0)))
        assertEquals(listOf(true, false), m.project.clips.map { it.isGap })
        m.undo()
        m.deleteOverlay(id)
        assertTrue(m.project.clips.isEmpty())
    }

    private fun EditorModel.selectOverlayNone() { selectedOverlayID = null }

    @Test fun closingAndNoToolsOnAnEmptyPlace() {
        val p = project(); val m = EditorModel(p, null); val id = p.overlays[0].id
        m.drag(id, -3.0)
        assertEquals(listOf(1), m.project.cutButtons(60.0).map { it.cut })
        assertEquals(listOf(false), m.project.edgeButtons(60.0).map { it.start })
        assertFalse(m.canRoll(m.project.clips[1].id, true))
        assertEquals(setOf("a.mp4", "b.mp4"), m.project.mediaFiles)
        assertEquals(2, m.project.footage.size)
        m.tapClip(m.project.clips[0].id)
        assertNull(m.selectedIndex)
        assertTrue(m.canCloseGap)
        m.closeSelectedGap()
        assertEquals("a5.0 b5.0", track(m.project))
        assertEquals(0.0, m.layer(id).start, 1e-6)
        // a clip put in front of a title: the title stays with its empty place
        m.drag(id, -2.0)
        m.moveClip(2, 0)
        assertEquals("b5.0 gap2.0 a5.0", track(m.project))
        m.deleteOverlay(id)
        assertEquals("b5.0 a5.0", track(m.project))
    }

    @Test fun theEndsHoldALayerFirst() {
        fun past(s: Double, l: Double = 2.0) = TimelineSnap.past(s, l, 10.0, 0.7)
        assertEquals(0.0, past(-0.6), 0.0)
        assertEquals(-2.0, past(-2.7), 1e-9)
        assertEquals(8.0, past(8.5), 0.0)
        assertEquals(10.0, past(10.7), 1e-9)
        assertEquals("longer than the video: it doesn't jump out in front", 0.0, past(0.0, 14.0), 0.0)
    }
}
