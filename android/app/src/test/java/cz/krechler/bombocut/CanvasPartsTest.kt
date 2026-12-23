package cz.krechler.bombocut

import cz.krechler.bombocut.engine.CanvasFX
import cz.krechler.bombocut.model.Effects
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The film effects of Adjust and the filters are drawn one after another, like on the iPhone. */
class CanvasPartsTest {
    @Test fun oneEffectIsOnePicture() {
        assertEquals(1, CanvasFX.parts(Effects(bloom = 0.5)).size)
        assertEquals(1, CanvasFX.parts(Effects()).size)
        // grain and the vignette only touch the pixel they are on
        assertEquals(1, CanvasFX.parts(Effects(vignette = 0.5, grain = 0.5)).size)
        assertEquals(1, CanvasFX.parts(Effects(bloom = 0.5, grain = 0.5)).size)
    }

    @Test fun aGlowStartsFromTheDarkenedPicture() {
        val p = CanvasFX.parts(Effects(vignette = 0.7, bloom = 0.6, grain = 0.2, exposure = 0.3))
        assertEquals(2, p.size)
        assertEquals(0.7, p[0].vignette, 0.0); assertEquals(0.0, p[0].bloom, 0.0)
        assertEquals(0.0, p[1].vignette, 0.0); assertEquals(0.6, p[1].bloom, 0.0); assertEquals(0.2, p[1].grain, 0.0)
    }

    @Test fun everythingInTheIPhonesOrder() {
        val e = Effects(texture = 0.1, clarity = -0.2, aberration = 0.3, vignette = 0.4, halation = 0.5, bloom = 0.6, grain = 0.7)
        val p = CanvasFX.parts(e)
        assertEquals(listOf("texture", "clarity", "aberration+vignette", "halation", "bloom+grain"), p.map { x ->
            listOf("texture" to x.texture, "clarity" to x.clarity, "aberration" to x.aberration, "vignette" to x.vignette, "halation" to x.halation,
                   "bloom" to x.bloom, "grain" to x.grain).filter { it.second != 0.0 }.joinToString("+") { it.first } })
        assertTrue(p.all { it.bloomSize == e.bloomSize && it.halationThreshold == e.halationThreshold })
    }
}
