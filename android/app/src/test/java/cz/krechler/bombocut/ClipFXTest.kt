package cz.krechler.bombocut

import cz.krechler.bombocut.engine.MosaicEffect
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.CameraShakeFX
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.MosaicFX
import cz.krechler.bombocut.model.ShakeMotion
import cz.krechler.bombocut.model.ShakeStyle
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** Effects (iOS ClipFX.swift, FXRenderer): the shake's motion, the mosaic's block, what a clip stores. */
class ClipFXTest {
    @Test fun shakeMovesWithinItsRangeAndRepeatsPerSeed() {
        val s = CameraShakeFX()
        var most = 0.0
        for (k in 0..300) { val o = ShakeMotion.offset(s, k / 30.0); most = maxOf(most, abs(o.x), abs(o.y)) }
        assertTrue(most > 0.002 && most <= 0.025 * 0.4 + 1e-9)
        assertEquals(ShakeMotion.offset(s, 1.3), ShakeMotion.offset(s, 1.3))
        assertNotEquals(ShakeMotion.offset(s, 1.3), ShakeMotion.offset(s.copy(seed = 2), 1.3))
        // nothing at zero intensity, a hit dies away
        assertEquals(0.0, ShakeMotion.offset(s.copy(intensity = 0.0), 1.0).x, 0.0)
        val hit = s.copy(style = ShakeStyle.impact, intensity = 1.0)
        assertTrue(abs(ShakeMotion.offset(hit, 0.02).x) + abs(ShakeMotion.offset(hit, 0.03).x) >
                   abs(ShakeMotion.offset(hit, 0.95).x) + abs(ShakeMotion.offset(hit, 0.96).x))
        // the zoom hides the edges, off when asked
        assertTrue(ShakeMotion.zoom(s, 9.0 / 16) > 1.0)
        assertEquals(1.0, ShakeMotion.zoom(s.copy(autoZoom = false), 9.0 / 16), 0.0)
        assertEquals(ClipTransform(), ShakeMotion.shaken(ClipTransform(), s.copy(intensity = 0.0, autoZoom = false), 1.0, 1.0))
    }

    @Test fun seedPhaseLikeSwift() {
        // Swift 64-bit wrap: positive, below 2 pi
        for (k in 0..20) assertTrue(ShakeMotion.phase(1, k) in 0.0..(2 * Math.PI))
    }

    @Test fun mosaicBlockAndStorage() {
        assertEquals(1080 * (0.006 + 0.074 * 0.3), MosaicEffect.block(1080, MosaicFX()).toDouble(), 1e-3)
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 2.0, fx = ClipFX.factory(FXKind.cameraShake))
        val json = BomboJson.encodeToString(Clip.serializer(), c)
        assertTrue(json.contains("\"fx\":{\"kind\":\"cameraShake\""))
        assertEquals(c.fx, BomboJson.decodeFromString(Clip.serializer(), json).fx)
        // what iOS writes with only the kind
        assertEquals(MosaicFX(), BomboJson.decodeFromString(ClipFX.serializer(), """{"kind":"mosaic"}""").mosaicSettings)
    }
}
