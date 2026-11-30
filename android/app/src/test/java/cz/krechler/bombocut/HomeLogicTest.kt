package cz.krechler.bombocut

import cz.krechler.bombocut.app.Strings
import cz.krechler.bombocut.app.pluralForm
import cz.krechler.bombocut.engine.PowerSaver
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.CaptionLanguage
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.ImportedFiles
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.StillVideo
import cz.krechler.bombocut.model.freezeClip
import cz.krechler.bombocut.model.language
import cz.krechler.bombocut.model.suggested
import cz.krechler.bombocut.model.suggestedSet
import cz.krechler.bombocut.model.withFreezeFrame
import kotlinx.serialization.json.boolean
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Photos as clips, Freeze frame, Settings > Defaults, the import memory, plurals, caption languages, battery saver. */
class HomeLogicTest {
    @Before fun fresh() { Defaults.store = MemorySettings() }

    @Test fun photoClipLikeTheIPhone() {
        val c = StillVideo.clip("still-A.mp4", 4032, 3024)
        assertTrue(c.still)
        assertEquals(60.0, c.sourceDuration, 0.0)
        assertEquals(0.0, c.inPoint, 0.0)
        assertEquals(2.0, c.outPoint, 0.0)
        assertEquals(2.0, c.duration, 1e-9)
        assertEquals(4032.0 / 3024, c.aspect!!, 1e-9)
        // Settings > Defaults > Photo length, never under 0.2 s or over the minute
        Defaults.stillLength = 4.5
        assertEquals(4.5, StillVideo.clip("x", 1, 1).outPoint, 0.0)
        Defaults.stillLength = 0.0
        assertEquals(0.2, StillVideo.clip("x", 1, 1).outPoint, 0.0)
        assertEquals(60.0, StillVideo.clip("x", 1, 1, duration = 90.0).outPoint, 0.0)
        assertNull(StillVideo.clip("x", 10, 0).aspect)
    }

    @Test fun stillClipJsonHasTheIPhoneKeys() {
        val c = StillVideo.clip("still-A.mov", 1080, 1920)
        val o = BomboJson.parseToJsonElement(BomboJson.encodeToString(Clip.serializer(), c)).jsonObject
        assertTrue(o["still"]!!.jsonPrimitive.boolean)
        assertEquals(60.0, o["sourceDuration"]!!.jsonPrimitive.double, 0.0)
        assertEquals(2.0, o["outPoint"]!!.jsonPrimitive.double, 0.0)
        assertEquals("still-A.mov", o["mediaFile"]!!.jsonPrimitive.content)
        // and back (an iPhone's still clip opens as a still)
        val back = BomboJson.decodeFromString(Clip.serializer(), BomboJson.encodeToString(Clip.serializer(), c))
        assertEquals(c, back)
    }

    @Test fun ciStillProjectOpens() {
        val f = java.io.File("../ci/projects/00000000-0000-0000-0000-00000000A003.json")
        org.junit.Assume.assumeTrue(f.exists())
        val p = BomboJson.decodeFromString(Project.serializer(), f.readText())
        assertTrue(p.clips[0].still)
        assertEquals(2.0, p.clips[0].duration, 1e-9)
        assertEquals(5.0, p.duration, 1e-9)
    }

    @Test fun pictureSizeIsEvenAndAtMost4K() {
        assertEquals(3840 to 2880, StillVideo.videoSize(4032, 3024))
        assertEquals(1080 to 1920, StillVideo.videoSize(1080, 1920))
        assertEquals(1000 to 2, StillVideo.videoSize(999, 1))
        assertEquals(2160 to 3840, StillVideo.videoSize(6000, 10667))
        assertTrue(StillVideo.isImage("IMG_1.HEIC"))
        assertTrue(StillVideo.isImage("x", "image/jpeg"))
        assertFalse(StillVideo.isImage("x.mp4"))
        assertFalse(StillVideo.isImage("x.jpg", "video/mp4"))
        assertTrue(StillVideo.newName().startsWith("still-"))
    }

    private fun video(name: String, len: Double) = Clip.new(name, len)

    @Test fun freezeFrameGoesBetweenTheHalves() {
        val a = video("a.mp4", 10.0)
        val b = video("b.mp4", 5.0)
        val p = Project(name = "p", clips = listOf(a, b))
        val still = a.freezeClip("still-F.mp4", 1920, 1080, 4.0)
        assertEquals(0.0, still.volume, 0.0)
        assertEquals(2.0, still.duration, 1e-9)
        val q = p.withFreezeFrame(a.id, 4.0, 4.0, still)!!
        assertEquals(4, q.clips.size)
        assertEquals(a.id, q.clips[0].id)
        assertEquals(4.0, q.clips[0].outPoint, 0.0)
        assertEquals(still.id, q.clips[1].id)
        assertEquals(4.0, q.clips[2].inPoint, 0.0)
        assertTrue(q.clips[2].id != a.id)
        assertEquals(b.id, q.clips[3].id)
        assertEquals(17.0, q.duration, 1e-9)
        // at the very start: before the clip; at the very end: after it
        val s = p.withFreezeFrame(a.id, 0.02, 0.02, still)!!
        assertEquals(still.id, s.clips[0].id)
        val e = p.withFreezeFrame(a.id, 9.99, 9.99, still)!!
        assertEquals(still.id, e.clips[1].id)
        assertEquals(3, e.clips.size)
        assertNull(p.withFreezeFrame(java.util.UUID.randomUUID(), 1.0, 1.0, still))
    }

    @Test fun freezeFrameInAStackJoinsItAndMovesLaterKeyframes() {
        val a = video("a.mp4", 10.0)
        val st = ClipStack(clipIDs = listOf(a.id), keyframes = listOf(
            cz.krechler.bombocut.model.Keyframe(t = 1.0, look = cz.krechler.bombocut.model.Look()),
            cz.krechler.bombocut.model.Keyframe(t = 6.0, look = cz.krechler.bombocut.model.Look())))
        val p = Project(name = "p", clips = listOf(a), stacks = listOf(st))
        val still = a.freezeClip("still-F.mp4", 100, 100, 4.0)
        val q = p.withFreezeFrame(a.id, 4.0, 4.0, still)!!
        assertEquals(3, q.stacks[0].clipIDs.size)
        assertTrue(still.id in q.stacks[0].clipIDs)
        assertEquals(listOf(1.0, 8.0), q.stacks[0].keyframes.map { it.t })
    }

    @Test fun defaultsStepLikeTheIPhone() {
        assertEquals(0.6, Defaults.stepped(0.5, 0.1, 0.1..2.0, up = true), 1e-9)
        assertEquals(0.1, Defaults.stepped(0.1, 0.1, 0.1..2.0, up = false), 1e-9)
        assertEquals(2.0, Defaults.stepped(2.0, 0.1, 0.1..2.0, up = true), 1e-9)
        assertEquals(2.5, Defaults.stepped(2.0, 0.5, 0.5..10.0, up = true), 1e-9)
        // off the grid: back onto it
        assertEquals(2.5, Defaults.stepped(2.2, 0.5, 0.5..10.0, up = true), 1e-9)
        assertEquals(StillVideo.defaultDuration, Defaults.stillLength, 0.0)
    }

    @Test fun importRemembersWhatCameIn() {
        val store = MemorySettings()
        val fp = ImportedFiles.fingerprint("00001.MTS", 1234, 1_700_000_000_500)!!
        assertEquals("00001.mts|1234|1700000000", fp)
        assertNull(ImportedFiles.fingerprint("a.mp4", 0, 1))
        assertNull(ImportedFiles.fingerprint(null, 10, 1))
        assertNull(ImportedFiles.existing(fp, store) { true })
        ImportedFiles.remember(fp, "A.mp4", store, now = 0.5)
        assertEquals("A.mp4", ImportedFiles.existing(fp, store) { true })
        // its copy is gone: not known any more
        assertNull(ImportedFiles.existing(fp, store) { false })
        assertTrue(ImportedFiles.isKnown("A.mp4", store))
        // the newest 3000 stay
        for (k in 0 until ImportedFiles.keep + 5) ImportedFiles.remember("f$k", "m$k", store, now = k.toDouble() + 1)
        assertNull(ImportedFiles.existing(fp, store) { true })
        assertNull(ImportedFiles.existing("f4", store) { true })
        assertEquals("m5", ImportedFiles.existing("f5", store) { true })
    }

    @Test fun pluralsFromTheStringsFile() {
        val json = """{"strings":{"Free trial: %lld days left":{"localizations":{"cs":{"variations":{"plural":{
            "one":{"stringUnit":{"state":"translated","value":"ještě %lld den"}},
            "few":{"stringUnit":{"state":"translated","value":"ještě %lld dny"}},
            "other":{"stringUnit":{"state":"translated","value":"ještě %lld dní"}}}}}}},
            "Done":{"localizations":{"cs":{"stringUnit":{"state":"translated","value":"Hotovo"}}}}}}"""
        val s = Strings.fromXcstrings(json, "cs")
        assertEquals("Hotovo", s.translate("Done"))
        assertEquals("ještě %lld dny", s.translate("Free trial: %lld days left#few"))
        assertEquals("ještě %lld dní", s.translate("Free trial: %lld days left#other"))
        assertEquals("few", pluralForm("cs", 3))
        assertEquals("other", pluralForm("cs", 5))
        assertEquals("one", pluralForm("cs", 1))
        assertEquals("other", pluralForm("en", 2))
    }

    @Test fun captionLanguagesSuggested() {
        assertEquals(setOf("en", "cs"), CaptionLanguage.suggestedSet("CZ"))
        assertEquals(setOf("en", "de"), CaptionLanguage.suggestedSet("aut"))
        assertEquals(setOf("en"), CaptionLanguage.suggestedSet("US"))
        assertEquals(setOf("en"), CaptionLanguage.suggestedSet(null))
        assertEquals("sk", CaptionLanguage.language("SK"))
        assertEquals("cs", CaptionLanguage.suggested("cs"))
        assertEquals("en", CaptionLanguage.suggested("ja"))
        cz.krechler.bombocut.model.Prefs.languages = setOf("sk", "cs")
        assertEquals(setOf("cs", "sk"), cz.krechler.bombocut.model.Prefs.languages)
        assertEquals("cs,sk", Defaults.store.string("captionLanguages"))
    }

    @Test fun batterySaver() {
        assertTrue(PowerSaver.defaultOn(4L shl 30))
        assertTrue(PowerSaver.defaultOn(6L shl 30))
        assertFalse(PowerSaver.defaultOn(8L shl 30))
        // unknown memory: off (Android without the number)
        assertFalse(PowerSaver.defaultOn(0))
        assertEquals(720, PowerSaver.previewShortSide(true))
        assertEquals(1080, PowerSaver.previewShortSide(false))
        PowerSaver.setting = false
        assertFalse(PowerSaver.setting)
    }
}
