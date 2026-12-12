package cz.krechler.bombocut

import cz.krechler.bombocut.editor.*
import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Copy as overlay (iOS Tests/CopyAsOverlayTests.swift): the button and the swipe up do the same. The clip stays where it
 *  is (in its Stack too), a muted copy lands in the layers, one undo step. */
class CopyAsOverlayTest {
    private fun clip(n: Int) = Clip(mediaFile = "$n.mp4", sourceDuration = 4.0, aspect = 1.0)

    /** The second clip trimmed, at 2x and in an open Stack with the third; a text over the last one. */
    private fun model(n: Int = 4): EditorModel {
        val c = (0 until n).map(::clip).toMutableList()
        var p = Project(name = "t")
        if (n > 2) {
            c[1] = c[1].copy(inPoint = 1.0, outPoint = 3.0, speed = 2.0)
            p = p.copy(clips = c, stacks = listOf(ClipStack(clipIDs = listOf(c[1].id, c[2].id), open = true)))
            p = p.copy(overlays = listOf(Overlay(kind = OverlayKind.Text("Hi"), start = p.clipStarts[n - 1] + 0.5, duration = 1.0)))
        } else p = p.copy(clips = c)
        return EditorModel(p.normalizeOverlays().cleanStacks(), null).also { it.selectedClipID = c[if (n > 2) 1 else 0].id }
    }

    private fun onlyAdded(m: EditorModel, before: Project) {
        assertEquals(before.clips, m.project.clips); assertEquals(before.stacks, m.project.stacks)
        assertEquals(before.overlays.size + 1, m.project.overlays.size)
        for (o in before.overlays) m.project.overlays.first { it.id == o.id }.let { assertEquals(o.start, it.start, 0.0); assertEquals(o.duration, it.duration, 0.0) }
    }

    private fun copyOf(o: Overlay, c: Clip, start: Double) {
        val v = o.kind as OverlayKind.Video
        assertEquals(c.mediaFile, v.file); assertEquals(c.inPoint, v.inPoint, 1e-9)
        assertEquals(c.duration, o.duration, 1e-9); assertEquals(c.speed, o.speed, 1e-9)
        assertEquals(start, o.start, 1e-9); assertEquals(0.0, o.volume, 0.0)
    }

    @Test fun theButtonCopiesTheClipRightAboveIt() {
        val m = model(); val before = m.project
        m.copyClipAsOverlay()
        onlyAdded(m, before)
        copyOf(m.selectedOverlay!!, before.clips[1], before.clipStarts[1])
        assertNull(m.selectedClipID)
        m.undo()
        assertEquals(before.overlays, m.project.overlays); assertEquals(before.clips, m.project.clips); assertFalse(m.canUndo)
    }

    @Test fun theSwipeFollowsTheFingerAndIsOneUndoStep() {
        val m = model(); val before = m.project
        assertTrue(m.liftBegin(before.clips[1].id))
        onlyAdded(m, before)
        assertFalse(m.liftBegin(before.clips[1].id))
        m.liftMove(3.0); m.liftMove(1.5)
        onlyAdded(m, before)
        val id = m.clipLift!!.overlay.id
        m.liftEnd(keep = true)
        assertNull(m.clipLift); assertEquals(id, m.selectedOverlayID)
        copyOf(m.selectedOverlay!!, before.clips[1], before.clipStarts[1] + 1.5)
        m.undo()
        assertEquals(before.overlays, m.project.overlays); assertFalse(m.canUndo)
        // it sticks to an edge within reach
        m.liftBegin(before.clips[1].id); m.liftMove(before.clipStarts[2] - before.clipStarts[1] + 0.05, reach = 0.1)
        assertEquals(before.clipStarts[2], m.project.overlays.first { it.id == m.clipLift!!.overlay.id }.start, 1e-9)
    }

    @Test fun backDownLeavesNothing() {
        val m = model(); val before = m.project
        m.liftBegin(before.clips[1].id); m.liftMove(2.0); m.liftEnd(keep = false)
        assertEquals(before, m.project); assertFalse(m.canUndo); assertEquals(before.clips[1].id, m.selectedClipID)
        // how far the finger has to go: up a little, and nearly back
        assertEquals(LiftStep.none, LiftStep.of(false, -17f)); assertEquals(LiftStep.begin, LiftStep.of(false, -19f))
        assertEquals(LiftStep.none, LiftStep.of(true, -10f)); assertEquals(LiftStep.drop, LiftStep.of(true, -5f))
    }

    @Test fun worksWithTheOnlyClipAndNotWhenLocked() {
        val m = model(1); val before = m.project
        assertTrue(m.liftBegin(before.clips[0].id)); m.liftEnd(keep = true)
        onlyAdded(m, before)
        val l = model(1); l.locked = true
        assertFalse(l.liftBegin(l.project.clips[0].id)); l.copyClipAsOverlay()
        assertTrue(l.project.overlays.isEmpty())
    }

    @Test fun copyThenDeleteMovesTheClip() {
        val m = model(); val c = m.project.clips[1]
        m.copyClipAsOverlay()
        val id = m.selectedOverlayID
        m.selectedClipID = c.id; m.deleteSelected()
        assertTrue(m.project.clips.none { it.id == c.id })
        assertNotNull(m.project.overlays.firstOrNull { it.id == id })
    }

    @Test fun theCopySitsWhereTheClipIsAndBringsItsLook() {
        val r = CropRect(left = 0.2)
        val c = clip(0).copy(fill = true, transform = ClipTransform(x = 0.1, scale = 1.5), fx = ClipFX.factory(FXKind.mosaic), crop = r, filter = LookFilter("bw"),
                             mask = SubjectMask(blur = 0.5), autoZoom = AutoZoom(), speedCurve = listOf(SpeedPoint(0.0, 1.0), SpeedPoint(1.0, 2.0)))
        val p = Project(name = "t", canvas = Canvas(9.0, 16.0), clips = listOf(c))
        val o = p.overlayCopy(c, 0.0)!!
        assertEquals(c.fx, o.fx); assertEquals(r, o.crop); assertEquals(c.filter, o.filter); assertEquals(0.0, o.mask!!.blur, 0.0)
        assertTrue(o.isCurved); assertEquals(c.duration, o.duration, 1e-9)
        // as big on the canvas as the filled clip
        assertEquals(c.baseFraction(9.0 / 16).first * 1.5, o.baseFraction(9.0 / 16).first * o.transform.scale, 1e-9)
        // its AutoZoom plays on the layer too
        val plain = p.copy(overlays = listOf(o.copy(autoZoom = null))); val zoomed = p.copy(overlays = listOf(o))
        val end = o.duration - 0.001
        assertEquals(AutoZoom().apply(o.transform, end / o.duration).scale, zoomed.shownPose(o, end).first.scale, 1e-9)
        assertEquals(o.transform.scale, plain.shownPose(plain.overlays[0], end).first.scale, 1e-9)
        assertTrue(CompositionBuilder.layerPose(o, end, 9.0 / 16, zoomed).scale > 0)
        // keyframes land at the same moments
        val k = clip(1).copy(speed = 2.0, keyframes = listOf(Keyframe(t = 1.0, look = Look(), crop = r), Keyframe(t = 3.0, look = Look(opacity = 0.5))))
        val ko = p.overlayCopy(k, 0.0)!!
        assertEquals(listOf(0.5, 1.5), ko.keys.map { it.t }); assertEquals(r, ko.keys[0].crop); assertEquals(0.5, ko.keys[1].opacity, 0.0)
    }
}
