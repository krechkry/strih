package cz.krechler.bombocut

import cz.krechler.bombocut.model.FrameGuide
import cz.krechler.bombocut.model.GuideFrame
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class FrameGuidesTest {
    @Test fun guidesAndFrames() {
        assertEquals(4, FrameGuide.thirds.lines(90f, 160f).size)
        assertArrayEquals(floatArrayOf(30f, 0f, 30f, 160f), FrameGuide.thirds.lines(90f, 160f)[0], 1e-4f)
        assertEquals(8, FrameGuide.safeAreas.lines(100f, 100f).size)
        // a 2.39:1 frame inside a 16:9 canvas: full width, a band in the middle
        assertArrayEquals(doubleArrayOf(0.0, (1080 - 1920 / 2.39) / 2, 1920.0, 1920 / 2.39), GuideFrame.scope.rect(1920.0, 1080.0)!!, 1e-9)
        // 9:16 inside 16:9: full height
        assertEquals(1080.0, GuideFrame.vertical.rect(1920.0, 1080.0)!![3], 1e-9)
        assertNull(GuideFrame.wide.rect(1920.0, 1080.0))
        assertNull(GuideFrame.off.rect(1920.0, 1080.0))
    }
}

class GuidesRememberedTest {
    @org.junit.Test fun rememberedLikeIOS() {
        val d = cz.krechler.bombocut.model.Defaults
        d.store = cz.krechler.bombocut.model.MemorySettings()
        org.junit.Assert.assertEquals(cz.krechler.bombocut.model.SafeZone.off, d.safeZoneShown)
        d.safeZoneShown = cz.krechler.bombocut.model.SafeZone.tiktok
        org.junit.Assert.assertEquals(cz.krechler.bombocut.model.SafeZone.tiktok, d.safeZoneShown)
        d.safeZoneShown = cz.krechler.bombocut.model.SafeZone.off
        org.junit.Assert.assertEquals(cz.krechler.bombocut.model.SafeZone.off, d.safeZoneShown)
        d.guideFrameShown = cz.krechler.bombocut.model.GuideFrame.scope
        d.guidesShown = emptySet()
        org.junit.Assert.assertEquals(emptySet<cz.krechler.bombocut.model.FrameGuide>(), d.guidesShown)
        d.guidesShown = setOf(cz.krechler.bombocut.model.FrameGuide.golden)
        org.junit.Assert.assertEquals(setOf(cz.krechler.bombocut.model.FrameGuide.golden), d.guidesShown)
    }
}
