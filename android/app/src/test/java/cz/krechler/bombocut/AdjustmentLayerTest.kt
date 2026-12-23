package cz.krechler.bombocut

import cz.krechler.bombocut.model.AnimPair
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Adjustment layers (iOS Tests/AdjustmentLayerTests.swift): saved and opened again, in their row, fades only. What they
 *  do to the picture is drawn on the GPU: not here. */
class AdjustmentLayerTest {
    @Test fun decodesAndHasNoPicture() {
        val o = Overlay(kind = OverlayKind.Adjustment, start = 1.0, duration = 2.0, effects = Effects(saturation = -1.0), filter = LookFilter("bw", 0.5))
        val back = BomboJson.decodeFromString(Overlay.serializer(), BomboJson.encodeToString(Overlay.serializer(), o))
        assertEquals(o, back)
        assertTrue(back.isAdjustment); assertFalse(back.isMedia); assertFalse(back.isText); assertTrue(back.takesFilter)
        assertNull(back.kind.mediaFile)
        assertEquals("Adjustment", back.title)
    }

    @Test fun fadesOnly() {
        val a = AnimPair(inAnim = MotionAnim.slideUp, outAnim = MotionAnim.none).fadesOnly
        assertEquals(MotionAnim.fade, a.inAnim); assertEquals(MotionAnim.none, a.outAnim)
        // the fade mixes the change with the untouched frame: nothing yet, on its way, all of it
        val f = AnimPair(inAnim = MotionAnim.fade, inDur = 1.0)
        assertEquals(0.0, f.pose(0.0, 4.0).opacity, 1e-6)
        assertTrue(f.pose(0.5, 4.0).opacity in 0.01..0.99)
        assertEquals(1.0, f.pose(2.0, 4.0).opacity, 1e-6)
    }

    /** Rows top to bottom: a small picture (row 0), the adjustment layer (row 1), a big picture (row 2). Drawn from the
     *  bottom row, so the layer works on the big one only. */
    @Test fun drawnBetweenTheRowsAroundIt() {
        fun pic(row: Int) = Overlay(kind = OverlayKind.Image("x.png"), start = 0.0, duration = 3.0, track = row)
        val top = pic(0); val adj = Overlay(kind = OverlayKind.Adjustment, start = 0.0, duration = 3.0, track = 1); val low = pic(2)
        assertEquals(listOf(low.id, adj.id, top.id), Project(name = "adjustment", overlays = listOf(top, adj, low)).normalizeOverlays().overlays.map { it.id })
    }
}
