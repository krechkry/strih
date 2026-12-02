package cz.krechler.bombocut

import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.JsonKeep
import cz.krechler.bombocut.model.Project
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** What iOS stores that Android has no field for survives an Android save (JsonKeep). */
class JsonKeepTest {
    private val clipId = "11111111-2222-3333-4444-555555555555"
    private val ios = """{"id":"AAAAAAAA-0000-0000-0000-000000000001","name":"From the iPhone","created":1,"modified":1,
        "canvas":{"ratioW":9,"ratioH":16},"futureThing":{"a":1},
        "clips":[{"id":"$clipId","mediaFile":"a.mp4","sourceDuration":3,"inPoint":0,"outPoint":3,
                  "mask":{"kind":"ellipse"},"crop":{"x":0.1},"transform":{"x":0,"y":0,"scale":1,"rotation":0}}],
        "captionTracks":[]}"""

    private fun saved(change: (Project) -> Project): JsonObject {
        val p = BomboJson.decodeFromString(Project.serializer(), ios)
        val fresh = BomboJson.encodeToJsonElement(Project.serializer(), change(p))
        return JsonKeep.merge(fresh, BomboJson.parseToJsonElement(ios), Project.serializer().descriptor).jsonObject
    }

    @Test fun unknownValuesStay() {
        val out = saved { it.copy(name = "Edited on Android") }
        assertEquals("\"Edited on Android\"", out["name"].toString())
        assertTrue(out.containsKey("futureThing"))
        val clip = out["clips"]!!.jsonArray[0].jsonObject
        assertTrue(clip.containsKey("mask")); assertTrue(clip.containsKey("crop"))
    }

    @Test fun aClipEditedOnAndroidKeepsItsIPhoneValuesByID() {
        // a new clip in front: the old one is found by its id, not its place
        val out = saved { p -> p.copy(clips = listOf(cz.krechler.bombocut.model.Clip(mediaFile = "b.mp4", sourceDuration = 1.0)) + p.clips) }
        val clips = out["clips"]!!.jsonArray
        assertFalse(clips[0].jsonObject.containsKey("mask"))
        assertTrue(clips[1].jsonObject.containsKey("mask"))
    }

    @Test fun knownValuesLeftOutStayOut() {
        // fontName is known to Android: set back to nothing on Android, it must not come back from the old file
        val withFont = ios.replace("\"captionTracks\":[]", "\"background\":[1,0,0],\"captionTracks\":[]")
        val p = BomboJson.decodeFromString(Project.serializer(), withFont)
        val fresh = BomboJson.encodeToJsonElement(Project.serializer(), p.copy(background = null))
        val out = JsonKeep.merge(fresh, BomboJson.parseToJsonElement(withFont), Project.serializer().descriptor).jsonObject
        assertFalse(out.containsKey("background"))
    }

    @Test fun theRichIPhoneProjectLosesNothing() {
        // shared/parity/projects.json "rich": every key iOS wrote is still there after an Android save
        val f = File("../../shared/parity/projects.json")
        org.junit.Assume.assumeTrue(f.exists())
        val cases = BomboJson.parseToJsonElement(f.readText()).jsonArray
        val input = cases.first { it.jsonObject["name"].toString() == "\"rich\"" }.jsonObject["input"]!!
        val text = (input as kotlinx.serialization.json.JsonPrimitive).content
        val old = BomboJson.parseToJsonElement(text)
        val p = BomboJson.decodeFromString(Project.serializer(), text)
        val out = JsonKeep.merge(BomboJson.encodeToJsonElement(Project.serializer(), p), old, Project.serializer().descriptor)
        fun keys(e: kotlinx.serialization.json.JsonElement, path: String, into: MutableSet<String>) {
            when (e) {
                is JsonObject -> for ((k, v) in e) { into.add("$path.$k"); keys(v, "$path.$k", into) }
                is kotlinx.serialization.json.JsonArray -> e.forEachIndexed { i, v -> keys(v, "$path[$i]", into) }
                else -> {}
            }
        }
        val before = mutableSetOf<String>(); keys(old, "", before)
        val after = mutableSetOf<String>(); keys(out, "", after)
        assertEquals(emptySet<String>(), before - after)
    }
}
