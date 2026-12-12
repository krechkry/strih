package cz.krechler.bombocut

import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.CutStyle
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.DadcamResolution
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.InvertCut
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SlideInCut
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.int
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs

/** iOS 1.4 sessions 21 to 29: new effects, transitions and Curve Choppy are read like the iPhone; unknown ones never break a project. */
class NewKindsTest {
    private fun baseProject(): JsonObject {
        val f = File("../../shared/parity/projects.json")
        assumeTrue("fixtures not written yet", f.exists())
        val cases = Json.parseToJsonElement(f.readText()).jsonArray
        // a project with at least two clips
        return cases.map { Json.parseToJsonElement(it.jsonObject["input"]!!.jsonPrimitive.content).jsonObject }
            .first { (it["clips"] as? JsonArray)?.size ?: 0 >= 2 }
    }

    private fun withClip(p: JsonObject, i: Int, change: (MutableMap<String, JsonElement>) -> Unit): JsonObject {
        val clips = p["clips"]!!.jsonArray.toMutableList()
        val c = clips[i].jsonObject.toMutableMap().also(change)
        clips[i] = JsonObject(c)
        return JsonObject(p + ("clips" to JsonArray(clips)))
    }

    @Test fun unknownEffectAndTransitionNeverBreakAProject() {
        var p = baseProject()
        p = withClip(p, 0) { it["fx"] = Json.parseToJsonElement("""{"kind":"hologram","hologram":{"x":1}}""") }
        p = withClip(p, 1) { it["cut"] = Json.parseToJsonElement("""{"kind":"slideLeft","duration":0.5,"handles":true,"style":{"kind":"portal"}}""") }
        val proj = BomboJson.decodeFromJsonElement(Project.serializer(), p)
        assertNull(proj.clips[0].fx)
        val cut = proj.clips[1].cut!!
        assertNull(cut.style)
        assertEquals(cz.krechler.bombocut.model.MotionAnim.slideLeft, cut.kind)
    }

    @Test fun newEffectsAndTransitionsRoundTrip() {
        var p = baseProject()
        p = withClip(p, 0) { it["fx"] = Json.parseToJsonElement("""{"kind":"dadcam","dadcam":{"strength":0.5,"resolution":240,"color":"neutral"}}""") }
        p = withClip(p, 1) { it["cut"] = Json.parseToJsonElement("""{"kind":"fade","duration":0.5,"handles":true,"snap":0.9,"shutter":90,"style":{"kind":"subjectSlide","slideIn":{"from":"top"}}}""") }
        val proj = BomboJson.decodeFromJsonElement(Project.serializer(), p)
        val fx = proj.clips[0].fx!!
        assertEquals(FXKind.dadcam, fx.kind)
        assertEquals(DadcamResolution.r240, fx.dadcamSettings.resolution)
        assertEquals(0.5, fx.dadcamSettings.strength, 1e-9)
        val cut = proj.clips[1].cut!!
        assertEquals(CutStyleKind.subjectSlideDown, cut.style!!.kind)
        assertEquals(cz.krechler.bombocut.model.SlideEdge.top, cut.style!!.slideInSettings.from)
        assertEquals(0.9, cut.snapAmount, 1e-9)
        assertEquals(90.0, cut.shutterAngle, 1e-9)
        // written back the iPhone way: resolution as a number
        val out = BomboJson.encodeToJsonElement(Project.serializer(), proj)
        assertEquals(240, out.jsonObject["clips"]!!.jsonArray[0].jsonObject["fx"]!!.jsonObject["dadcam"]!!.jsonObject["resolution"]!!.jsonPrimitive.int)
        assertEquals(proj, BomboJson.decodeFromJsonElement(Project.serializer(), out))
        for (k in FXKind.entries) assertEquals(k, ClipFX.factory(k).kind)
        for (k in CutStyleKind.entries) assertEquals(k, CutStyle.factory(k).kind)
    }

    @Test fun curveChoppyLikeTheIPhone() {
        // saved before Smooth / Choppy: a drawn curve stays Smooth, anything else becomes Choppy
        val old = BomboJson.decodeFromString(CropRect.serializer(), """{"kind":"curve","points":[{"x":0.1,"y":0.1},{"x":0.9,"y":0.1},{"x":0.5,"y":0.9}]}""")
        assertEquals(false, old.choppy)
        assertEquals(true, BomboJson.decodeFromString(CropRect.serializer(), """{"kind":"rect"}""").choppy)
        assertEquals(true, CropRect().choppy)
        val kept = BomboJson.decodeFromString(CropRect.serializer(), """{"kind":"curve","choppy":true,"points":[{"x":0.1,"y":0.1},{"x":0.9,"y":0.1},{"x":0.5,"y":0.9}]}""")
        assertEquals(true, kept.choppy)
    }

    @Serializable data class InvertCase(val settings: InvertCut, val length: Double, val locals: List<Double>, val into: List<Boolean>,
                                        val negative: List<Double>, val window: List<Double>)
    @Serializable data class SlideCase(val settings: SlideInCut, val ps: List<Double>, val dx: List<Double>, val dy: List<Double>, val fill: List<Double>)
    @Serializable data class Fixture(val minNegativeSeconds: Double, val inverts: List<InvertCase>, val slides: List<SlideCase>)

    @Test fun invertedFrameAndSubjectSlideTimeLikeTheIPhone() {
        val f = File("../../shared/parity/transitions.json")
        assumeTrue("fixtures not written yet", f.exists())
        val fx = BomboJson.decodeFromString(Fixture.serializer(), f.readText())
        assertEquals(fx.minNegativeSeconds, InvertCut.minSeconds, 1e-12)
        for (c in fx.inverts) {
            val (a, b) = c.settings.window(c.length)
            assertEquals(c.window[0], a, 1e-9); assertEquals(c.window[1], b, 1e-9)
            c.locals.forEachIndexed { i, t ->
                val (into, neg) = c.settings.phase(t, c.length)
                assertEquals("into at $t", c.into[i], into)
                assertEquals("negative at $t", c.negative[i], neg, 1e-9)
            }
        }
        for (c in fx.slides) c.ps.forEachIndexed { i, p ->
            val pose = c.settings.pose(p)
            assertEquals("dx at $p", c.dx[i], pose.dx, 1e-6)
            assertEquals("dy at $p", c.dy[i], pose.dy, 1e-6)
            assertEquals("fill at $p", c.fill[i], pose.fill, 1e-6)
        }
    }
}

class CurveChoppyMaskTest {
    @Test fun choppyKeepsTheStraightEdgesSmoothBulges() {
        val tri = listOf(cz.krechler.bombocut.model.CropPoint(0.2, 0.2), cz.krechler.bombocut.model.CropPoint(0.8, 0.2), cz.krechler.bombocut.model.CropPoint(0.5, 0.8))
        val w = 100; val h = 100
        val choppy = cz.krechler.bombocut.model.CropCurve.mask(tri, 0.0, false, w, h, choppy = true)
        val smooth = cz.krechler.bombocut.model.CropCurve.mask(tri, 0.0, false, w, h, choppy = false)
        // just above the top edge: outside the triangle, inside the rounded line through the corners
        assertEquals(0f, choppy[15 * w + 50])
        assertEquals(1f, smooth[15 * w + 50])
        // inside, next to a corner: the triangle keeps it
        assertEquals(1f, choppy[23 * w + 25])
    }
}

class AutotuneKeptTest {
    @Test fun autotuneFromTheIPhoneIsKept() {
        val raw = """{"denoise":0.5,"mixIntensity":0.6,"autotune":{"strength":0.8,"speed":1,"key":{"tonic":9,"minor":true}}}"""
        val fx = BomboJson.decodeFromString(cz.krechler.bombocut.model.SpeechFX.serializer(), raw)
        assertEquals(0.8, fx.autotune!!.strength, 1e-9)
        assertEquals(cz.krechler.bombocut.model.MusicKey(9, true), fx.autotune!!.key)
        val back = BomboJson.decodeFromJsonElement(cz.krechler.bombocut.model.SpeechFX.serializer(),
            BomboJson.encodeToJsonElement(cz.krechler.bombocut.model.SpeechFX.serializer(), fx))
        assertEquals(fx, back)
    }
}
