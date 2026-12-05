package cz.krechler.bombocut

import cz.krechler.bombocut.engine.ClipPlacement
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.PathSample
import cz.krechler.bombocut.model.Stabilization
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS 21: a video layer's stabilization reframes its own picture (before crop and mask), not its place on the canvas. */
class LayerReframeTest {
    @Test fun stabilizationReframesTheLayersOwnPicture() {
        val path = (0..30).map { PathSample(it / 30.0, if (it % 2 == 0) 0.02 else -0.02, 0.0) }
        val o = Overlay(kind = OverlayKind.Video("v.mp4", 1.0, 0.0), start = 0.0, duration = 1.0, aspect = 16.0 / 9,
                        stabilization = Stabilization(path = path))
        val curve = o.stabilization!!.curve(16.0 / 9)!!
        val v = ClipPlacement.layerReframeValues(o, 0.5, 16.0 / 9, curve, null)
        assertArrayEquals(ClipPlacement.stabValues(curve.pose(o.sourceTime(0.5)), 16.0 / 9), v, 1e-6f)
        assertTrue(v[0] > 1f)   // the zoom that hides the edges
        // a picture layer or a video without motion: nothing to reframe
        assertNull(ClipPlacement.layerReframe(o.copy(stabilization = null)))
        assertNull(ClipPlacement.layerReframe(o.copy(kind = OverlayKind.Image("p.png"))))
    }
}
