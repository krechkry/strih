package cz.krechler.bombocut

import cz.krechler.bombocut.model.*
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.File
import java.util.UUID

/** Presets are read one by one: one from a newer app isn't shown, stays in the file and never empties the list. */
class PresetListTest {
    @get:Rule val tmp = TemporaryFolder()

    private fun ids(text: String) = (BomboJson.parseToJsonElement(text) as JsonArray).map { ((it as JsonObject)["id"] as JsonPrimitive).content }

    @Test fun aNewerFilterStaysInTheFile() {
        Paths.docs = tmp.root
        val f = File(tmp.root, MyFilterStore.FILE_NAME)
        fun mine(id: String) = """{"id":"$id","name":"$id","effects":{"exposure":0.5,"haze":2},"sliders":["exposure"]}"""
        f.writeText("""[${mine("my:A")},{"id":"my:NEW","name":"New","recipe":[1,2]},${mine("my:B")}]""")
        assertEquals(listOf("my:A", "my:B"), MyFilterStore.load().map { it.id })
        // a new one in front, one deleted: the newer one stays behind the one it was behind
        MyFilterStore.add(MyFilter("my:C", "C", Effects(exposure = 0.1), listOf("exposure")))
        assertEquals(listOf("my:C", "my:A", "my:NEW", "my:B"), ids(f.readText()))
        MyFilterStore.remove("my:A")
        assertEquals(listOf("my:C", "my:NEW", "my:B"), ids(f.readText()))
        assertTrue(f.readText().contains("\"recipe\":[1,2]")); assertTrue(f.readText().contains("\"haze\":2"))
        assertEquals(listOf("my:C", "my:B"), MyFilterStore.load().map { it.id })
    }

    @Test fun aFileThatMakesNoSenseIsPutAside() {
        Paths.docs = tmp.root
        File(tmp.root, TextPresetStore.FILE_NAME).writeText("[{\"id\":")
        assertTrue(TextPresetStore.load().isEmpty())
        TextPresetStore.save(emptyList())
        assertEquals("[{\"id\":", tmp.root.listFiles()!!.single { it.name.startsWith("unreadable-") }.readText())
        assertEquals("[]", File(tmp.root, TextPresetStore.FILE_NAME).readText())
    }

    @Test fun captionLooks() {
        val store = MemorySettings()
        val all = TemplateStore.load(store)
        val mine = CaptionTemplate(name = "Mine", style = CaptionStyle(size = 0.09))
        val raw = BomboJson.parseToJsonElement(TemplateStore.run { save(all + mine, store); store.string(key)!! }) as JsonArray
        val newer = BomboJson.parseToJsonElement("""{"id":"${UUID.randomUUID()}","name":"Later","style":7}""")
        val odd = JsonObject((raw.last() as JsonObject) + ("style" to JsonObject(((raw.last() as JsonObject)["style"] as JsonObject) + ("anim" to JsonPrimitive("hologram")))))
        store.set(TemplateStore.key, JsonArray(raw.dropLast(1) + newer + odd).toString())
        // the newer one isn't shown, a look with an unknown animation is, with Fade
        val now = TemplateStore.load(store)
        assertEquals(all.map { it.name } + "Mine", now.map { it.name })
        assertEquals(CaptionAnim.fade, now.last().style.anim)
        TemplateStore.save(now.map { if (it.name == "Mine") it.copy(name = "Mine 2") else it }, store)
        val out = store.string(TemplateStore.key)!!
        assertTrue(out.contains("\"Later\"")); assertTrue(out.contains("hologram")); assertTrue(out.contains("Mine 2"))
    }

    @Test fun anEffectStackKeepsAnUnknownEffect() {
        val f = File(tmp.root, FXFavoriteStacks.FILE_NAME)
        val a = UUID.randomUUID(); val b = UUID.randomUUID()
        f.writeText("""[{"id":"$a","name":"Half","effects":[{"kind":"vhs"},{"kind":"wormhole","wormhole":{"x":1}}]},{"id":"$b","name":"All new","effects":[{"kind":"wormhole"}]}]""")
        val s = FXFavoriteStacks(f)
        assertEquals(listOf("Half"), s.all.map { it.name })
        s.rename(a, "Halves")
        assertEquals(listOf(a, b).map { it.toString().lowercase() }, ids(f.readText()).map { it.lowercase() })
        assertTrue(f.readText().contains("\"wormhole\":{\"x\":1}")); assertTrue(f.readText().contains("Halves"))
    }
}
