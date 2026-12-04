package cz.krechler.bombocut

import cz.krechler.bombocut.engine.AnimatedLook
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.Keyframe
import cz.krechler.bombocut.model.Look
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** Keyframed colors: the look's LUT follows its keyframes (iOS lookAt with effects). */
class AnimatedLookTest {
    @Test fun onlyChangingColorsNeedIt() {
        val moveOnly = listOf(Keyframe(t = 0.0, look = Look(ClipTransform(x = 0.1))), Keyframe(t = 1.0, look = Look(ClipTransform(x = 0.3))))
        assertFalse(AnimatedLook.colorsMove(moveOnly))
        val colors = listOf(Keyframe(t = 0.0, look = Look(effects = Effects(exposure = -1.0))), Keyframe(t = 1.0, look = Look(effects = Effects(exposure = 1.0))))
        assertTrue(AnimatedLook.colorsMove(colors))
        assertFalse(AnimatedLook.colorsMove(colors.take(1)))
    }

    @Test fun stackVideoLayersFollowTheStacksColors() {
        val colors = listOf(Keyframe(t = 0.0, look = Look(effects = Effects(exposure = -1.0))), Keyframe(t = 1.0, look = Look(effects = Effects(exposure = 1.0))))
        val v = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Video("v.mp4", 5.0, 0.0))
        val st = cz.krechler.bombocut.model.ClipStack()
        assertEquals("a Stack with steady colors keeps the static look", null, AnimatedLook.layer(v, st, 0.0))
        assertEquals(null, AnimatedLook.layer(v, null, 0.0))
        assertTrue(AnimatedLook.layer(v, st.copy(keyframes = colors), 2.0) != null)
    }

    @Test fun cubeIsPackedRedFastestInBlueSlices() {
        val n = 3
        val cube = Array(n) { r -> Array(n) { g -> IntArray(n) { b -> (0xFF shl 24) or (r * 100 shl 16) or (g * 100 shl 8) or (b * 100) } } }
        val p = AnimatedLook.pack(cube)
        // texel (x = r + n b, y = g): r = 2, g = 1, b = 1
        val i = (1 * n * n + 1 * n + 2) * 4
        assertEquals(200, p[i].toInt() and 0xFF)
        assertEquals(100, p[i + 1].toInt() and 0xFF)
        assertEquals(100, p[i + 2].toInt() and 0xFF)
        assertEquals(255, p[i + 3].toInt() and 0xFF)
    }
}
