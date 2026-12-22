package cz.krechler.bombocut

import cz.krechler.bombocut.model.*
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID
import kotlin.math.PI
import kotlin.math.abs

/** What iOS 1.5.2 stores and Android used to lose: placements between keyframes, spins, areas, Magic Mask, newer keys. */
class Ios152ModelTest {
    private val clipID = "11111111-2222-3333-4444-555555555555"
    private val layerID = "22222222-2222-3333-4444-555555555555"

    private fun project(clip: String = "", layer: String = "", more: String = "") = """{"id":"AAAAAAAA-0000-0000-0000-000000000001","name":"P","created":1,"modified":1,
        "canvas":{"ratioW":9,"ratioH":16},$more
        "clips":[{"id":"$clipID","mediaFile":"a.mp4","sourceDuration":3,"inPoint":0,"outPoint":3$clip}],
        "overlays":[{"id":"$layerID","kind":{"adjustment":{}},"start":0,"duration":2$layer}],"captionTracks":[]}"""

    private fun read(s: String) = BomboJson.decodeFromString(Project.serializer(), s)
    private fun save(p: Project, old: String): JsonObject =
        JsonKeep.merge(BomboJson.encodeToJsonElement(Project.serializer(), p), BomboJson.parseToJsonElement(old), Project.serializer().descriptor).jsonObject

    @Test fun placementBetweenKeyframesCarriesEverything() {
        val a = ClipTransform(scale = 1.0, stretchX = 1.0, anchorX = 0.0, tiltX = 0.0, depth = 0.0)
        val b = ClipTransform(scale = 4.0, stretchX = 4.0, anchorX = 0.4, tiltX = 1.0, tiltY = -0.6, roll = 2.0, perspective = 0.9, depth = 0.2, hideBack = true)
        val m = Look.lerp(Look(a), Look(b), 0.5).transform
        assertEquals(2.0, m.scale, 1e-9); assertEquals(2.0, m.sx, 1e-9)
        assertEquals(0.2, m.anchorX!!, 1e-9); assertEquals(0.5, m.tiltX!!, 1e-9); assertEquals(-0.3, m.tiltY!!, 1e-9)
        assertEquals(1.0, m.roll!!, 1e-9); assertEquals(0.7, m.perspective!!, 1e-9); assertEquals(0.1, m.depth!!, 1e-9)
        assertEquals(true, m.hideBack)
        // nothing set on either side stays unset
        val flat = Look.lerp(Look(ClipTransform(x = 0.0)), Look(ClipTransform(x = 1.0)), 0.5).transform
        assertNull(flat.stretchX); assertNull(flat.tiltX); assertNull(flat.perspective); assertFalse(flat.hasExtras)
    }

    @Test fun spinAreaAndDesqueezeRoundTrip() {
        val s = project(clip = ""","spinTrigger":{"times":[1.5,0.25],"seed":18446744073709551615},"desqueeze":1.33""",
                        layer = ""","area":{"shape":"ellipse","feather":0.4,"invert":true}""")
        val p = read(s)
        assertEquals(listOf(1.5, 0.25), p.clips[0].spinTrigger!!.times); assertEquals(ULong.MAX_VALUE, p.clips[0].spinTrigger!!.seed)
        assertEquals(1.33, p.clips[0].desqueeze!!, 0.0)
        assertEquals(AdjustArea(AdjustArea.Shape.ellipse, 0.4, true), p.overlays[0].area)
        val out = save(p, s)
        assertEquals("18446744073709551615", out["clips"]!!.jsonArray[0].jsonObject["spinTrigger"]!!.jsonObject["seed"].toString())
        assertEquals(p, read(out.toString()))
        // a shape from a newer app: no area, the project still opens
        assertNotNull(read(project(layer = ""","area":{"shape":"star"}""")).overlays[0])
    }

    @Test fun aSpinTurnsWholeTurnsAndComesBack() {
        val plan = SpinPlan(SpinTrigger(listOf(2.0), 42uL))
        val t = ClipTransform(scale = 1.2, tiltX = 0.1)
        assertEquals(t, plan.apply(t, 1.9)); assertEquals(t, plan.apply(t, 3.0))
        val mid = plan.apply(t, 2.5)
        assertTrue(mid.has3D)
        val k = SpinPlan.turns(42uL, 0)
        for (v in k) assertTrue(abs(v) == 1.0 || abs(v) == 2.0)
        assertEquals(0.1 + k[0] * PI, mid.tiltX!!, 1e-9)
    }

    @Test fun spinPhraseIsHeardHoweverItIsWritten() {
        fun w(vararg t: String) = t.mapIndexed { i, s -> CaptionWord(s, i * 0.3, i * 0.3 + 0.2) }
        assertEquals(1, SpinPhrase.starts(w("now", "spin", "that", "shit", "please")).size)
        assertEquals(0.9, SpinPhrase.starts(w("now", "spin", "that", "shit"))[0], 1e-9)
        assertEquals(1, SpinPhrase.starts(w("Spin", "dechit")).size)
        assertTrue(SpinPhrase.starts(w("spinning", "is", "fun")).isEmpty())
    }

    @Test fun aNewerKeyComesAlongToACopy() {
        val s = project(clip = ""","glow3000":{"a":1}""", layer = ""","hologram":true""")
        val p = read(s)
        // a duplicate and the second half of a cut have new ids
        val c = p.clips[0].copy(id = UUID.randomUUID(), inPoint = 1.0)
        val o = p.overlays[0].copy(id = UUID.randomUUID())
        val out = save(p.copy(clips = p.clips + c, overlays = p.overlays + o), s)
        for (x in out["clips"]!!.jsonArray) { assertTrue(x.jsonObject.containsKey("glow3000")); assertFalse(x.jsonObject.containsKey("extra")) }
        for (x in out["overlays"]!!.jsonArray) assertEquals(JsonPrimitive(true), x.jsonObject["hologram"])
    }

    @Test fun aNewerEffectValueStaysWithItsEffect() {
        val s = project(clip = ""","fx":{"kind":"vhs","vhs":{"intensity":0.5,"ghosts":0.3}},"moreFX":[{"kind":"wiggle","wiggle":{"amount":0.2,"swirl":1}}]""")
        val p = read(s)
        assertEquals(listOf(FXKind.vhs, FXKind.wiggle), p.clips[0].fxs.map { it.kind })
        // the other order, and one more in front
        val out = save(p.copy(clips = listOf(p.clips[0].withFXs(listOf(ClipFX.factory(FXKind.invertColor)) + p.clips[0].fxs.reversed()))), s)
        val more = out["clips"]!!.jsonArray[0].jsonObject["moreFX"]!!.jsonArray
        assertEquals("1", more[0].jsonObject["wiggle"]!!.jsonObject["swirl"].toString())
        assertEquals("0.3", more[1].jsonObject["vhs"]!!.jsonObject["ghosts"].toString())
        assertNull(out["clips"]!!.jsonArray[0].jsonObject["fx"]!!.jsonObject["vhs"]?.jsonObject?.get("ghosts"))
    }

    @Test fun magicMaskIsKeptAndNotOffered() {
        val s = project(clip = ""","mask":{"kind":"magic","blur":0.2,"magic":{"id":"X","frames":12}}""")
        val p = read(s)
        assertEquals(SubjectMask.Kind.magic, p.clips[0].mask!!.kind)
        assertFalse(SubjectMask.Kind.magic in SubjectMask.Kind.offered)
        val m = save(p.copy(name = "edited"), s)["clips"]!!.jsonArray[0].jsonObject["mask"]!!.jsonObject
        assertEquals("\"magic\"", m["kind"].toString()); assertEquals("12", m["magic"]!!.jsonObject["frames"].toString())
    }

    @Test fun anUnreadableAutoMixDoesNotHideTheProject() {
        val p = read(project(more = """"autoMix":{"settings":{},"sources":[{"id":"$clipID","isClip":true,"name":"a","guessed":"whisper","category":"whisper","span":{"start":0,"end":1},"before":1}],"ducks":[]},"""))
        assertNull(p.autoMix); assertEquals(1, p.clips.size)
    }

    @Test fun theCardIsFlatWithoutATurnAndSeenFromBehind() {
        assertNull(ClipTransform(perspective = 0.9).card(100.0, 100.0, 200.0, 200.0))
        val back = ClipTransform(tiltY = PI).card(100.0, 100.0, 200.0, 200.0)!!
        assertFalse(back.front)
        assertTrue(ClipTransform(tiltY = 0.4).card(100.0, 100.0, 200.0, 200.0)!!.front)
        // turned half around its upright axis the left side is on the right
        val (x, _) = back.apply(50.0, 100.0)
        assertEquals(150.0, x, 1e-6)
        // the top goes away with + tilt X: it gets narrower
        val q = ClipTransform(tiltX = 0.6).corners(100.0, 100.0, 200.0, 200.0)
        assertTrue(q[1].first - q[0].first < q[2].first - q[3].first)
        assertTrue(insideQuad(100.0, 100.0, q, 0.0)); assertFalse(insideQuad(5.0, 5.0, q, 0.0))
    }

    @Test fun rollingTheBallAndBack() {
        val t = Card3D.rolled(ClipTransform(), 40.0, 25.0, 120.0)
        val b = Card3D.rolled(t, -40.0, -25.0, 120.0)
        assertTrue(t.has3D); assertFalse(b.has3D)
    }

    @Test fun aDrawnAreaStartsAsHalfTheCanvas() {
        val o = Overlay(kind = OverlayKind.Adjustment, area = AdjustArea())
        assertTrue(o.hasDrawnArea)
        assertEquals(0.5, o.startDrawnArea().transform.scale, 0.0)
        val moved = o.copy(transform = ClipTransform(x = 0.2, scale = 0.7))
        assertEquals(moved, moved.startDrawnArea())
        val b = AdjustArea.box(ClipTransform(x = 0.25, y = -0.25, scale = 0.5, stretchX = 2.0), 1000.0, 2000.0)
        assertEquals(listOf(750.0, 500.0, 1000.0, 1000.0, 0.0), b.toList())
    }
}
