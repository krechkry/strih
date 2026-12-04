package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.PreviewState
import cz.krechler.bombocut.editor.editKey
import cz.krechler.bombocut.editor.editedKey
import cz.krechler.bombocut.editor.pickKeyColor
import cz.krechler.bombocut.editor.pickedKeyColor
import cz.krechler.bombocut.editor.setKey
import cz.krechler.bombocut.engine.ChromaKeyEffect
import cz.krechler.bombocut.engine.KeyView
import cz.krechler.bombocut.model.ChromaKey
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.KeyMath
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.RGBA
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.max

class ChromaKeyTest {
    /** The shader's keyer written out with its uniforms, the way the GLSL reads them. */
    private fun shader(p: ChromaKeyEffect.Params, r: Double, g: Double, b: Double): List<Double> {
        val v = doubleArrayOf(r, g, b)
        val ch = v[p.channel]
        val others = v.indices.filter { it != p.channel }.maxOf { v[it] }
        val alpha = ((p.threshold - (ch - others) / p.own) / p.fade).coerceIn(0.0, 1.0)
        if (p.spill > 0) v[p.channel] -= p.spill * max(0.0, ch - others)
        return listOf(alpha, v[0], v[1], v[2])
    }

    @Test fun shaderMatchesTheModel() {
        val rnd = java.util.Random(7)
        for (k in listOf(ChromaKey(), ChromaKey(ChromaKey.blue, strength = 0.9, spill = 0.0), ChromaKey(RGBA(0.8, 0.2, 0.3), softness = 1.0))) {
            val p = ChromaKeyEffect.params(k)
            repeat(400) {
                val c = DoubleArray(3) { rnd.nextDouble() }
                val want = k.key(c[0], c[1], c[2])
                val got = shader(p, c[0], c[1], c[2])
                for (i in 0..3) assertEquals(want[i], got[i], 1e-5)
            }
        }
    }

    @Test fun greenGoesSkinStays() {
        val k = ChromaKey()
        assertEquals(0.0, k.key(0.15, 0.75, 0.3)[0], 1e-6)
        assertEquals(1.0, k.key(0.85, 0.6, 0.5)[0], 1e-6)
        val px = intArrayOf(0xFF26BF4C.toInt(), 0xFFD99980.toInt())
        val out = KeyMath.apply(px, 2, 1, k)
        assertEquals(0, out[0] ushr 24)
        assertEquals(255, out[1] ushr 24)
        // Show matte: black where it goes, white where it stays, never see-through
        val matte = KeyMath.apply(px, 2, 1, k, showMatte = true)
        assertEquals(0xFF000000.toInt(), matte[0])
        assertEquals(0xFFFFFFFF.toInt(), matte[1])
    }

    @Test fun cleanupFillsHolesAndGrows() {
        // a 60 x 60 green screen with a skin square in the middle that has a 2 px green hole
        val w = 60; val h = 60
        val green = 0xFF26BF4C.toInt(); val skin = 0xFFD99980.toInt()
        val px = IntArray(w * h) { i -> val x = i % w; val y = i / w
            if (x in 20..39 && y in 20..39 && !(x in 29..30 && y in 29..30)) skin else green }
        val raw = KeyMath.matte(px, w, h, ChromaKey())
        assertEquals(0f, raw[30 * w + 30], 1e-4f)
        val filled = KeyMath.matte(px, w, h, ChromaKey(fillHoles = 1.0))
        assertEquals(1f, filled[30 * w + 30], 1e-4f)
        val grown = KeyMath.matte(px, w, h, ChromaKey(edge = 1.0)).sum()
        val shrunk = KeyMath.matte(px, w, h, ChromaKey(edge = -1.0)).sum()
        assertTrue(grown > raw.sum() && shrunk < raw.sum())
        // the GPU uses the same sizes
        val c = ChromaKeyEffect.cleanup(ChromaKey(fillHoles = 1.0, edge = -0.5, feather = 0.5), 1080.0)
        assertEquals(12.96f, c.fill, 1e-3f)
        assertEquals(4.32f, c.edge, 1e-3f)
        assertFalse(c.grow)
        assertEquals(5.4f, c.feather, 1e-3f)
        assertEquals(0f, ChromaKeyEffect.cleanup(ChromaKey(), 1080.0).fill)
    }

    @Test fun panelKeepsSettingsAndPicks() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 2.0)
        val m = EditorModel(Project(name = "t", clips = listOf(c)), null)
        m.tapClip(c.id)
        assertNull(m.editedKey)
        m.setKey(ChromaKey.green)
        assertEquals(ChromaKey.Screen.green, m.editedKey?.screen)
        m.editKey { it.copy(strength = 0.9) }
        m.setKey(ChromaKey.blue)
        assertEquals(ChromaKey.Screen.blue, m.editedKey?.screen)
        assertEquals(0.9, m.editedKey!!.strength, 1e-9)
        // the eyedropper turns every key off in the preview until a color is picked
        m.pickKeyColor()
        assertTrue(KeyView.bypass && m.keyPick)
        assertNull(KeyView.key(m.editedKey, live = true))
        assertTrue(KeyView.key(m.editedKey, live = false) != null)
        m.pickedKeyColor(PreviewState.averageColor(intArrayOf(0xFFCC3333.toInt(), 0xFFCC3333.toInt())))
        assertFalse(KeyView.bypass || m.keyPick)
        assertEquals(ChromaKey.Screen.picked, m.editedKey?.screen)
        assertEquals(0.8, m.editedKey!!.color.r, 1e-6)
        m.setKey(null)
        assertNull(m.editedKey)
        m.undo()
        assertEquals(ChromaKey.Screen.picked, m.editedKey?.screen)
    }
}
