package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.LaneDrag
import cz.krechler.bombocut.editor.applyPreciseTrim
import cz.krechler.bombocut.editor.cancelPreciseTrim
import cz.krechler.bombocut.editor.canRoll
import cz.krechler.bombocut.editor.cueToText
import cz.krechler.bombocut.editor.dragAudio
import cz.krechler.bombocut.editor.dragCue
import cz.krechler.bombocut.editor.dragOverlay
import cz.krechler.bombocut.editor.laneTrimBegan
import cz.krechler.bombocut.editor.laneTrimEnded
import cz.krechler.bombocut.editor.moveOverlayRow
import cz.krechler.bombocut.editor.openPreciseTrim
import cz.krechler.bombocut.editor.previewPreciseTrim
import cz.krechler.bombocut.editor.rollBegan
import cz.krechler.bombocut.editor.rollChanged
import cz.krechler.bombocut.editor.rollEnded
import cz.krechler.bombocut.editor.trimCancelled
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKey
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SpeedPoint
import cz.krechler.bombocut.model.moveOverlay
import cz.krechler.bombocut.model.trimLengthRange
import cz.krechler.bombocut.model.trimmedTo
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Moving and trimming on the timeline: layers (iOS overlayTiming), sounds, caption lines, the roll and the typed length
 *  (iOS Tests/PreciseTrimTests.swift). */
class LaneTimingTest {
    private fun clip(len: Double = 10.0, a: Double = 0.0, b: Double = len) = Clip(mediaFile = "c.mp4", sourceDuration = len, inPoint = a, outPoint = b)
    private fun video(start: Double, length: Double, inPoint: Double, source: Double = 10.0, speed: Double = 1.0) =
        Overlay(kind = OverlayKind.Video("v.mp4", source, inPoint), start = start, duration = length, speed = speed)
    private fun model(o: Overlay) = EditorModel(Project(name = "t", clips = listOf(clip(20.0)), overlays = listOf(o)).normalizeOverlays(), null)
    private val EditorModel.layer get() = project.overlays[0]
    private val Overlay.inPoint get() = (kind as OverlayKind.Video).inPoint
    private fun EditorModel.trimLayer(mode: LaneDrag, dt: Double) {
        laneTrimBegan(layer.id, mode == LaneDrag.head); dragOverlay(layer.id, mode, dt); laneTrimEnded()
    }

    // M-06: a video layer's ends

    @Test fun aHeadTrimMovesTheInPointAlong() {
        val m = model(video(4.0, 3.0, 2.0))
        val shownAt5 = m.layer.sourceTime(5.0)
        m.trimLayer(LaneDrag.head, 0.5)
        assertEquals(4.5, m.layer.start, 1e-9); assertEquals(7.0, m.layer.end, 1e-9)
        assertEquals(2.5, m.layer.inPoint, 1e-9)
        // every frame stays on the moment it was on
        assertEquals(shownAt5, m.layer.sourceTime(5.0), 1e-9)
        assertEquals(4.5, m.currentTime, 1e-9)
    }

    @Test fun aHeadReachesBackOnlyAsFarAsItsFootage() {
        val m = model(video(4.0, 3.0, 1.0, speed = 2.0))
        m.trimLayer(LaneDrag.head, -3.0)
        // one second of footage before it, at double speed half a second
        assertEquals(3.5, m.layer.start, 1e-9); assertEquals(0.0, m.layer.inPoint, 1e-9); assertEquals(7.0, m.layer.end, 1e-9)
    }

    @Test fun aTailStopsAtTheEndOfItsFootage() {
        val m = model(video(4.0, 3.0, 2.0, source = 6.0))
        m.trimLayer(LaneDrag.tail, 5.0)
        assertEquals(4.0, m.layer.duration, 1e-9)
        assertEquals(2.0, m.layer.inPoint, 1e-9)
        assertEquals(8.0 - 0.001, m.currentTime, 1e-9)
    }

    @Test fun aCurvedLayerKeepsItsFrames() {
        val o = video(4.0, 3.0, 2.0).copy(speedCurve = listOf(SpeedPoint(0.0, 0.5), SpeedPoint(1.0, 2.0)), curveIn = 0.0, curveSpan = 10.0)
        val m = model(o)
        val shown = m.layer.sourceTime(6.0)
        m.trimLayer(LaneDrag.head, 0.5)
        assertEquals(4.5, m.layer.start, 1e-6)
        assertEquals(shown, m.layer.sourceTime(6.0), 1e-3)
    }

    @Test fun keyframesStayOnTheirMomentsWhenTheHeadIsTrimmed() {
        val o = Overlay(kind = OverlayKind.Text("a"), start = 4.0, duration = 3.0, keys = listOf(OverlayKey(t = 1.0, transform = ClipTransform(), opacity = 1.0)))
        val m = model(o)
        m.trimLayer(LaneDrag.head, 0.5)
        assertEquals(0.5, m.layer.keys[0].t, 1e-9)
        m.laneDragBegan(); m.dragOverlay(m.layer.id, LaneDrag.move, 1.0); m.laneDragEnded()
        assertEquals(0.5, m.layer.keys[0].t, 1e-9)   // moved: they go along
    }

    @Test fun oneDragIsOneUndoStep() {
        val m = model(video(4.0, 3.0, 2.0))
        val before = m.project
        m.laneTrimBegan(m.layer.id, true)
        for (k in 1..10) m.dragOverlay(m.layer.id, LaneDrag.head, k * 0.1)
        m.laneTrimEnded()
        m.undo()
        assertEquals(before.overlays, m.project.overlays)
        assertFalse(m.canUndo)
    }

    // Sounds

    @Test fun aSoundsHeadTrimsIntoItsFile() {
        val a = AudioItem(file = "s", name = "s", sourceDuration = 20.0, inPoint = 1.0, start = 5.0, duration = 4.0, speed = 2.0)
        val m = EditorModel(Project(name = "t", clips = listOf(clip(20.0)), audio = listOf(a)), null)
        m.laneDragBegan(); m.dragAudio(a.id, LaneDrag.head, -2.0); m.laneDragEnded()
        assertEquals(4.5, m.project.audio[0].start, 1e-9)
        assertEquals(0.0, m.project.audio[0].inPoint, 1e-9)
        assertEquals(4.5, m.project.audio[0].duration, 1e-9)
        m.laneDragBegan(); m.dragAudio(a.id, LaneDrag.tail, 50.0); m.laneDragEnded()
        assertEquals(10.0, m.project.audio[0].duration, 1e-9)
    }

    // Rows

    @Test fun aLayerMovesToAnotherRow() {
        fun t(n: String, s: Double) = Overlay(kind = OverlayKind.Text(n), start = s, duration = 2.0)
        val a = t("a", 0.0).copy(track = 0); val b = t("b", 0.0).copy(track = 1); val c = t("c", 5.0).copy(track = 2)
        val p = Project(name = "r", clips = listOf(clip(20.0)), overlays = listOf(a, b, c)).normalizeOverlays()
        fun rows(q: Project) = q.overlayRows().map { r -> r.map { it.title } }
        assertEquals(listOf(listOf("a"), listOf("b"), listOf("c")), rows(p))
        // free there: it takes the row, its old one closes up
        assertEquals(listOf(listOf("a", "c"), listOf("b")), rows(p.moveOverlay(c.id, 0)))
        // busy: past the one it was dragged over
        assertEquals(listOf(listOf("b"), listOf("a"), listOf("c")), rows(p.moveOverlay(a.id, 1)))
        assertEquals(listOf(listOf("c"), listOf("a"), listOf("b")), rows(p.moveOverlay(c.id, -1)))
        assertEquals(listOf(listOf("b"), listOf("c"), listOf("a")), rows(p.moveOverlay(a.id, 9)))
        val m = EditorModel(p, null)
        m.moveOverlayRow(c.id, 0)
        assertEquals(c.id, m.selectedOverlayID); assertTrue(m.canUndo)
    }

    // Caption lines

    private fun captions(): EditorModel {
        fun cue(a: Double, b: Double, vararg w: String) = CaptionCue(start = a, end = b, text = w.joinToString(" "),
            words = w.mapIndexed { i, x -> CaptionWord(x, a + (b - a) * i / w.size, a + (b - a) * (i + 1) / w.size) })
        val cues = listOf(cue(1.0, 2.0, "one"), cue(3.0, 5.0, "two", "three"), cue(7.0, 8.0, "four"))
        val caps = Captions("en", cues.flatMap { it.words }, cues, CaptionStyle())
        return EditorModel(Project(name = "c", clips = listOf(clip(10.0)), captionTracks = listOf(caps)), null)
    }

    @Test fun aCaptionLineStaysBetweenItsNeighbours() {
        val m = captions()
        fun cue() = m.project.captionTracks[0].cues[1]
        val id = cue().id
        m.laneDragBegan(); m.dragCue(0, id, LaneDrag.move, 0.5); m.laneDragEnded()
        assertEquals(3.5, cue().start, 1e-9); assertEquals(5.5, cue().end, 1e-9)
        assertEquals(4.5, cue().words[1].start, 1e-9)
        m.laneDragBegan(); m.dragCue(0, id, LaneDrag.move, 9.0); m.laneDragEnded()
        assertEquals(6.98, cue().end, 1e-9); assertEquals(4.98, cue().start, 1e-9)
        m.laneDragBegan(); m.dragCue(0, id, LaneDrag.head, -9.0); m.laneDragEnded()
        assertEquals(2.02, cue().start, 1e-9); assertEquals(6.98, cue().end, 1e-9)
        assertEquals((2.02 + 6.98) / 2, cue().words[1].start, 1e-9)
        m.laneDragBegan(); m.dragCue(0, id, LaneDrag.tail, -9.0); m.laneDragEnded()
        assertEquals(0.2, cue().end - cue().start, 1e-9)
    }

    @Test fun aCaptionLinePulledUpBecomesAText() {
        val m = captions()
        val id = m.project.captionTracks[0].cues[1].id
        m.cueToText(0, id, 3.01)
        val o = m.project.overlays.single()
        assertEquals(OverlayKind.Text("two three"), o.kind)
        assertEquals(3.0, o.start, 1e-9); assertEquals(2.0, o.duration, 1e-9)
        assertEquals(true, m.project.captionTracks[0].cues[1].disabled)
        assertEquals(o.id, m.selectedOverlayID)
        m.undo()
        assertTrue(m.project.overlays.isEmpty()); assertNull(m.project.captionTracks[0].cues[1].disabled)
    }

    // Trim

    private fun three() = EditorModel(Project(name = "t", clips = listOf(clip(10.0, 1.0, 4.0), clip(10.0, 2.0, 6.0), clip(10.0, 0.0, 3.0))), null)

    @Test fun aTrimEndsWithThePlayheadOnTheEdge() {
        val m = three(); val id = m.project.clips[1].id
        m.trimBegan(id, true); m.trimChanged(id, true, 1.0)
        assertEquals(4.0, m.trim!!.startDuration, 1e-9)
        assertEquals(-1.0, m.trimView!!.delta, 1e-9)
        assertEquals(3.0, m.trimView!!.right!!.time, 1e-9)
        m.trimEnded()
        assertEquals(3.0, m.currentTime, 1e-9)
        assertNull(m.trim); assertNull(m.trimView)
        m.trimBegan(id, false); m.trimChanged(id, false, 20.0)
        assertTrue(m.trim!!.atLimit)
        m.trimEnded()
        assertEquals(3.0 + 7.0 - 0.001, m.currentTime, 1e-9)
    }

    @Test fun bothEdgesSnapToThePlayhead() {
        val m = three(); val id = m.project.clips[1].id
        m.currentTime = 3.5
        m.trimBegan(id, true); m.trimChanged(id, true, 0.45, 0.1)
        assertEquals(2.5, m.project.clips[1].inPoint, 1e-9)
        assertEquals(3.5, m.snapTime!!, 1e-9)
        m.trimEnded()
        assertNull(m.snapTime)
    }

    // Roll

    @Test fun aRollSlidesTheCut() {
        val m = three(); val (a, b, _) = m.project.clips
        assertFalse(m.canRoll(a.id, true)); assertTrue(m.canRoll(a.id, false))
        val total = m.duration
        m.trimBegan(b.id, true); m.trimChanged(b.id, true, 0.01); m.trimCancelled()
        assertTrue(m.rollBegan(b.id, true))
        m.rollChanged(1.0)
        assertEquals(5.0, m.project.clips[0].outPoint, 1e-9); assertEquals(3.0, m.project.clips[1].inPoint, 1e-9)
        assertEquals(total, m.duration, 1e-9)
        // the right clip has two seconds before its start: no further left than that
        m.rollChanged(-5.0)
        assertTrue(m.roll!!.atLimit)
        assertEquals(-2.0, m.roll!!.delta, 1e-9)
        assertEquals(0.0, m.project.clips[1].inPoint, 1e-9)
        m.rollEnded()
        assertEquals(1.0, m.currentTime, 1e-9)
        m.undo()
        assertEquals(4.0, m.project.clips[0].outPoint, 1e-9)
    }

    @Test fun aRollFollowsEachClipsSpeed() {
        val m = EditorModel(Project(name = "t", clips = listOf(clip(10.0, 0.0, 4.0).copy(speed = 2.0), clip(10.0, 2.0, 6.0).copy(speed = 0.5))), null)
        m.rollBegan(m.project.clips[0].id, false)
        m.rollChanged(1.0)
        assertEquals(6.0, m.project.clips[0].outPoint, 1e-9); assertEquals(2.5, m.project.clips[1].inPoint, 1e-9)
    }

    // The typed length

    @Test fun theTypedLengthTrimsTheHeldSide() {
        val c = clip(10.0, 1.0, 5.0)
        assertEquals(3.0, c.trimmedTo(3.0, false).duration, 1e-5); assertEquals(1.0, c.trimmedTo(3.0, false).inPoint, 0.0)
        assertEquals(3.0, c.trimmedTo(3.0, true).duration, 1e-5); assertEquals(5.0, c.trimmedTo(3.0, true).outPoint, 0.0)
        val r = c.trimLengthRange(false)
        assertEquals(0.1, r.start, 1e-9); assertEquals(9.0, r.endInclusive, 1e-9)
        assertEquals(5.0, c.trimLengthRange(true).endInclusive, 1e-9)
        val curved = c.copy(speedCurve = listOf(SpeedPoint(0.0, 0.5), SpeedPoint(1.0, 3.0)))
        assertEquals(1.5, curved.trimmedTo(1.5, false).duration, 1e-3)
        assertEquals(1.5, curved.copy(curveSticks = true).trimmedTo(1.5, true).duration, 1e-3)
    }

    @Test fun thePopupTakesTheTrimOver() {
        val m = three(); val id = m.project.clips[1].id; val before = m.project
        m.trimBegan(id, false); m.trimChanged(id, false, 0.5)
        m.openPreciseTrim()
        val p = m.preciseTrim!!
        assertEquals(4.0, p.startLength, 1e-9); assertEquals(4.5, p.length, 1e-9); assertEquals(8.0, p.maxLength, 1e-9)
        // the held edge does nothing more
        m.trimChanged(id, false, 2.0); m.trimEnded()
        assertNotNull(m.preciseTrim)
        m.previewPreciseTrim(2.25)
        assertEquals(2.25, m.project.clips[1].duration, 1e-5)
        assertFalse(m.canUndo)
        m.applyPreciseTrim(2.0)
        assertEquals(2.0, m.project.clips[1].duration, 1e-5)
        m.undo()
        assertEquals(before.clips, m.project.clips)
        m.trimBegan(id, false); m.openPreciseTrim(); m.previewPreciseTrim(1.0); m.cancelPreciseTrim()
        assertEquals(before.clips, m.project.clips); assertNull(m.preciseTrim); assertFalse(m.canUndo)
    }

    @Test fun aLayersLengthCanBeTypedToo() {
        val m = model(video(4.0, 3.0, 1.0)); val id = m.layer.id
        m.laneTrimBegan(id, true); m.openPreciseTrim()
        val p = m.preciseTrim!!
        assertTrue(p.layer); assertEquals(4.0, p.maxLength, 1e-9)   // one second of footage before it
        m.dragOverlay(id, LaneDrag.head, -1.0); m.laneTrimEnded()
        assertEquals(4.0, m.layer.start, 1e-9)
        m.applyPreciseTrim(2.0)
        assertEquals(5.0, m.layer.start, 1e-9); assertEquals(7.0, m.layer.end, 1e-9); assertEquals(2.0, m.layer.inPoint, 1e-9)
        assertEquals(5.0, m.currentTime, 1e-9)
        m.undo()
        assertEquals(4.0, m.layer.start, 1e-9)
    }
}
