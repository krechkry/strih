package cz.krechler.bombocut

import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.FXMemory
import cz.krechler.bombocut.model.GaussianBlurFX
import cz.krechler.bombocut.model.InvertColorFX
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.HoldFrames
import cz.krechler.bombocut.model.WiggleFX
import cz.krechler.bombocut.model.WiggleNoise
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** Wiggle, Gaussian Blur and Invert Color (iOS 1.5.2, Tests/WiggleFXTests, GaussianBlurFXTests, InvertColorFXTests): the
 *  settings, the numbers and the noise. The pictures are drawn on the GPU: not here. */
class FrameLooksFXTest {
    private fun read(json: String) = BomboJson.decodeFromString(ClipFX.serializer(), json)
    private fun again(fx: ClipFX) = read(BomboJson.encodeToString(ClipFX.serializer(), fx))

    private fun fitsEverywhere(k: FXKind, title: String) {
        assertEquals(title, k.title)
        assertTrue(k in FXKind.offered); assertTrue(k.onWholeFrame); assertTrue(k.fitsStack)
        for (o in listOf(OverlayKind.Adjustment, OverlayKind.Text("Hi"), OverlayKind.Image("x.png"))) assertTrue("$o", k.fits(Overlay(kind = o)))
    }

    // MARK: Wiggle

    @Test fun reachIsAPartOfTheShortSide() {
        val w = WiggleFX()
        assertEquals(2 * w.reach(1080.0), w.reach(2160.0), 1e-9)
        assertEquals(86.4, WiggleFX(amount = 1.0).reach(1080.0), 1e-9)
        assertEquals(0.0, WiggleFX(amount = 0.0).reach(1080.0), 0.0)
        assertEquals(0.0, WiggleFX(amount = Double.NaN).reach(1080.0), 0.0)
        assertTrue(WiggleFX(amount = 0.2).reach(1080.0) < WiggleFX(amount = 0.6).reach(1080.0))
        // the default is a gentle hand made wobble: at most about 14 px on a 1080 picture, most pixels a few
        assertEquals(14.2, w.reach(1080.0), 0.2)
        // the waves too: from a fine shimmer to big slow waves, a part of the short side
        assertEquals(2 * w.wavelength(1080.0), w.wavelength(2160.0), 1e-9)
        assertEquals(15.0, WiggleFX(size = 0.0).wavelength(1000.0), 1e-9)
        assertEquals(600.0, WiggleFX(size = 1.0).wavelength(1000.0), 1e-9)
        // Speed 0 holds still
        assertEquals(0.0, WiggleFX(speed = 0.0).rate, 0.0)
        assertEquals(6.0, WiggleFX(speed = 1.0).rate, 1e-9)
    }

    @Test fun timeIsSecondsNotFrames() {
        assertEquals(1f, WiggleNoise.phase(0.5, 2.0), 1e-6f)
        // still: always the same spot
        assertEquals(0f, WiggleNoise.phase(3.0, 0.0), 0f)
        assertEquals(0f, WiggleNoise.phase(Double.NaN, 1.0), 0f)
        // a long video stays in small numbers
        assertTrue(WiggleNoise.phase(3600.0, 6.0) < WiggleNoise.period)
    }

    @Test fun seedIsFixedPerName() {
        val a = WiggleFX.seed("clip 6D3F1C2A-1111-2222-3333-444455556666")
        assertEquals(a, WiggleFX.seed("clip 6D3F1C2A-1111-2222-3333-444455556666"))
        assertEquals((2_166_136_261L % 251).toInt(), WiggleFX.seed(""))
        val many = (0 until 40).map { WiggleFX.seed("layer $it") }.toSet()
        assertTrue(many.size > 30)                 // different clips wiggle their own way
        assertTrue(many.all { it in 0 until 251 })
        // the name is written like iOS writes it: the same wiggle on both phones
        assertEquals("clip 6D3F1C2A-1111-2222-3333-444455556666", WiggleFX.key("clip", java.util.UUID.fromString("6d3f1c2a-1111-2222-3333-444455556666")))
    }

    @Test fun noiseIsTheSameForTheSameSeedAndSmooth() {
        var others = 0; var step = 0f
        for (i in 0 until 200) {
            val x = (i % 20) * 0.37f; val y = (i / 20) * 0.53f; val z = i * 0.11f
            val a = WiggleNoise.offset(x, y, z, 17)
            assertEquals(a, WiggleNoise.offset(x, y, z, 17))
            if (abs(a.first - WiggleNoise.offset(x, y, z, 18).first) > 0.01) others++
            assertTrue(abs(a.first) <= 1 && abs(a.second) <= 1)
            // a hundredth of a cell further: hardly a change (no jumps in the picture)
            val d = WiggleNoise.offset(x + 0.01f, y, z + 0.01f, 17)
            step = maxOf(step, abs(d.first - a.first), abs(d.second - a.second))
        }
        assertTrue(others > 150)
        assertTrue("$step", step < 0.06f)
        // sideways and up are not the same move
        WiggleNoise.offset(3.3f, 1.7f, 2.2f, 5).let { assertNotEquals(it.first, it.second) }
    }

    @Test fun timeRepeatsSeamlessly() {
        for (i in 0 until 20) {
            val x = i * 0.71f; val y = i * 0.29f
            val start = WiggleNoise.offset(x, y, 0f, 9); val end = WiggleNoise.offset(x, y, WiggleNoise.period, 9)
            assertEquals(start.first, end.first, 1e-4f); assertEquals(start.second, end.second, 1e-4f)
            assertEquals(end.first, WiggleNoise.offset(x, y, WiggleNoise.period - 0.001f, 9).first, 0.02f)
        }
    }

    @Test fun wiggleIsSavedAndOffered() {
        val fx = ClipFX.factory(FXKind.wiggle)
        assertEquals(WiggleFX(hold = HoldFrames.usual), fx.wiggleSettings)       // a new one is stop motion
        fx.copy(wiggle = fx.wiggleSettings.copy(size = 0.9)).let { assertEquals(it, again(it)) }
        // one saved before Hold frames was there flows smoothly
        assertEquals(WiggleFX(hold = 0), read("""{"kind":"wiggle","wiggle":{}}""").wiggleSettings)
        fitsEverywhere(FXKind.wiggle, "Wiggle")
        // last used before Hold frames was there: its other settings and stop motion; set to flow on purpose it stays so
        val read = FXMemory.read; val write = FXMemory.write
        try {
            val kept = HashMap<String, String>()
            FXMemory.read = { kept[it] }; FXMemory.write = { k, v -> kept[k] = v }
            kept["fxLast.wiggle"] = """{"kind":"wiggle","wiggle":{"amount":0.4,"size":0.2,"speed":0.7}}"""
            assertEquals(WiggleFX(0.4, 0.2, 0.7, HoldFrames.usual), ClipFX.remembered(FXKind.wiggle).wiggleSettings)
            ClipFX(FXKind.wiggle, wiggle = WiggleFX(amount = 0.4)).remember()
            assertTrue(ClipFX.remembered(FXKind.wiggle).wiggleSettings.isSmooth)
        } finally { FXMemory.read = read; FXMemory.write = write }
    }

    // MARK: Gaussian Blur

    @Test fun sliderToSigma() {
        assertEquals(0.0, GaussianBlurFX(0.0).sigma(1080.0), 0.0)
        assertEquals(43.2, GaussianBlurFX(1.0).sigma(1080.0), 1e-9)
        val low = GaussianBlurFX(0.25).sigma(1080.0); val mid = GaussianBlurFX(0.5).sigma(1080.0)
        assertTrue(low > 0); assertTrue(low * 2 < mid)       // gentle at the bottom
        assertEquals(0.0, GaussianBlurFX(Double.NaN).sigma(1080.0), 0.0)
    }

    @Test fun gaussianBlurIsSavedAndOffered() {
        ClipFX.factory(FXKind.gaussianBlur).copy(gaussian = GaussianBlurFX(0.8)).let { assertEquals(it, again(it)) }
        assertEquals(0.4, read("""{"kind":"gaussianBlur","gaussian":{}}""").gaussianSettings.amount, 0.0)
        fitsEverywhere(FXKind.gaussianBlur, "Gaussian Blur")
    }

    // MARK: Invert Color

    @Test fun invertColorIsSavedAndOffered() {
        val fx = ClipFX.factory(FXKind.invertColor)
        assertEquals(InvertColorFX(true, true, true), fx.invertSettings)   // all at first
        fx.copy(invert = InvertColorFX(green = false)).let { assertEquals(it, again(it)) }
        assertEquals(InvertColorFX(), read("""{"kind":"invertColor","invert":{}}""").invertSettings)
        assertTrue(InvertColorFX(red = false, green = false).any)
        assertEquals(false, InvertColorFX(false, false, false).any)        // none: the picture as it was
        fitsEverywhere(FXKind.invertColor, "Invert Color")
    }
}
