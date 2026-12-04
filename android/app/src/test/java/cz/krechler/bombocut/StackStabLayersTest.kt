package cz.krechler.bombocut

import cz.krechler.bombocut.engine.ClipPlacement
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.PathSample
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.StabPose
import cz.krechler.bombocut.model.StackLayers
import cz.krechler.bombocut.model.Stabilization
import cz.krechler.bombocut.model.drawnPose
import cz.krechler.bombocut.model.stackPlacement
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test

/** A stabilized Stack moves its layers and its crop with its picture (iOS draws the layers on the Stack's picture
 *  and then stabilizes and places that). */
class StackStabLayersTest {
    @Test fun stabAsPlacementIsTheSameMoveAsOnTheClips() {
        val p = StabPose(x = 0.03, y = -0.02, a = 0.05, z = 0.04, crop = 1.1)
        for ((w, h) in listOf(900 to 1600, 1600 to 900)) {
            val a = ClipPlacement.values(StackLayers.stab(p), w, h)
            val b = ClipPlacement.stabValues(p, w.toDouble() / h)
            assertArrayEquals(b, a, 1e-5f)
        }
    }

    @Test fun layersShakeOutWithTheStack() {
        val c1 = Clip(mediaFile = "a.mp4", sourceDuration = 1.0); val c2 = Clip(mediaFile = "b.mp4", sourceDuration = 1.0)
        val text = Overlay(kind = OverlayKind.Text("hi"), start = 0.0, duration = 2.0)
        val path = (0..30).map { PathSample(it / 15.0, if (it % 2 == 0) 0.02 else -0.02, 0.0) }
        val still = ClipStack(clipIDs = listOf(c1.id, c2.id), layerIDs = listOf(text.id))
        val stab = still.copy(stabilization = Stabilization(path = path))
        val plain = Project(name = "t", clips = listOf(c1, c2), overlays = listOf(text), stacks = listOf(still))
        val shaky = plain.copy(stacks = listOf(stab))
        assertEquals(ClipTransform(), plain.stackPlacement(still, 0.5)!!.first)
        val (moved, _) = shaky.stackPlacement(stab, 0.5)!!
        // the zoom that hides the edges, and the shift of that moment
        assertEquals(true, moved.scale > 1.0)
        val pose = stab.stabilization!!.curve(shaky.canvas.aspect)!!.pose(0.5)
        assertEquals(StackLayers.stab(pose), moved)
        assertNotEquals(plain.drawnPose(text, 0.5).first, shaky.drawnPose(text, 0.5).first)
        assertEquals(moved.x, shaky.drawnPose(text, 0.5).first.x, 1e-9)
    }
}
