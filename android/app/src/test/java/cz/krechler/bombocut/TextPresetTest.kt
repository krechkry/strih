package cz.krechler.bombocut

import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.TextPreset
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Text presets (iOS TextPresets.swift): the look goes on, the place stays; the file reads like the iPhone's. */
class TextPresetTest {
    @Test fun lookWithoutPlace() {
        val p = TextPreset(name = "Big", style = CaptionStyle(size = 0.2, caps = true, x = 0.3, y = 0.1, rotation = 1.0))
        val onto = CaptionStyle(x = -0.2, y = 0.8, rotation = 0.5, behindSubject = true)
        val n = TextPreset.applied(p, onto)
        assertEquals(0.2, n.size, 1e-9); assertTrue(n.caps)
        assertEquals(-0.2, n.x, 1e-9); assertEquals(0.8, n.y, 1e-9); assertEquals(0.5, n.rotation, 1e-9); assertTrue(n.behindSubject)
        assertEquals(TextPreset.look(p.style), TextPreset.look(n))
    }

    @Test fun iPhoneFile() {
        val json = """[{"id":"6B1F3C1E-7A43-4F51-9E7B-2F9B1F0C2D11","name":"Yellow","style":{"size":0.1}}]"""
        val list = BomboJson.decodeFromString(kotlinx.serialization.builtins.ListSerializer(TextPreset.serializer()), json)
        assertEquals("Yellow", list[0].name)
        assertEquals(0.1, list[0].style.size, 1e-9)
        val back = BomboJson.encodeToString(kotlinx.serialization.builtins.ListSerializer(TextPreset.serializer()), list)
        assertTrue(back.contains("\"name\":\"Yellow\"") || back.contains("\"name\" : \"Yellow\""))
    }
}
