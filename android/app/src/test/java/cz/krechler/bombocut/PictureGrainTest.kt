package cz.krechler.bombocut

import cz.krechler.bombocut.engine.PictureFX
import cz.krechler.bombocut.model.Effects
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The grain on a picture layer moves (iOS EffectsRenderer.canvas makes a new grain every frame). */
class PictureGrainTest {
    private val gray = IntArray(16 * 16) { 0xFF808080.toInt() }

    @Test fun patternsTakeTurns() {
        val seen = (0 until 30).map { PictureFX.grainPattern(it / 30.0) }
        assertEquals(PictureFX.grainPatterns, seen.toSet().size)
        assertNotEquals(PictureFX.grainPattern(0.0), PictureFX.grainPattern(1 / 30.0))
    }

    @Test fun grainApartFromTheRest() {
        val (rest, grain) = PictureFX.split(Effects(grain = 0.5, grainSize = 0.2, vignette = 0.3))
        assertEquals(0.0, rest.grain, 0.0)
        assertEquals(0.3, rest.vignette, 0.0)
        assertEquals(0.5, grain!!.grain, 0.0)
        assertEquals(0.2, grain.grainSize, 0.0)
        assertFalse(grain.vignette > 0)
        assertTrue(grain.hasCanvasFX)
        assertNull(PictureFX.split(Effects(vignette = 0.3)).second)
    }

    @Test fun eachPatternDiffers() {
        val e = Effects(grain = 1.0, grainSize = 1.0)
        val a = PictureFX.apply(gray, 16, 16, e, seed = 0)
        val b = PictureFX.apply(gray, 16, 16, e, seed = 1)
        assertFalse(a.contentEquals(b))
        assertTrue("same pattern, same grain", a.contentEquals(PictureFX.apply(gray, 16, 16, e, seed = 0)))
    }
}
