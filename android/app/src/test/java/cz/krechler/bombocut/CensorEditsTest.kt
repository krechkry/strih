package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.FrameTools
import cz.krechler.bombocut.editor.censorFootage
import cz.krechler.bombocut.editor.moveCensorBox
import cz.krechler.bombocut.editor.moveCensorTarget
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.setCensorArea
import cz.krechler.bombocut.editor.setCensorEyeBlur
import cz.krechler.bombocut.editor.setCensorFaces
import cz.krechler.bombocut.editor.setCensorPeople
import cz.krechler.bombocut.editor.setCensorTarget
import cz.krechler.bombocut.editor.withCensor
import cz.krechler.bombocut.model.CensorArea
import cz.krechler.bombocut.model.CensorFX
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.NRect
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import androidx.compose.ui.geometry.Offset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** What the Censor panel does with its settings (iOS CensorEdits.swift). */
class CensorEditsTest {
    private val clip = Clip(mediaFile = "a.mp4", sourceDuration = 10.0, inPoint = 2.0, outPoint = 6.0)
    private val adjustment = Overlay(kind = OverlayKind.Adjustment, start = 0.0, duration = 4.0)
    private val video = Overlay(kind = OverlayKind.Video("v.mp4", sourceDuration = 8.0, inPoint = 1.0), start = 0.0, duration = 3.0)
    private val censor = ClipFX(FXKind.censor)

    /** An adjustment layer with a Censor Blur: nothing there is analysed ahead. */
    private fun onLayer() = EditorModel(Project(name = "t", clips = listOf(clip), overlays = listOf(adjustment.withFXs(listOf(censor)))), null)
        .also { it.selectOverlay(adjustment.id) }

    private val EditorModel.c: CensorFX get() = project.overlays[0].fxs.first { it.kind == FXKind.censor }.censorSettings

    @Test fun footageIsOnlyWhereSomethingMoves() {
        val m = EditorModel(Project(name = "t", clips = listOf(clip), overlays = listOf(video, adjustment)), null)
        m.selectedClipID = clip.id
        assertEquals("a.mp4" to (2.0 to 6.0), m.censorFootage?.let { it.file to (it.t0 to it.t1) })
        m.selectOverlay(video.id)
        assertEquals("v.mp4" to (1.0 to 4.0), m.censorFootage?.let { it.file to (it.t0 to it.t1) })
        m.selectOverlay(adjustment.id)
        assertNull(m.censorFootage)
    }

    @Test fun facesAloneCoverOnlyThem() {
        val m = onLayer()
        m.setCensorArea(CensorArea.whole)
        m.setCensorFaces(true)
        assertEquals(CensorArea.none, m.c.area)
        assertTrue(m.c.faces)
        // the last one off: the whole picture again
        m.setCensorPeople(true); m.setCensorFaces(false)
        assertEquals(CensorArea.none, m.c.area)
        m.setCensorPeople(false)
        assertEquals(CensorArea.whole, m.c.area)
    }

    @Test fun wholePictureTurnsTheRestOff() {
        val m = onLayer()
        m.setCensorArea(CensorArea.rect)
        m.setCensorFaces(true); m.setCensorEyeBlur(true)
        assertEquals(CensorArea.rect, m.c.area)   // a drawn area keeps them beside it
        m.setCensorArea(CensorArea.whole)
        assertFalse(m.c.faces || m.c.eyeBlur || m.c.people)
    }

    @Test fun aTargetTakesTheFollowing() {
        val m = onLayer()
        m.setCensorArea(CensorArea.rect)
        m.moveCensorBox(NRect(0.1, 0.1, 0.2, 0.2))
        m.moveCensorTarget(NRect(0.5, 0.5, 0.1, 0.1))
        assertNull(m.c.target)   // nothing picked yet
        m.setCensorTarget(true)
        assertEquals(m.c.box, m.c.target)
        assertNotNull(m.c.boxAt)
        m.moveCensorTarget(NRect(0.5, 0.5, 0.1, 0.1))
        assertEquals(0.5, m.c.target!!.x, 1e-9)
        assertEquals(0.1, m.c.box.x, 1e-9)   // the area keeps its place
        assertEquals(m.c.target, m.c.followed)
        m.setCensorTarget(false)
        assertNull(m.c.target)
        assertNull(m.c.boxAt)
    }

    @Test fun anAnalysisLandsOnWhatItWasMadeFor() {
        val p = Project(name = "t", clips = listOf(clip.withFXs(listOf(censor)), clip.copy(id = java.util.UUID.randomUUID()).withFXs(listOf(censor))), overlays = listOf(video.withFXs(listOf(censor))))
        val n = p.withCensor(p.clips[1].id, null, FXKind.censor) { it.copy(faces = true) }
        assertEquals(listOf(false, true), n.clips.map { it.fxs[0].censorSettings.faces })
        assertFalse(n.overlays[0].fxs[0].censorSettings.faces)
        // deleted while it ran: nothing changes
        assertEquals(p, p.withCensor(java.util.UUID.randomUUID(), null, FXKind.censor) { it.copy(faces = true) })
    }

    @Test fun aFingerTakesTheNearestCornerOrTheInside() {
        val box = listOf(Offset(100f, 100f), Offset(200f, 100f), Offset(200f, 200f), Offset(100f, 200f))
        assertEquals(1, FrameTools.corner(box, Offset(190f, 110f), 23f))
        assertNull(FrameTools.corner(box, Offset(150f, 150f), 23f))
        assertTrue(FrameTools.holds(box, Offset(150f, 150f)))
        assertFalse(FrameTools.holds(box, Offset(250f, 150f)))
        // mirrored (the corners go round the other way)
        assertTrue(FrameTools.holds(box.reversed(), Offset(150f, 150f)))
    }
}
