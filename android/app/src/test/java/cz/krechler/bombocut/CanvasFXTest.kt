package cz.krechler.bombocut

import cz.krechler.bombocut.engine.CanvasFX
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FilterEffects
import cz.krechler.bombocut.model.FilterFX
import cz.krechler.bombocut.model.LookFilter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Lens and film effects (iOS EffectsRenderer.canvas, FilterRenderer.effects). */
class CanvasFXTest {
    @Test fun filtersBringTheirGrainAndVignette() {
        val e = FilterEffects.effects(Effects(vignette = 0.1), LookFilter("bwVintage", strength = 0.5))
        assertEquals(0.225, e.grain, 1e-9)
        assertEquals(0.5, e.grainSize, 1e-9)
        assertEquals(0.225, e.vignette, 1e-9)
        assertEquals(0.175, e.halation, 1e-9)
        // the clip's own stronger vignette wins
        assertEquals(0.4, FilterEffects.effects(Effects(vignette = 0.4), LookFilter("coolNight")).vignette, 1e-9)
        // changed in the filter's own Adjust menu
        assertEquals(0.7, FilterEffects.effects(Effects(), LookFilter("vivid", fx = FilterFX(grain = 0.7))).grain, 1e-9)
        // a filter without film effects, or none: nothing changes
        assertEquals(Effects(), FilterEffects.effects(Effects(), LookFilter("vivid")))
        assertEquals(Effects(), FilterEffects.effects(Effects(), null))
        assertTrue(FilterEffects.effects(Effects(), LookFilter("retro")).hasCanvasFX)
    }

    @Test fun savedLooksAddClarityAndKeepTheStronger() {
        val o = Effects(clarity = 0.6, texture = -0.4, bloom = 0.8, bloomSize = 0.7, aberration = 0.2)
        val m = FilterEffects.merged(Effects(clarity = 0.6, bloom = 0.9), o, 0.5)
        assertEquals(0.9, m.clarity, 1e-9)
        assertEquals(-0.2, m.texture, 1e-9)
        assertEquals(0.9, m.bloom, 1e-9)
        assertEquals(0.1, m.aberration, 1e-9)
    }

    @Test fun sizesFollowTheShortSide() {
        val k = CanvasFX.halationKnee(0.5)
        assertEquals(0.55, k[0], 1e-9)
        assertEquals(0.55 + 0.45 * 0.2 / 0.45, k[1], 1e-9)
        assertEquals(0.15, CanvasFX.halationKnee(0.0)[0], 1e-9)
        assertEquals(1080 * (0.0007 + 0.0053 * 0.4), CanvasFX.grainCell(0.4, 1080.0), 1e-9)
        assertEquals(0.5, CanvasFX.grainCell(0.0, 100.0), 1e-9)
        assertEquals(1080 * 0.03, CanvasFX.bloomRadius(0.4, 1080.0), 1e-9)
        assertNull(CanvasFX.effect(Effects()))
    }
}
