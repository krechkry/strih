package cz.krechler.bombocut

import cz.krechler.bombocut.model.DiskSpace
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectStore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class ProjectSaveTest {
    /** Nothing can be written (as on a full disk): no crash, the project stays open in memory, the next save writes it. */
    @Test fun aSaveThatFailsKeepsTheProject() {
        val docs = Files.createTempDirectory("docs").toFile()
        Paths.docs = docs
        val store = ProjectStore()
        val p = Project(name = "Before")
        store.save(p)
        assertFalse(store.unsaved.value)
        Paths.projects.setWritable(false)
        store.save(p.copy(name = "After"))
        assertTrue(store.unsaved.value)
        assertEquals("After", store.project(p.id)!!.name)
        assertEquals("the file as it was stays", listOf(p.id.toString().uppercase() + ".json"), Paths.projects.list()!!.toList())
        assertEquals("Before", ProjectStore().project(p.id)!!.name)
        Paths.projects.setWritable(true)
        store.save(p.copy(name = "After"))
        assertFalse(store.unsaved.value)
        assertEquals("After", ProjectStore().project(p.id)!!.name)
    }

    @Test fun fullDiskErrorsAreToldApart() {
        assertTrue(DiskSpace.isFull(java.io.IOException("write failed", Exception("write failed: ENOSPC (No space left on device)"))))
        assertFalse(DiskSpace.isFull(java.io.IOException("Permission denied")))
        assertEquals(null, DiskSpace.short(100, null))
        assertEquals(50L, DiskSpace.short(150, 100))
        assertTrue(DiskSpace.free(File(Files.createTempDirectory("x").toFile(), "not/here"))!! > 0)
    }
}
