// Ported from Tests/MusicFeatureTests.swift: an older project with a robo song still opens, without it.
package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.engine.MusicFeature
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

class MusicFeatureTest {
    private val plain = AudioItem(file = "song.m4a", name = "Song", sourceDuration = 30.0, start = 2.0, duration = 10.0)

    @Test fun oldProjectWithARoboSongOpensWithoutIt() {
        val map = """{"id":"deezer:1","title":"Song","artist":"Artist","duration":60,"bpm":120,"sections":[{"kind":"chorus","startBar":4,"bars":8}]}"""
        val robo = plain.copy(id = java.util.UUID.randomUUID(), file = "robo2-x.m4a", name = "Robo", robo = BomboJson.parseToJsonElement(map))
        val text = BomboJson.encodeToString(Project.serializer(), Project(name = "Old", audio = listOf(robo, plain)))
        val back = BomboJson.decodeFromString(Project.serializer(), text)
        assertTrue(back.audio[0].isRobo); assertFalse(back.audio[1].isRobo)
        // the map goes through as it is
        assertEquals(BomboJson.parseToJsonElement(map), back.audio[0].robo)
        assertEquals(listOf(plain.id), MusicFeature.opening(back).audio.map { it.id })
        assertEquals(listOf(plain.id), EditorModel(back, null).project.audio.map { it.id })
    }

    @Test fun otherProjectsStayAsTheyAre() {
        val p = Project(name = "t", audio = listOf(plain))
        assertSame(p, MusicFeature.opening(p))
        assertFalse(BomboJson.encodeToString(Project.serializer(), p).contains("robo"))
    }
}
