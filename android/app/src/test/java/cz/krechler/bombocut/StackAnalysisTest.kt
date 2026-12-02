package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.StackMath
import cz.krechler.bombocut.editor.editedAspect
import cz.krechler.bombocut.editor.editedAutoZoom
import cz.krechler.bombocut.editor.editedMask
import cz.krechler.bombocut.editor.editedStabilization
import cz.krechler.bombocut.editor.editedTracking
import cz.krechler.bombocut.editor.removeStabilization
import cz.krechler.bombocut.editor.selectedStack
import cz.krechler.bombocut.editor.setAutoZoom
import cz.krechler.bombocut.editor.setClipMask
import cz.krechler.bombocut.editor.setFollow
import cz.krechler.bombocut.editor.selectedSpan
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.engine.ClipPlacement
import cz.krechler.bombocut.engine.SubjectMasks
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.FollowMode
import cz.krechler.bombocut.model.PathSample
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.Stabilization
import cz.krechler.bombocut.model.SubjectMask
import cz.krechler.bombocut.model.TrackSample
import cz.krechler.bombocut.model.Tracking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Mask, Stabilize, AutoZoom and Track on a whole Stack (iOS stackMask, analyzeStackStabilization, runStackTracking). */
class StackAnalysisTest {
    private fun model(): EditorModel {
        val clips = (1..3).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0, aspect = 16.0 / 9) }
        return EditorModel(Project(name = "t", clips = clips), null).also { it.stackClips(setOf(clips[0].id, clips[1].id)) }
    }

    @Test fun panelsWorkOnTheStack() {
        val m = model()
        assertNotNull(m.selectedStack)
        assertEquals(m.project.canvas.aspect, m.editedAspect, 1e-9)
        assertEquals(0.0 to 4.0, m.selectedSpan)
        m.setClipMask(SubjectMask.Kind.person)
        assertEquals(SubjectMask.Kind.person, m.project.stacks[0].mask?.kind)
        assertEquals(m.project.stacks[0].mask, m.editedMask)
        assertTrue(m.project.clips.all { it.mask == null })
        // the Stack's mask is found shot by shot
        val missing = SubjectMasks.missing(m.project).map { it.file }
        assertEquals(listOf("1.mp4", "2.mp4"), missing)
        m.setAutoZoom(AutoZoom())
        assertEquals(AutoZoom(), m.editedAutoZoom)
        assertNull(m.project.clips[0].autoZoom)
        m.mutate { p -> p.copy(stacks = p.stacks.map { it.copy(stabilization = Stabilization(path = listOf(PathSample(0.0, 0.0, 0.0))),
                                                                  tracking = Tracking(listOf(TrackSample(0.0, 0.5, 0.5, 0.1, 0.1)))) }) }
        assertNotNull(m.editedStabilization)
        m.setFollow(FollowMode.inPlace)
        assertEquals(FollowMode.inPlace, m.editedTracking?.mode)
        m.removeStabilization()
        assertNull(m.project.stacks[0].stabilization)
    }

    @Test fun shotPathsGoOntoTheCanvasAndJoin() {
        // a 16:9 clip filling a 9:16 canvas: its height fits, its width is 16/9 / (9/16) of the canvas
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 2.0, aspect = 16.0 / 9, fill = true)
        val path = listOf(PathSample(0.0, 0.1, 0.2, 0.01, 0.0), PathSample(1.0, 0.2, 0.3, 0.02, 0.05))
        val out = StackMath.pathOnCanvas(c, 3.0, 1.0, path, 9.0 / 16, PathSample(0.0, 1.0, 1.0, 0.0, 0.0))
        assertEquals(2.0, out[0].t, 1e-9)
        assertEquals(3.0, out[1].t, 1e-9)
        // the shot starts where the one before ended
        assertEquals(1.0, out[0].x, 1e-9)
        assertEquals(1.0, out[0].y, 1e-9)
        val kx = (16.0 / 9) / (9.0 / 16)
        assertEquals(1.0 + 0.1 * kx, out[1].x, 1e-6)
        assertEquals(1.1, out[1].y, 1e-6)
        assertEquals(0.01, out[1].a, 1e-9)
        assertEquals(0.05, out[1].z, 1e-9)
    }

    @Test fun pickedSpotGoesBackThroughTheStackPlacement() {
        val st = cz.krechler.bombocut.model.ClipStack(transform = cz.krechler.bombocut.model.ClipTransform(x = 0.25))
        val (x, y) = StackMath.canvasToStack(st, 0.0, 0.75, 0.5, 900, 1600)!!
        assertEquals(0.5, x, 1e-6)
        assertEquals(0.5, y, 1e-6)
    }

    @Test fun followedBoxLandsOnTheCanvas() {
        // the same shape as the canvas, fitted: source fractions are canvas fractions
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 2.0, aspect = 9.0 / 16)
        val s = StackMath.samplesOnCanvas(c, 2.0, 1.0, listOf(TrackSample(0.5, 0.3, 0.6, 0.2, 0.1)), 9.0 / 16)
        assertEquals(1.5, s[0].t, 1e-9)
        assertEquals(0.3, s[0].x, 1e-6)
        assertEquals(0.6, s[0].y, 1e-6)
        assertEquals(0.2, s[0].w, 1e-6)
        assertEquals(0.1, s[0].h, 1e-6)
    }

    @Test fun stackStabilizeAndAutoZoomMoveThePicture() {
        val id = FloatArray(9).also { it[0] = 1f; it[4] = 1f; it[8] = 1f }
        val path = (0..30).map { PathSample(it / 30.0, if (it % 2 == 0) 0.02 else -0.02, 0.0) }
        val st = cz.krechler.bombocut.model.ClipStack(stabilization = Stabilization(path = path))
        val curve = st.stabilization!!.curve(9.0 / 16)
        val v = ClipPlacement.stackOn(id, st, 0.5, 1.0, false, curve, null, 900, 1600)
        // the zoom that hides the edges
        assertTrue(v[0] > 1f)
        val z = cz.krechler.bombocut.model.ClipStack(autoZoom = AutoZoom(start = AutoZoom.Framing(1.0, 0.0, 0.0), end = AutoZoom.Framing(2.0, 0.0, 0.0)))
        val end = ClipPlacement.stackOn(id, z, 1.0, 1.0, false, null, null, 900, 1600)
        val start = ClipPlacement.stackOn(id, z, 0.0, 1.0, false, null, null, 900, 1600)
        assertEquals(1f, start[0], 1e-4f)
        assertEquals(2f, end[0], 1e-3f)
    }
}
