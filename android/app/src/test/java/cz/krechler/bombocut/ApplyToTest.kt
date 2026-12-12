package cz.krechler.bombocut

import cz.krechler.bombocut.editor.*
import cz.krechler.bombocut.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** "Apply to" (iOS Tests/ApplyToTests.swift): the targets hold exactly the source's value, the edge values included,
 *  the outcome (the toast) counts only what really changed, and nothing changed means no undo step. */
class ApplyToTest {
    private fun clips(n: Int) = (0 until n).map { Clip(mediaFile = "$it.mp4", sourceDuration = 4.0) }
    private fun model(p: Project) = EditorModel(p, null)

    @Test fun fullMuteGoesToAllClips() {
        val c = clips(3)
        val m = model(Project(name = "t", clips = listOf(c[0].copy(volume = Gain.max), c[1].copy(volume = 0.0), c[2].copy(volume = 0.5))))
        m.selectedClipID = c[1].id
        assertEquals(ApplyOutcome(2, 2), m.applyToAll(ApplyKind.volume))
        assertTrue(m.project.clips.all { it.volume == 0.0 })
        assertTrue(m.toastNote!!.text.contains("2"))
        m.undo()
        assertEquals(listOf(Gain.max, 0.0, 0.5), m.project.clips.map { it.volume })
    }

    @Test fun nothingToChangeSaysSoAndMakesNoUndoStep() {
        val m = model(Project(name = "t", clips = clips(3).map { it.copy(volume = 0.0) }))
        m.selectedClipID = m.project.clips[0].id
        assertEquals(ApplyOutcome(0, 2), m.applyToAll(ApplyKind.volume))
        assertFalse(m.canUndo)
        // ✓ with nothing tapped: nothing happens, no message
        val before = m.toastNote
        m.applyPick = m.clipPick(ApplyKind.volume); m.finishApplyPick()
        assertEquals(before, m.toastNote)
    }

    @Test fun noFilterTakesTheOthersOff() {
        val c = clips(3)
        val m = model(Project(name = "t", clips = listOf(c[0], c[1].copy(filter = LookFilter("bw")), c[2].copy(filter = LookFilter("bwPunch", strength = 0.4)))))
        m.selectedClipID = c[0].id
        assertTrue(m.othersHaveFilter)
        assertEquals(2, m.applyToAll(ApplyKind.filter)?.changed)
        assertTrue(m.project.clips.all { it.filter == null })
        assertFalse(m.othersHaveFilter)
    }

    @Test fun onlyWhatTakesItCountsAndCanBePicked() {
        val c = clips(2)
        val a = Overlay(kind = OverlayKind.Image("a.png")); val b = Overlay(kind = OverlayKind.Image("b.png"), filter = LookFilter("bw"))
        val t = Overlay(kind = OverlayKind.Text("Hi"))
        val m = model(Project(name = "t", clips = listOf(c[0].copy(speed = 2.0), c[1], c[1].copy(id = java.util.UUID.randomUUID(), still = true)), overlays = listOf(a, b, t)))
        m.selectOverlay(a.id)
        assertEquals(ApplyOutcome(1, 1), m.applyToAll(ApplyKind.filter))
        m.startLayerPick(LayerApply.filter)
        m.selectOverlay(t.id)
        assertTrue(m.applyPick!!.picked.isEmpty())
        m.applyPick = null
        // a picture has no speed
        m.selectedOverlayID = null; m.selectedClipID = c[0].id
        assertEquals(ApplyOutcome(1, 1), m.applyToAll(ApplyKind.speed))
    }

    @Test fun aPaintedCutOutOnlyFitsItsOwnFootage() {
        val c = clips(2)
        val painted = SubjectMask(kind = SubjectMask.Kind.custom, picks = MaskPicks(0.0))
        val m = model(Project(name = "t", clips = listOf(c[0].copy(mask = painted), c[1], c[0].copy(id = java.util.UUID.randomUUID()))))
        m.selectedClipID = c[0].id
        assertEquals(ApplyOutcome(1, 1), m.applyToAll(ApplyKind.mask))
        assertNull(m.project.clips[1].mask)
    }

    @Test fun cutsArePickedNotClips() {
        val m = model(Project(name = "t", clips = clips(4)))
        m.setCutTransition(0, MotionAnim.slideLeft)
        m.startCutPick(0)
        m.tapClip(m.project.clips[3].id)      // a tap on a clip does nothing
        assertTrue(m.applyPick!!.picked.isEmpty())
        m.applyPick = m.applyPick!!.tapped(m.project.clips[3].id)
        m.finishApplyPick()
        assertEquals(listOf(null, MotionAnim.slideLeft, null, MotionAnim.slideLeft), m.project.clips.map { it.cut?.kind })
        assertEquals(1, m.applyCutToAll(0)?.changed)
    }

    @Test fun soundFadesOfZeroGoAcross() {
        val s = (0 until 3).map { AudioItem(file = "$it.m4a", name = "$it", sourceDuration = 5.0, start = 0.0, duration = 2.0, fadeIn = 1.0, fadeOut = 1.0) }
        val m = model(Project(name = "t", clips = clips(1), audio = listOf(s[0].copy(fadeIn = null, fadeOut = 0.0), s[1], s[2])))
        m.selectedAudioID = s[0].id
        assertEquals(2, m.applySoundAll(SoundApply.fade)?.changed)
        assertTrue(m.project.audio.all { it.fadeIn == null && it.fadeOut == 0.0 })
    }
}
