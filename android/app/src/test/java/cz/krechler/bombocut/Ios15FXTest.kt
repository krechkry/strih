package cz.krechler.bombocut

import cz.krechler.bombocut.engine.BokehEffect
import cz.krechler.bombocut.engine.CensorEffect
import cz.krechler.bombocut.model.BokehBlades
import cz.krechler.bombocut.model.BokehParams
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.CensorAreaTrack
import cz.krechler.bombocut.model.CensorArea
import cz.krechler.bombocut.model.CensorBox
import cz.krechler.bombocut.model.CensorEyes
import cz.krechler.bombocut.model.CensorFX
import cz.krechler.bombocut.model.CensorTrackState
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.DadcamResolution
import cz.krechler.bombocut.model.EyeSample
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.FXStack
import cz.krechler.bombocut.model.HeliosFX
import cz.krechler.bombocut.model.LensBlurFX
import cz.krechler.bombocut.model.LowQualityLook
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.TrackSample
import cz.krechler.bombocut.model.steps
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Assert.assertFalse
import org.junit.Test

/** iOS 1.5 effects on Android: what iOS stores (fx + moreFX, Censor as "mosaic"), the numbers behind the new looks. */
class Ios15FXTest {
    private val clipJson = """{"id":"0E2B7E5C-6A1F-4C0B-9A55-111111111111","mediaFile":"a.mp4","sourceDuration":4,
        "fx":{"kind":"mosaic","mosaic":{"blockSize":0.5,"style":"blur","area":"ellipse","box":{"x":0.1,"y":0.2,"w":0.3,"h":0.4},"feather":0.3}},
        "moreFX":[{"kind":"lowQuality","lowQuality":{"pixelation":0.8}},{"kind":"hologram"},{"kind":"lensBlur","lens":{"blades":0,"useSubject":true,"subject":"subject"}},
                  {"kind":"helios"},{"kind":"lowQuality"}]}"""

    @Test fun readsTheStackLikeIos() {
        val c = BomboJson.decodeFromString(Clip.serializer(), clipJson)
        // the unknown one is left out, the rest still open, one of each kind
        assertEquals(listOf(FXKind.censor, FXKind.lowQuality, FXKind.lensBlur, FXKind.helios), c.fxs.map { it.kind })
        val censor = c.fxs[0].censorSettings
        assertEquals(CensorArea.ellipse, censor.area); assertEquals(0.3, censor.box.w, 0.0); assertEquals(0.5, censor.blockSize, 0.0)
        assertEquals(0.8, c.fxs[1].lowQualitySettings.pixelation, 0.0)
        assertEquals(0.4, c.fxs[1].lowQualitySettings.colorLoss, 0.0)   // the rest from the factory
        assertEquals(BokehBlades.round, c.fxs[2].lensSettings.blades)
        assertEquals(cz.krechler.bombocut.model.BokehSubject.subject, c.fxs[2].bokeh!!.subject)
        // written back the iOS way: Censor is still "mosaic", the first in fx, the rest in moreFX
        val out = BomboJson.encodeToString(Clip.serializer(), c)
        assertTrue(out.contains("\"fx\":{\"kind\":\"mosaic\",\"mosaic\":{"))
        assertTrue(out.contains("\"moreFX\":[{\"kind\":\"lowQuality\""))
        assertEquals(c.fxs, BomboJson.decodeFromString(Clip.serializer(), out).fxs)
        // one effect: saved exactly as before (no moreFX)
        val one = c.withFXs(listOf(ClipFX.factory(FXKind.vhs)))
        assertNull(one.moreFX)
        assertFalse(BomboJson.encodeToString(Clip.serializer(), one).contains("moreFX"))
    }

    @Test fun onlyTheBarIsCensorBar() {
        val j = """{"mediaFile":"a.mp4","sourceDuration":2,"fx":{"kind":"mosaic","mosaic":{"area":"none","eyes":true}}}"""
        assertEquals(FXKind.censorBar, BomboJson.decodeFromString(Clip.serializer(), j).fx!!.kind)
        val k = """{"mediaFile":"a.mp4","sourceDuration":2,"fx":{"kind":"mosaic","mosaic":{"area":"none","eyes":true,"faces":true}}}"""
        assertEquals(FXKind.censor, BomboJson.decodeFromString(Clip.serializer(), k).fx!!.kind)
        val bar = ClipFX.factory(FXKind.censorBar)
        assertTrue(bar.censorRendered!!.eyes); assertEquals(CensorArea.none, bar.censorRendered!!.area)
    }

    @Test fun layersKeepTheirStack() {
        val text = Overlay(kind = OverlayKind.Text("Hi"), start = 0.0, duration = 2.0)
            .withFXs(listOf(ClipFX.factory(FXKind.lowQuality), ClipFX.factory(FXKind.lensBlur), ClipFX.factory(FXKind.cameraShake)))
        // a text takes Low Quality and the shake, not the lens blurs (iOS fits)
        assertEquals(listOf(FXKind.lowQuality, FXKind.cameraShake), text.shownFXs.map { it.kind })
        val back = BomboJson.decodeFromString(Overlay.serializer(), BomboJson.encodeToString(Overlay.serializer(), text))
        assertEquals(text.fxs, back.fxs)
    }

    @Test fun stackRulesLikeIos() {
        val all = listOf(ClipFX.factory(FXKind.slowShutter), ClipFX.factory(FXKind.stopMotion))
        assertEquals(8.0, all.steps!!.fps, 0.0)   // the first time effect plays
        assertNotNull(FXStack.warning(all))
        assertNull(FXStack.warning(listOf(ClipFX.factory(FXKind.vhs))))
        assertNotNull(FXStack.warning(listOf(ClipFX.factory(FXKind.dadcam), ClipFX.factory(FXKind.slowShutter))))
        // joined keeps one of each kind
        assertEquals(1, FXStack.joined(ClipFX.factory(FXKind.vhs), listOf(ClipFX.factory(FXKind.vhs))).size)
    }

    @Test fun dadcamSliderSteps() {
        assertEquals(listOf(144, 240, 360, 480, 576, 720), DadcamResolution.entries.map { it.lines })
        assertEquals(DadcamResolution.r144, DadcamResolution.snapped(-3.0))
        assertEquals(DadcamResolution.r576, DadcamResolution.snapped(3.6))
        assertEquals(DadcamResolution.r720, DadcamResolution.snapped(9.0))
        assertEquals(DadcamResolution.r360, DadcamResolution.snapped(Double.NaN))
        val j = """{"kind":"dadcam","dadcam":{"resolution":576}}"""
        assertEquals(DadcamResolution.r576, BomboJson.decodeFromString(ClipFX.serializer(), j).dadcamSettings.resolution)
        assertEquals(2, DadcamResolution.r360.step)
    }

    @Test fun lowQualityNumbers() {
        assertEquals(1080.0, LowQualityLook.lines(0.0), 1e-9)
        assertEquals(48.0, LowQualityLook.lines(1.0), 1e-9)
        assertEquals(64.0, LowQualityLook.levels(0.0), 0.0)
        assertEquals(5.0, LowQualityLook.levels(1.0), 0.0)
        assertEquals(1.0, LowQualityLook.workScale(0.0, 1080.0), 0.0)
        assertEquals(48.0 / 1080, LowQualityLook.workScale(1.0, 1080.0), 1e-12)
        assertEquals(9.0, LowQualityLook.blurRadius(1.0, 1080.0), 1e-12)
        assertTrue(cz.krechler.bombocut.model.LowQualityFX(0.0, 0.0, 0.0, 0.0, 0.0).isOff)
    }

    @Test fun bokehNumbers() {
        assertEquals(0.0, BokehParams.radius(0.0), 0.0)
        assertEquals(0.05, BokehParams.radius(1.0), 1e-12)
        val l = LensBlurFX().params
        assertEquals(6, l.blades); assertNull(l.subject)
        val h = HeliosFX().params
        assertTrue(h.helios); assertEquals(BokehParams.radius(0.6) * 1.5, h.radius, 1e-12)
        assertEquals(0.6, h.size(0.0), 1e-12); assertEquals(1.0, h.size(1.0), 1e-12)
        assertEquals(1.0 to 1.0, l.catsEye(0.7))
        assertTrue(h.catsEye(1.0).first < 1.0)
        assertEquals(1.0, BokehEffect.workScale(5.0, 10), 0.0)
        assertEquals(18.0 / 100, BokehEffect.workScale(100.0, 10), 1e-12)
    }

    @Test fun censorAreaFollowsTheTrack() {
        val box = CensorBox(0.4, 0.4, 0.2, 0.2)
        val tr = CensorAreaTrack("a.mp4", 0.0, 2.0, 0.0, box, listOf(TrackSample(0.0, 0.5, 0.5, 0.2, 0.2), TrackSample(2.0, 0.7, 0.5, 0.4, 0.4)))
        val c = CensorFX(area = CensorArea.rect, box = box, track = true, areaTrack = tr)
        val at1 = c.areaBox(1.0, "a.mp4")
        assertEquals(0.6, at1.midX, 1e-9); assertEquals(0.2, at1.w, 1e-9)   // keeps its size unless Grow is on
        assertEquals(0.3, c.copy(scale = true).areaBox(1.0, "a.mp4").w, 1e-9)
        assertEquals(0.5, c.areaBox(1.0, "b.mp4").midX, 1e-9)   // another file: where it was drawn
        assertEquals(CensorTrackState.ready, c.areaState("a.mp4", 0.0, 2.0))
        assertEquals(CensorTrackState.stale, c.areaState("a.mp4", 0.0, 3.0))
        assertEquals(CensorTrackState.stale, c.copy(box = CensorBox()).areaState("a.mp4", 0.0, 2.0))
        assertEquals(2.0, CensorEffect.blurSigma(100.0, 0.0), 0.0)
    }

    @Test fun eyeBarAlongTheEyes() {
        val e = EyeSample(0.0, 0.4, 0.5, 0.6, 0.5)
        val b = CensorEyes.bar(e, 1000.0, 1000.0, 0.0, 0.0)
        assertEquals(500.0, b.cx, 1e-9); assertEquals(320.0, b.length, 1e-9); assertEquals(60.0, b.thickness, 1e-9); assertEquals(0.0, b.angle, 1e-9)
        // the same bar whichever eye is "left"
        assertEquals(b, CensorEyes.bar(EyeSample(0.0, 0.6, 0.5, 0.4, 0.5), 1000.0, 1000.0, 0.0, 0.0))
        val paths = CensorEyes.link(listOf(0.0 to listOf(e), 0.1 to listOf(e.copy(lx = 0.41, rx = 0.61)), 0.2 to listOf(EyeSample(0.0, 0.1, 0.1, 0.15, 0.1))))
        assertEquals(2, paths.size)
    }

    @Test fun aStickerFromTheIphoneKeepsTheProjectOpen() {
        val j = """{"name":"s","clips":[],"overlays":[{"id":"0E2B7E5C-6A1F-4C0B-9A55-222222222222","kind":{"sticker":{"_0":"meme.deadpan","color":{"r":0.9,"g":1,"b":0.35,"a":1}}},"start":0,"duration":2}]}"""
        val p = BomboJson.decodeFromString(cz.krechler.bombocut.model.Project.serializer(), j)
        assertEquals(1, p.overlays.size)
        assertEquals("The green guy", p.overlays[0].title)
        assertFalse(p.overlays[0].isMedia)
        val out = BomboJson.encodeToString(cz.krechler.bombocut.model.Project.serializer(), p)
        assertTrue(out.contains("\"sticker\":{\"_0\":\"meme.deadpan\""))
    }
}
