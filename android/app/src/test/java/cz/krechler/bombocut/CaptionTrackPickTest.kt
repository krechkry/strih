package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.captionGhostLane
import cz.krechler.bombocut.editor.captionTrack
import cz.krechler.bombocut.editor.captionTrackName
import cz.krechler.bombocut.editor.captionTrackPickRange
import cz.krechler.bombocut.editor.captionTrackPickReplaces
import cz.krechler.bombocut.editor.captionsGenerateReplaces
import cz.krechler.bombocut.editor.closeClipCaptions
import cz.krechler.bombocut.editor.confirmCaptionTrackPick
import cz.krechler.bombocut.editor.openClipCaptions
import cz.krechler.bombocut.editor.startCaptionTrackPick
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Captions for this clip (iOS captionScope, CaptionTrackPick, openClipCaptions, confirmCaptionTrackPick). */
class CaptionTrackPickTest {
    private val clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 3.0), Clip(mediaFile = "b.mp4", sourceDuration = 3.0),
                               Clip(mediaFile = "c.mp4", sourceDuration = 3.0))
    private val style = CaptionTemplate.builtIns[0].style
    private fun line(t: String, a: Double, b: Double) = CaptionCue(text = t, start = a, end = b, words = emptyList())
    // track 0 (Czech) has lines on clip a only, track 1 (Czech too) on clip c only
    private val cs1 = Captions("cs", emptyList(), listOf(line("jedna", 1.0, 1.5)), style)
    private val cs2 = Captions("cs", emptyList(), listOf(line("tři", 7.0, 7.5)), style)
    private fun model() = EditorModel(Project(name = "t", clips = clips, captionTracks = listOf(cs1, cs2)), null)

    @Test fun noCaptionsYetGoesStraightToTheClipsGeneratePage() {
        val m = EditorModel(Project(name = "t", clips = clips), null)
        assertEquals("captions", m.openClipCaptions(clips[1].id))
        assertEquals(clips[1].id, m.captionScope)
        assertEquals(setOf(clips[1].id), m.captionClips)
        assertNull(m.captionTrackPick)
    }

    @Test fun aClipWithoutLinesPicksTheTrackFirst() {
        val m = model()
        assertNull(m.openClipCaptions(clips[1].id))
        val pick = m.captionTrackPick!!
        assertEquals(clips[1].id, pick.clip)
        assertEquals(0, pick.choice)
        assertEquals(3.0..6.0, m.captionTrackPickRange)
        assertFalse(m.captionTrackPickReplaces)
        assertFalse(m.captionGhostLane)
        // the second track: adds this clip's captions to it
        m.captionTrackPick = pick.copy(choice = 1)
        assertEquals("captions", m.confirmCaptionTrackPick())
        assertEquals(1, m.project.activeCaption)
        assertFalse(m.captionsNewTrack)
        // picking the track is not an edit: nothing to undo
        assertFalse(m.canUndo)
        assertEquals(clips[1].id, m.captionScope)
        assertEquals(setOf(clips[1].id), m.captionClips)
        assertFalse(m.captionsGenerateReplaces)
        // the panel closes: back to all clips
        m.closeClipCaptions()
        assertNull(m.captionScope); assertNull(m.captionClips)
    }

    @Test fun aNewTrackForOneClip() {
        val m = model()
        m.openClipCaptions(clips[1].id)
        m.captionTrackPick = m.captionTrackPick!!.copy(choice = null)
        assertTrue(m.captionGhostLane)
        assertEquals("captions", m.confirmCaptionTrackPick())
        assertTrue(m.captionsNewTrack)
        assertFalse(m.captionsGenerateReplaces)
    }

    @Test fun aClipWithLinesOpensItsTrack() {
        val m = model()
        assertEquals(1, m.captionTrack(of = clips[2].id))
        // the tabbed captions panel on the Text tab, not the generate page
        assertEquals("captions", m.openClipCaptions(clips[2].id))
        assertEquals(0, m.captionTab)
        assertFalse(m.captionsGenerator)
        assertEquals(1, m.project.activeCaption)
        assertEquals(1 to cs2.cues[0].id, m.selectedCue)
        assertEquals(clips[2].id, m.captionScope)
        // generating again for this clip replaces its lines (orange note)
        assertTrue(m.captionsGenerateReplaces)
    }

    @Test fun replacesWarnsOnTheTrackWithLines() {
        val m = model()
        m.openClipCaptions(clips[1].id)
        val ids = m.captionTrackPick!!
        // clip b has no lines anywhere, so the pick never replaces; clip a's range on track 0 would
        assertFalse(m.captionTrackPickReplaces)
        m.captionTrackPick = ids.copy(clip = clips[0].id, choice = 0)
        assertTrue(m.captionTrackPickReplaces)
        m.captionTrackPick = ids.copy(clip = clips[0].id, choice = 1)
        assertFalse(m.captionTrackPickReplaces)
    }

    @Test fun theCaptionsButtonPicksATrackToEditOrANewOne() {
        val m = model()
        m.startCaptionTrackPick()
        assertEquals(0.0..9.0, m.captionTrackPickRange)
        m.captionTrackPick = m.captionTrackPick!!.copy(choice = 1)
        assertEquals("captions", m.confirmCaptionTrackPick())
        assertFalse(m.captionsGenerator)
        assertEquals(1 to cs2.cues[0].id, m.selectedCue)
        m.startCaptionTrackPick()
        m.captionTrackPick = m.captionTrackPick!!.copy(choice = null)
        assertEquals("captions", m.confirmCaptionTrackPick())
        assertTrue(m.captionsNewTrack)
        assertTrue(m.captionsGenerator)
        assertNull(m.captionScope)
    }

    @Test fun twoTracksInOneLanguageAreNumbered() {
        val m = model()
        assertEquals("Čeština 1", m.captionTrackName(0))
        assertEquals("Čeština 2", m.captionTrackName(1))
    }
}
