package cz.krechler.bombocut

import cz.krechler.bombocut.engine.Proxies
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.Paths
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class ProxiesTest {
    @get:Rule val tmp = TemporaryFolder()
    @Before fun fresh() { Defaults.store = MemorySettings() }
    @After fun back() { Proxies.folder = null }

    @Test fun whichClipsAreHeavy() {
        fun v(w: Int, h: Int, bits: Int = 8, hdr: Boolean = false) = Proxies.heavy(Proxies.Video(w, h, 30.0, 10.0, bits, hdr))
        assertFalse(v(1920, 1080)); assertFalse(v(1080, 1920))
        assertTrue(v(3840, 2160)); assertTrue(v(2160, 3840))
        // LOG and other 10-bit footage, also in HD; HDR plays as it is
        assertTrue(v(1920, 1080, bits = 10))
        assertFalse(v(3840, 2160, bits = 10, hdr = true))
    }

    @Test fun onlyThePreviewPlaysCopies() {
        Paths.docs = tmp.newFolder("docs"); Paths.ensure()
        Proxies.folder = tmp.newFolder("Proxies")
        val original = Paths.mediaFile("a.mp4").also { it.writeText("x") }
        assertEquals("no copy yet", original, Proxies.file("a.mp4", preview = true))
        val copy = File(Proxies.folder, "a.mp4.proxy.mp4").also { it.writeText("y") }
        val orphan = File(Proxies.folder, "gone.mp4.proxy.mp4").also { it.writeText("z") }
        assertEquals(copy, Proxies.file("a.mp4", preview = true))
        assertEquals("exports read the original", original, Proxies.file("a.mp4", preview = false))
        Proxies.enabled = false
        assertEquals("switched off in Settings", original, Proxies.file("a.mp4", preview = true))
        // copies of clips that are gone go at launch
        Proxies.tidy()
        assertTrue(copy.exists()); assertFalse(orphan.exists())
    }

    @Test fun copiesThatLostFramesAreNotUsed() {
        val v = Proxies.Video(3840, 2160, 30.0, 6.0, 8, false)
        assertTrue(Proxies.whole(180, v)); assertTrue(Proxies.whole(178, v)); assertFalse(Proxies.whole(54, v))
        assertEquals(12_000_000, Proxies.bitrate(24.0)); assertEquals(24_000_000, Proxies.bitrate(60.0)); assertEquals(24_000_000, Proxies.bitrate(240.0))
    }
}
