package cz.krechler.bombocut

import cz.krechler.bombocut.model.SafeZone
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** iOS SafeZone.rect: the free area on 9:16 and 4:5, none on square or wide videos. */
class SafeZoneTest {
    @Test fun freeArea() {
        assertArrayEquals(doubleArrayOf(35.0, 220.0, 930.0, 1500.0), SafeZone.reels.rect(1080.0, 1920.0), 1e-9)
        // 4:5: the 9:16 screen sits centered, taller than the video: clipped to the video
        val r = SafeZone.tiktok.rect(1080.0, 1350.0)!!
        assertArrayEquals(doubleArrayOf(60.0, 0.0, 910.0, 1155.0), r, 1e-9)
        assertNull(SafeZone.reels.rect(1080.0, 1080.0))
        assertNull(SafeZone.off.rect(1080.0, 1920.0))
    }
}
