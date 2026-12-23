package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.model.*
import kotlinx.serialization.descriptors.PolymorphicKind
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.SerialKind
import kotlinx.serialization.descriptors.StructureKind
import kotlinx.serialization.descriptors.elementDescriptors
import kotlinx.serialization.descriptors.elementNames
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files

/** Data this version doesn't know survives everything a project goes through (iOS Tests/KeepUnknownTests.swift, the same
 *  shared files). */
class KeepUnknownTest {
    private val text = File("../../shared/projects/unknown-fields.json").readText()
    private val before = BomboJson.parseToJsonElement(text) as JsonObject

    private fun tree(s: String) = BomboJson.parseToJsonElement(s) as JsonObject
    private fun JsonObject.list(k: String) = (this[k] as? JsonArray)?.map { it as JsonObject } ?: emptyList()
    private operator fun JsonElement?.div(k: String): JsonElement? = (this as? JsonObject)?.get(k)
    private val future = "fromTheFuture"

    /** Where two trees differ (null: nowhere). The same number written another way (1 and 1.0) is the same. */
    private fun difference(a: JsonElement?, b: JsonElement?, path: String = ""): String? {
        if (a == b) return null
        if (a is JsonObject && b is JsonObject) return (a.keys + b.keys).sorted().firstNotNullOfOrNull { difference(a[it], b[it], "$path.$it") }
        if (a is JsonArray && b is JsonArray && a.size == b.size) return a.indices.firstNotNullOfOrNull { difference(a[it], b[it], "$path[$it]") }
        if (a is JsonPrimitive && b is JsonPrimitive && a !is JsonNull && b !is JsonNull && !a.isString && !b.isString) {
            val x = a.doubleOrNull; val y = b.doubleOrNull
            if (x != null && y != null && x == y && kotlin.math.abs(x) < 1e15) return null
        }
        return "$path: ${a.toString().take(200)} became ${b.toString().take(200)}"
    }

    /** A new saved type has to hold unknown fields too: every object a project can have in its file has the holder. */
    @Test fun everyTypeIsCovered() {
        val seen = HashSet<String>()
        val without = mutableListOf<String>()
        fun walk(d: SerialDescriptor) {
            if (d.kind == SerialKind.ENUM || d.isInline) return
            if (d.kind == StructureKind.CLASS || d.kind == StructureKind.OBJECT || d.kind is PolymorphicKind) {
                // kept whole as it was: raw JSON (MagicTrack, a song map of Robo, a layer's kind)
                if (d.serialName.startsWith("kotlinx.serialization.json")) return
                if (!seen.add(d.serialName)) return
                if (KeepingSerializer.EXTRA !in d.elementNames) without += d.serialName
            }
            if (d.kind is PolymorphicKind) return
            d.elementDescriptors.forEach(::walk)
        }
        walk(Project.serializer().descriptor)
        for (s in listOf(CaptionTemplate.serializer(), TextPreset.serializer(), MyFilter.serializer(), SavedFXStack.serializer())) walk(s.descriptor)
        assertEquals("needs `override val extra: Extra? = null` and a KeepingSerializer", emptyList<String>(), without)
        assertTrue("${seen.size}", seen.size > 75)
    }

    @Test fun openAndSaveKeepsEverything() {
        val p = ProjectCoder.decode(text)
        assertFalse(p.isSealed)
        assertNull(difference(before, ProjectCoder.tree(p)))
        // and once more (a file saved by this version)
        assertEquals(p, ProjectCoder.decode(ProjectCoder.encode(p)))
        // the unknown fields change nothing about what plays
        val plain = ProjectCoder.decode(without(before).toString())
        assertEquals(plain.duration, p.duration, 0.0)
        assertEquals(plain.clips.size, p.clips.size)
    }

    private fun without(e: JsonElement): JsonElement = when (e) {
        is JsonObject -> JsonObject(e.filterKeys { it != future && it != "extra" }.mapValues { without(it.value) })
        is JsonArray -> JsonArray(e.map(::without))
        else -> e
    }

    /** The whole way of a project: open, split, copy, undo, save, compare. */
    @Test fun sharedProjectGoesTheWholeWay() {
        val p = ProjectCoder.decode(text)
        val store = ProjectStore(persist = false)
        store.save(p)
        val m = EditorModel(p, store)
        fun saved() = tree(ProjectCoder.encode(m.project))
        val start = saved()

        // split the first clip: both halves have the clip's fields
        m.currentTime = 1.0
        val first = start.list("clips")[0]
        assertNotNull(first[future])
        m.split()
        var now = saved().list("clips")
        assertEquals(start.list("clips").size + 1, now.size)
        for (half in now.take(2)) {
            assertEquals(first[future], half[future])
            assertEquals(first / "effects" / future, half / "effects" / future)
        }

        // a copy of a clip
        m.selectedClipID = m.project.clips[2].id
        val from = now[2]
        m.duplicateSelected()
        now = saved().list("clips")
        assertEquals(2, now.count { it[future] == from[future] })

        // the layers, words and styles nobody touched
        val end = saved()
        for (key in listOf("overlays", "captionTracks", "audio", "stacks"))
            assertEquals(key, start.list(key).map { it[future] }, end.list(key).map { it[future] })
        assertEquals(before[future], end[future])

        // undo twice: everything as it was, but the time it was saved
        m.undo()
        m.undo()
        assertNull(difference(JsonObject(start - "modified"), JsonObject(saved() - "modified")))

        // a copy of the whole project
        val c = store.duplicate(p)
        val own = setOf("id", "name", "created", "modified")
        assertNull(difference(JsonObject(before - own), JsonObject(tree(ProjectCoder.encode(c)) - own)))
    }

    /** Captions cut and joined by hand keep what a newer version put on the words and lines. */
    @Test fun captionEditsKeepFields() {
        val p = ProjectCoder.decode(text)
        val t = p.captionTracks[0]
        val cue = t.cues.first()
        val words = cue.words.map { it.extra }
        assertNotNull(words[0])
        val two = t.splitCue(cue.id, 0.65)!!.first
        assertEquals(2, two.cues.size)
        assertEquals(listOf(cue.extra, cue.extra), two.cues.map { it.extra })
        assertEquals(words, two.cues.flatMap { it.words }.map { it.extra })
        val one = two.mergeCue(two.cues[0].id)!!
        assertEquals(words, one.cues[0].words.map { it.extra })
        // cut again after a style change: from the words underneath, which have their own
        val again = one.restyled { it.copy(lines = 1) }
        assertEquals(again.words.map { it.extra }, again.cues.flatMap { it.words }.map { it.extra })
        assertTrue(again.words.all { it.extra != null })
        // moved along with their footage
        val old = p.copy(captionTracks = listOf(again))
        val new = old.copy(clips = old.clips.mapIndexed { i, c -> if (i == 0) c.copy(inPoint = c.inPoint + 0.1) else c })
        assertEquals(again.words.map { it.extra }, again.remapped(old, new).words.map { it.extra })
    }

    /** Between two keyframes the picture carries the fields of the nearer one. */
    @Test fun betweenKeyframes() {
        val x = JsonObject(mapOf("n" to JsonPrimitive(1))); val y = JsonObject(mapOf("n" to JsonPrimitive(2)))
        val a = Look(ClipTransform(extra = x), 1.0, Effects(extra = x), x)
        val b = Look(ClipTransform(x = 1.0, extra = y), 0.5, Effects(exposure = 1.0, extra = y), y)
        for ((f, e) in listOf(0.3 to x, 0.8 to y)) Look.lerp(a, b, f).let { assertEquals(listOf(e, e, e), listOf(it.extra, it.transform.extra, it.effects.extra)) }
    }

    /** A value this version can't read in a field it knows stays in the file, until that field is changed here. */
    @Test fun unreadableValuesStay() {
        val plain = without(before) as JsonObject
        val clip = JsonObject(plain.list("clips")[0] + mapOf(
            "anim" to tree("""{"inAnim":"teleport","outAnim":"fade","inDur":0.5,"outDur":0.75}"""),
            "mask" to tree("""{"kind":"aura","blur":0.5,"dim":0,"desaturate":0,"feather":0,"grow":0,"invert":false}""")))
        val track = plain.list("captionTracks")[0]
        val style = JsonObject((track["style"] as JsonObject) + ("anim" to JsonPrimitive("hologram")))
        val top = JsonObject(plain + mapOf("clips" to JsonArray(listOf(clip) + plain.list("clips").drop(1)),
                                           "captionTracks" to JsonArray(listOf(JsonObject(track + ("style" to style))) + plain.list("captionTracks").drop(1))))
        val p = ProjectCoder.decode(top.toString())
        assertFalse("a value alone doesn't lock the project", p.isSealed)
        assertEquals(MotionAnim.none, p.clips[0].anim.inAnim)
        assertEquals(CaptionAnim.fade, p.captionTracks[0].style.anim)
        assertNull(difference(top, ProjectCoder.tree(p)))
        // another field changed: still there
        fun change(p: Project, f: (Clip) -> Clip) = p.copy(clips = listOf(f(p.clips[0])) + p.clips.drop(1))
        val q = change(p) { it.copy(volume = 0.25) }.let { it.copy(captionTracks = it.captionTracks.map { t -> t.copy(style = t.style.copy(size = 0.08)) }) }
        var out = ProjectCoder.tree(q)
        assertEquals(JsonPrimitive("teleport"), out.list("clips")[0] / "anim" / "inAnim")
        assertEquals(JsonPrimitive("aura"), out.list("clips")[0] / "mask" / "kind")
        assertEquals(JsonPrimitive("hologram"), out.list("captionTracks")[0] / "style" / "anim")
        // the field itself changed: ours goes
        out = ProjectCoder.tree(change(q) { it.copy(anim = it.anim.copy(inAnim = MotionAnim.pop)) })
        assertEquals(JsonPrimitive("pop"), out.list("clips")[0] / "anim" / "inAnim")
        assertEquals(JsonPrimitive("aura"), out.list("clips")[0] / "mask" / "kind")
        // it survives opening and saving again
        assertNull(difference(top, ProjectCoder.tree(ProjectCoder.decode(ProjectCoder.encode(ProjectCoder.decode(top.toString()))))))
    }

    /** A color of a sticker, a text: what a newer app put in the layer's kind stays beside what changed. */
    @Test fun layerKindsKeepFields() {
        val o = tree("""{"id":"0E2B7E5C-6A1F-4C0B-9A55-222222222222","kind":{"text":{"_0":"hi","_1":{"a":2}},"look":3},"start":0,"duration":2}""")
        val l = BomboJson.decodeFromJsonElement(Overlay.serializer(), o)
        val out = BomboJson.encodeToJsonElement(Overlay.serializer(), l.copy(kind = OverlayKind.Text("ahoj")))
        assertEquals(tree("""{"text":{"_0":"ahoj","_1":{"a":2}},"look":3}"""), out / "kind")
        // now a picture: what belonged to the text goes
        assertEquals(tree("""{"image":{"file":"a.png"},"look":3}"""), BomboJson.encodeToJsonElement(Overlay.serializer(), l.copy(kind = OverlayKind.Image("a.png"))) / "kind")
    }

    /** What an iPhone project from today is made of comes out the same, only with its format's number. */
    @Test fun nothingChangesForTodaysProjects() {
        val inputs = (BomboJson.parseToJsonElement(File("../../shared/projects/v152.json").readText()) as JsonArray).map { ((it / "name") as JsonPrimitive).content to ((it / "json") as JsonPrimitive).content } +
            (BomboJson.parseToJsonElement(File("../../shared/parity/projects.json").readText()) as JsonArray).map { ((it / "name") as JsonPrimitive).content to ((it / "input") as JsonPrimitive).content }
        assertTrue(inputs.size > 5)
        for ((name, json) in inputs) {
            if (name == "newer-app") continue   // (an effect from the future, see projectsFromANewerApp)
            val p = ProjectCoder.decode(json)
            assertFalse(name, p.isSealed)
            val saved = ProjectCoder.tree(p)
            assertEquals(name, JsonPrimitive(1), saved["format"])
            assertEquals(name, JsonArray(emptyList()), saved["needs"])
            assertEquals(name, BomboJson.encodeToJsonElement(Project.serializer(), p), JsonObject(saved - "format" - "needs"))
            assertEquals(name, p, ProjectCoder.decode(saved.toString()))
            // nothing of the file is lost
            fun keys(e: JsonElement, path: String, into: MutableSet<String>) {
                if (e is JsonObject) for ((k, v) in e) { if (v !is JsonNull) into += "$path.$k"; keys(v, "$path.$k", into) }
                if (e is JsonArray) e.forEachIndexed { i, v -> keys(v, "$path[$i]", into) }
            }
            if (name == "rich") assertEquals(emptySet<String>(), sortedSetOf<String>().also { keys(tree(json), "", it) } - sortedSetOf<String>().also { keys(saved, "", it) })
        }
    }

    // MARK: Projects this version can't edit

    /** Made with something this version can't do: only to look at, saved back as it was, and a copy opens to edit. */
    @Test fun projectsFromANewerApp() {
        val cases = (BomboJson.parseToJsonElement(File("../../shared/projects/newer-app.json").readText()) as JsonArray).map { it as JsonObject }
        assertTrue(cases.size > 5)
        for (c in cases) {
            val name = (c["name"] as JsonPrimitive).content
            val json = (c["json"] as JsonPrimitive).content
            val p = ProjectCoder.decode(json)
            assertEquals(name, (c["editable"] as JsonPrimitive).content == "false", p.isSealed)
            assertEquals(name, 2, p.clips.size)
            if (!p.isSealed) {
                val out = ProjectCoder.tree(p)
                assertEquals(name, tree(json)["mood"], out["mood"]); assertEquals(name, tree(json).list("clips")[0]["glow"], out.list("clips")[0]["glow"])
                continue
            }
            assertNull(name, difference(tree(json), ProjectCoder.tree(p)))
            // whatever the app does to it in memory never reaches the file, but its name and dates
            val other = p.copy(clips = emptyList(), overlays = emptyList(), name = "Other")
            assertNull(name, difference(JsonObject(tree(json) + ("name" to JsonPrimitive("Other"))), ProjectCoder.tree(other)))
            // the copy: with everything known, the unknown fields too, and nothing to stop editing it
            val copy = p.editableCopy("Copy")!!
            assertFalse(name, copy.isSealed)
            assertEquals(name, 2, copy.clips.size)
            assertEquals("Copy", copy.name)
            assertNotEquals(p.id, copy.id)
            val again = ProjectCoder.decode(ProjectCoder.encode(copy))
            assertFalse(name, again.isSealed)
            assertEquals(name, copy, again)
        }
        assertEquals("what it can read still shows", 1, ProjectCoder.decode((cases[2]["json"] as JsonPrimitive).content).overlays.size)
    }

    /** The number and the names, also when they make no sense here. */
    @Test fun formatAndNeeds() {
        fun p(s: String) = ProjectCoder.decode("""{"id":"AAAAAAAA-0000-0000-0000-000000000001","name":"x","clips":[]$s}""")
        for (ok in listOf("", ""","format":1""", ""","format":1.0,"needs":[]""", ""","format":0""")) assertFalse(ok, p(ok).isSealed)
        for (no in listOf(""","format":2""", ""","format":"1"""", ""","format":null""", ""","format":1.5""", ""","needs":["fx.wiggle2"]""", ""","needs":"x"""", ""","needs":[1]""",
                          ""","clips":7""", ""","canvas":"round"""")) assertTrue(no, p(no).isSealed)
        assertEquals("x", p(""","format":9""").name)
    }

    /** One item that can't be read never takes the others along: the rest shows, and the file stays whole. */
    @Test fun itemsAreReadOneByOne() {
        val clips = before.list("clips")
        val bad = JsonObject(clips[0] - "mediaFile")
        val p = ProjectCoder.decode(JsonObject(before + ("clips" to JsonArray(listOf(bad) + clips.drop(1)))).toString())
        assertTrue(p.isSealed)
        assertEquals(clips.size - 1, p.clips.size)
    }

    /** Reading and writing a .bbc file keeps it all, and takes along a video only an unknown field names. */
    @Test fun projectFileKeepsUnknown() {
        val src = Files.createTempDirectory("media").toFile(); val dest = Files.createTempDirectory("dest").toFile()
        val names = listOf("known.mov", "hidden.mov", "nobody.mov")
        for (n in names) File(src, n).writeText(n)
        val o = JsonObject(ProjectCoder.tree(Project(name = "Pack", clips = listOf(Clip(mediaFile = "known.mov", sourceDuration = 2.0)))) +
                           ("storyboard" to BomboJson.parseToJsonElement("""[{"clip":"hidden.mov"}]""")))
        val p = ProjectCoder.decode(o.toString())
        val zip = ByteArrayOutputStream().also { ProjectFile.pack(p, it, here = names) { n -> File(src, n) } }.toByteArray()
        val got = ProjectFile.unpack(ByteArrayInputStream(zip), Files.createTempDirectory("t").toFile()) { File(dest, it) }
        assertEquals(p, got.project)
        assertNull(difference(o, ProjectCoder.tree(got.project)))
        assertEquals(listOf("hidden.mov", "known.mov"), dest.list()!!.sorted())
        for (n in dest.list()!!) assertEquals(n, File(dest, n).readText())
    }

    /** Big projects still open and save quickly. */
    @Test fun speed() {
        val p = ProjectCoder.decode(text)
        val long = Stabilization(strength = 0.5, path = List(600) { PathSample(it / 30.0, 0.01, 0.02) })
        val big = p.copy(clips = List(30) { n -> p.clips.map { it.copy(id = java.util.UUID.randomUUID(), stabilization = if (n % 5 == 0) long else it.stabilization) } }.flatten())
        val json = ProjectCoder.encode(big)
        fun time(f: () -> Unit): Double { repeat(2) { f() }; val t = System.nanoTime(); repeat(3) { f() }; return (System.nanoTime() - t) / 3e9 }
        val read = time { ProjectCoder.decode(json) }; val write = time { ProjectCoder.encode(big) }
        println("KeepUnknown: ${big.clips.size} clips, ${json.length / 1000} kB, read ${"%.3f".format(read)} s, write ${"%.3f".format(write)} s")
        assertTrue("read $read s", read < 2.0); assertTrue("write $write s", write < 2.0)
    }
}
