package cz.krechler.bombocut

import cz.krechler.bombocut.home.StorageReport
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

class StorageTest {
    @get:Rule val tmp = TemporaryFolder()
    private fun file(dir: File, name: String, bytes: Int = 10, hoursOld: Int = 0) =
        File(dir, name).also { it.parentFile!!.mkdirs(); it.writeBytes(ByteArray(bytes)); it.setLastModified(System.currentTimeMillis() - hoursOld * 3600_000L) }

    @Test fun temporaryFilesAndCachesApart() {
        val c = tmp.newFolder("cache")
        val old = file(c, "export-1.mp4", 100, hoursOld = 30); val fresh = file(c, "still-a.png", 5)
        val mask = file(c, "masks/a.mask", 40, hoursOld = 100); file(c, "speech/b.wav", 7)
        assertEquals(105, StorageReport.temp(c).sumOf { StorageReport.size(it) })
        assertEquals(47, StorageReport.caches(c).sumOf { StorageReport.size(it) })
        // launch: only temporary files older than a day
        StorageReport.tidyTemp(c)
        assertFalse(old.exists()); assertTrue(fresh.exists()); assertTrue(mask.exists())
        // the cache folders stay, empty
        StorageReport.clearCaches(c)
        assertFalse(mask.exists()); assertTrue(File(c, "masks").isDirectory); assertTrue(fresh.exists())
    }

    @Test fun unfinishedDownloads() {
        val models = tmp.newFolder("Models"); val packs = tmp.newFolder("packs")
        file(models, "now/encoder.onnx.part"); file(models, "older/encoder.onnx")
        file(packs, "csen/meta.json"); file(packs, "deen/model.bin.part"); file(packs, "catalog.json")
        fun names(busy: Boolean) = StorageReport.leftovers(File(models, "now"), packs, busy).map { it.name }
        assertEquals(listOf("older", "deen"), names(false))
        assertEquals("a pack is coming right now", listOf("older"), names(true))
    }

    @Test fun unusedVideosOnly() {
        Paths.docs = tmp.newFolder("docs"); Paths.ensure()
        val store = ProjectStore()
        for (n in listOf("used.mp4", "unused.mp4", "damaged.mp4")) file(Paths.media, n, hoursOld = 1)
        file(Paths.media, "justnow.mp4")
        store.save(Project(name = "a", clips = listOf(Clip(mediaFile = "used.mp4", sourceDuration = 5.0, outPoint = 5.0))))
        // a project file that can't be read keeps its videos
        File(Paths.projects, "X.json").writeText("""{"clips": [{"mediaFile": "damaged.mp4", "fromTheFuture" """)
        store.cleanupMedia(keepRecent = false)
        assertEquals(listOf("damaged.mp4", "justnow.mp4", "used.mp4"), Paths.media.list()!!.sorted())
    }
}
