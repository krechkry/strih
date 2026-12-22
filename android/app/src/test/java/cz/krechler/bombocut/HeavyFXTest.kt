package cz.krechler.bombocut

import cz.krechler.bombocut.engine.HeavyFX
import org.junit.Assert.assertEquals
import org.junit.Test

/** iOS 1.5 25 HeavyFX rules on Android: full rings paused, lighter steps while playing, lightest when short of memory. */
class HeavyFXTest {
    @Test fun pausedIsFullPlayingIsLighter() {
        assertEquals(6, HeavyFX.rings(6, playing = false, step = 0, memoryTight = false))
        assertEquals(4, HeavyFX.rings(6, playing = true, step = 0, memoryTight = false))
        assertEquals(2, HeavyFX.rings(6, playing = true, step = 5, memoryTight = false))
        assertEquals(2, HeavyFX.rings(6, playing = false, step = 0, memoryTight = true))
        // never more than the paused editor's
        assertEquals(3, HeavyFX.rings(3, playing = true, step = 0, memoryTight = false))
    }

    @Test fun lateFramesStepDown() {
        assertEquals(1, HeavyFX.nextStep(0, avgMs = 60.0, steps = 3))
        assertEquals(2, HeavyFX.nextStep(2, avgMs = 60.0, steps = 3))
        assertEquals(1, HeavyFX.nextStep(1, avgMs = 33.0, steps = 3))
    }

    @Test fun pausingRightAfterAHeavyFrameDrawsItAgain() {
        HeavyFX.setPlaying(true)
        HeavyFX.previewRings(6)
        assertEquals(true, HeavyFX.setPlaying(false))
        assertEquals(6, HeavyFX.previewRings(6))
    }
}
