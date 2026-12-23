package cz.krechler.bombocut

import cz.krechler.bombocut.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File

/** Duplicate in a project's menu on the home screen (iOS Tests/ProjectDuplicateTests.swift). */
class ProjectDuplicateTest {
    @get:Rule val tmp = TemporaryFolder()

    @Test fun theCopyIsSeparateAndSharesItsMedia() {
        Paths.docs = tmp.root; Paths.ensure()
        val video = Paths.mediaFile("a.mp4").also { it.writeText("video"); it.setLastModified(1_000_000) }
        val lost = Paths.mediaFile("lost.mp4").also { it.writeText("x"); it.setLastModified(1_000_000) }
        val first = ProjectStore()
        val p = Project(name = "Výlet", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 3.0)), modified = 5.0)
        first.save(p)
        // something only the iPhone knows stays in the copy too
        val file = File(Paths.projects, p.id.toString().uppercase() + ".json")
        file.writeText(file.readText().replaceFirst("{", "{\"onlyOnIPhone\":7,"))
        val store = ProjectStore()
        val c = store.duplicate(store.project(p.id)!!)
        assertNotEquals(p.id, c.id)
        assertTrue(c.name != p.name && c.name.contains("Výlet"))
        assertEquals(p.clips, c.clips)
        assertEquals(c.id, store.projects.value.first().id)   // newest on top
        assertTrue(File(Paths.projects, c.id.toString().uppercase() + ".json").readText().contains("onlyOnIPhone"))
        // an edit of the copy leaves the first one alone; deleting one keeps the video for the other
        store.save(c.copy(clips = c.clips.map { it.copy(volume = 0.0) }))
        assertEquals(1.0, store.project(p.id)!!.clips[0].volume, 0.0)
        store.delete(p)
        assertTrue(video.exists()); assertFalse(lost.exists())
        ProjectStore().let { again -> assertEquals(listOf(c.id), again.projects.value.map { it.id }) }
        store.delete(store.project(c.id)!!)
        assertFalse(video.exists())
    }
}
