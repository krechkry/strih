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
        // off until switched on, Reels and thirds first (iOS)
        org.junit.Assert.assertFalse(d.safeZoneOn); org.junit.Assert.assertFalse(d.guidesOn)
        org.junit.Assert.assertEquals(cz.krechler.bombocut.model.SafeZone.reels, d.safeZonePicked)
        val v = cz.krechler.bombocut.editor.ViewGuides()
        v.pick(cz.krechler.bombocut.model.SafeZone.tiktok)
        org.junit.Assert.assertEquals(cz.krechler.bombocut.model.SafeZone.tiktok, v.shownZone)
        // switched off: the pick stays for the next time
        v.zoneOn = false
        org.junit.Assert.assertEquals(cz.krechler.bombocut.model.SafeZone.off, v.shownZone)
        org.junit.Assert.assertEquals(cz.krechler.bombocut.model.SafeZone.tiktok, cz.krechler.bombocut.editor.ViewGuides().zone)
        v.pick(cz.krechler.bombocut.model.GuideFrame.scope)
        org.junit.Assert.assertTrue(v.on)
        // the first tap on a guide while they are off shows it, the next one takes it away
        v.on = false; v.tap(cz.krechler.bombocut.model.FrameGuide.thirds); org.junit.Assert.assertTrue(v.on)
        v.tap(cz.krechler.bombocut.model.FrameGuide.golden); v.tap(cz.krechler.bombocut.model.FrameGuide.thirds)
        org.junit.Assert.assertEquals(setOf(cz.krechler.bombocut.model.FrameGuide.golden), d.guidesPicked)
    }
}
