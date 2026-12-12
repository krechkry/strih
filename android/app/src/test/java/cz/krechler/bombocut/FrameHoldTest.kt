package cz.krechler.bombocut

import cz.krechler.bombocut.engine.HoldMath
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.DadcamLook
import cz.krechler.bombocut.model.DadcamResolution
import cz.krechler.bombocut.model.DropShadowFX
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.FrameSteps
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** iOS 1.4 24 (Stop Motion, Slow Shutter, Drop Shadow) and 22 (Dadcam) numbers on Android. */
class FrameHoldTest {
    @Test fun stepsLikeTheIPhone() {
        val s = FrameSteps(12.0)
        assertEquals(0, s.index(0.0)); assertEquals(1, s.index(1 / 12.0)); assertEquals(11, s.index(0.999))
        assertEquals(1 / 12.0, s.held(0.1), 1e-12)
        assertEquals(30.0, FrameSteps(100.0).fps, 0.0)
        val sh = ClipFX.factory(FXKind.slowShutter).steps!!
        assertEquals(8.0, sh.fps, 0.0); assertEquals(0.75 / 8, sh.open, 1e-12)
        assertEquals(0.75 / 16, sh.held(0.01), 1e-12)
        assertEquals(listOf(0.0, 0.75 / 8), sh.shutterTimes(0.01, 2))
        assertNull(ClipFX.factory(FXKind.dropShadow).steps)
    }

    @Test fun holdShowsTheFirstFrameOfEachStep() {
        val s = FrameSteps(12.0)
        assertEquals(0.0, HoldMath.mix(s, 0.0, sameStep = false, n = 0), 0.0)
        assertEquals(1.0, HoldMath.mix(s, 1 / 30.0, sameStep = true, n = 1), 0.0)
        // slow shutter: the frames while it is open are averaged, then held
        val sh = FrameSteps(8.0, 0.75 / 8)
        assertEquals(0.5, HoldMath.mix(sh, 1 / 30.0, sameStep = true, n = 1), 1e-12)
        assertEquals(2 / 3.0, HoldMath.mix(sh, 2 / 30.0, sameStep = true, n = 2), 1e-12)
        assertEquals(1.0, HoldMath.mix(sh, 0.1, sameStep = true, n = 3), 0.0)
    }

    @Test fun shadowAndDadcamNumbers() {
        // 45 degrees, 30 % of 8 % of the short side away, down and right (y down)
        val (dx, dy, r) = DropShadowFX().geometry(1080.0, 1920.0, 1.0)
        assertEquals(1080 * 0.08 * 0.3 * Math.cos(Math.PI / 4), dx, 1e-9)
        assertEquals(dx, dy, 1e-9)
        assertEquals(1080 * 0.06 * 0.4, r, 1e-9)
        assertEquals(480 / 1080.0, DadcamLook.workScale(1080.0, 1920.0, DadcamResolution.r480), 1e-12)
        assertEquals(1.0, DadcamLook.workScale(200.0, 300.0, DadcamResolution.r240), 0.0)
        // iOS 22b: only the deepest shadows are crushed, the white stays (DadcamTests)
        assertEquals(0.0, DadcamLook.tone(0.02, 1.0), 0.0)
        assertEquals(1.0, DadcamLook.tone(1.0, 1.0), 0.0)
        assertEquals(0.9, DadcamLook.tone(0.9, 1.0), 0.01)
        assertEquals(0.5, DadcamLook.tone(0.5, 0.0), 0.0)
        // the gentle factory settings (iOS 22b)
        val d = cz.krechler.bombocut.model.DadcamFX()
        assertEquals(DadcamResolution.r360, d.resolution)
        assertEquals(0.35, d.glow, 0.0); assertEquals(0.3, d.stars, 0.0); assertEquals(0.0, d.dirt, 0.0); assertEquals(0.4, d.sharpen, 0.0)
    }
}
