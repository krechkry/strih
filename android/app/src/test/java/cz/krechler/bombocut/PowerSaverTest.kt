package cz.krechler.bombocut

import cz.krechler.bombocut.engine.HeavyFX
import cz.krechler.bombocut.engine.PowerSaver
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.Project
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class PowerSaverTest {
    @Before fun fresh() { Defaults.store = MemorySettings() }
    @After fun back() { PowerSaver.memory = Long.MAX_VALUE; PowerSaver.strained = { false }; Defaults.store = MemorySettings() }

    @Test fun onForSmallPhonesAndTiredOnes() {
        PowerSaver.memory = 11_500_000_000; assertFalse(PowerSaver.on)
        PowerSaver.memory = 5_700_000_000; assertTrue(PowerSaver.on)
        PowerSaver.setting = false; assertFalse(PowerSaver.on)
        // hot, or saving battery: on by itself whatever the setting
        PowerSaver.strained = { true }; assertTrue(PowerSaver.on); assertFalse(PowerSaver.setting)
    }

    @Test fun lightPreview() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 5.0, outPoint = 5.0, smoothSlowMo = true, motionBlurOn = true, motionBlur = 0.7)
        val p = Project(name = "a", clips = listOf(c))
        PowerSaver.memory = Long.MAX_VALUE
        assertSame(p, PowerSaver.light(p))
        PowerSaver.setting = true
        val l = PowerSaver.light(p).clips[0]
        assertFalse(l.smoothSlowMo); assertEquals(0.0, l.blurAmount, 0.0); assertEquals(c.duration, l.duration, 0.0)
        val plain = p.copy(clips = listOf(c.copy(smoothSlowMo = false, motionBlurOn = false)))
        assertSame(plain, PowerSaver.light(plain))
    }

    @Test fun heavyEffectsStartOneStepLighter() {
        assertEquals(3, HeavyFX.rings(6, playing = true, step = 0, memoryTight = false, saving = true))
        assertEquals(2, HeavyFX.rings(6, playing = true, step = 1, memoryTight = false, saving = true))
        PowerSaver.setting = true
        assertEquals(5, HeavyFX.previewRings(6))
    }
}
