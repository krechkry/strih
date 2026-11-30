package cz.krechler.bombocut

import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.CameraShakeFX
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.FilterLooks
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.MosaicFX
import cz.krechler.bombocut.model.ShakeMotion
import cz.krechler.bombocut.model.ShakeStyle
import cz.krechler.bombocut.model.VHSFX
import cz.krechler.bombocut.model.VHSText
import cz.krechler.bombocut.model.shutterTimes
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** Effects (1.4 EFF, iOS Tests/ClipFXTests.swift): one per clip, saved with the clip, the shake stays inside the frame. */
class ClipFXTest {
    @Test fun clipKeepsItsEffect() {
        val fx = ClipFX.factory(FXKind.cameraShake).let { it.copy(shake = it.shakeSettings.copy(intensity = 0.8, style = ShakeStyle.impact)) }
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 5.0, fx = fx)
        val back = BomboJson.decodeFromString(Clip.serializer(), BomboJson.encodeToString(Clip.serializer(), c))
        assertEquals(fx, back.fx)
        // a clip without one doesn't write the key (old files and iOS stay the same)
        val plain = BomboJson.encodeToString(Clip.serializer(), Clip(mediaFile = "a.mp4", sourceDuration = 5.0))
        assertFalse(plain.contains("\"fx\""))
    }

    @Test fun readsWhatTheIPhoneWrites() {
        val fx = BomboJson.decodeFromString(ClipFX.serializer(), """{"kind":"cameraShake","shake":{"intensity":0.9}}""")
        assertEquals(0.9, fx.shakeSettings.intensity, 1e-9)
        assertEquals(180.0, fx.shakeSettings.shutter, 1e-9)
        assertEquals(MosaicFX(), fx.mosaicSettings)
        val v = BomboJson.decodeFromString(ClipFX.serializer(), """{"kind":"vhs","vhs":{"noise":0.9,"text":"rec"}}""")
        assertEquals(0.9, v.vhsSettings.noise, 1e-9)
        assertEquals(VHSText.rec, v.vhsSettings.text)
        assertEquals(VHSFX().scanlines, v.vhsSettings.scanlines, 1e-9)
        assertTrue(v.vhsSettings.tracking)
    }

    @Test fun remembersTheLastSettings() {
        Defaults.store = MemorySettings()
        assertEquals(CameraShakeFX(), ClipFX.remembered(FXKind.cameraShake).shake)
        ClipFX(FXKind.cameraShake, shake = CameraShakeFX(intensity = 0.77, seed = 4)).remember()
        assertEquals(0.77, ClipFX.remembered(FXKind.cameraShake).shakeSettings.intensity, 1e-9)
        assertEquals(4, ClipFX.remembered(FXKind.cameraShake).shakeSettings.seed)
        // the others keep theirs
        assertEquals(VHSFX(), ClipFX.remembered(FXKind.vhs).vhs)
        assertEquals(CameraShakeFX(), ClipFX.factory(FXKind.cameraShake).shake)
    }

    @Test fun shakeIsRepeatableAndMoves() {
        var s = CameraShakeFX(intensity = 1.0)
        val a = ShakeMotion.offset(s, 1.234); val b = ShakeMotion.offset(s, 1.234)
        assertEquals(a, b)
        val moved = (0 until 20).map { ShakeMotion.offset(s, it * 0.1).x }
        assertTrue(moved.max() - moved.min() > 0.005)
        assertNotEquals(a.x, ShakeMotion.offset(s.copy(seed = 2), 1.234).x)
        s = s.copy(intensity = 0.0)
        assertEquals(0.0, ShakeMotion.offset(s, 1.234).x, 0.0)
    }

    /** Hide edges: the zoom covers the farthest the picture moves, for every style. */
    @Test fun zoomCoversTheShake() {
        for (style in ShakeStyle.entries) {
            val s = CameraShakeFX(style = style, intensity = 1.0, rotation = 1.0, frequency = 1.0)
            val z = ShakeMotion.zoom(s, 9.0 / 16)
            val far = (0 until 360).maxOf { k -> ShakeMotion.offset(s, k / 60.0).let { maxOf(abs(it.x), abs(it.y)) } }
            assertTrue("$style", (z - 1) / 2 > far)
        }
    }

    @Test fun shutterTimesLikeIOS() {
        assertEquals(listOf(1.0), shutterTimes(1.0, 0.0, 3))
        val t = shutterTimes(1.0, 180.0, 7)
        assertEquals(7, t.size)
        assertEquals(1 - 1.0 / 120, t.first(), 1e-9)
        assertEquals(1 + 1.0 / 120, t.last(), 1e-9)
    }

    /** The VHS filter: blacks lifted to a dull gray, whites a bit dimmer. */
    @Test fun vhsFilterWashesOut() {
        val black = FilterLooks.apply("vhs", doubleArrayOf(0.0, 0.0, 0.0))
        val white = FilterLooks.apply("vhs", doubleArrayOf(1.0, 1.0, 1.0))
        assertTrue(black[1] > 0.04)
        assertTrue(white[1] < 0.95)
    }
}
