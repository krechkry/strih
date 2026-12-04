package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.saveLookAsFilter
import cz.krechler.bombocut.editor.setLook
import cz.krechler.bombocut.engine.LookLut
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.LookParam
import cz.krechler.bombocut.model.MyFilterStore
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Save as filter and your own filters (iOS saveLookAsFilter, MyFilterStore, FilterRenderer for `own`). */
class MyFilterTest {
    @Test fun savedLookIsAFilterThatDraws() {
        val dir = java.nio.file.Files.createTempDirectory("bc").toFile()
        Paths.docs = dir
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 2.0)
        val m = EditorModel(Project(name = "t", clips = listOf(c)), null)
        m.tapClip(c.id)
        // nothing changed: nothing to save
        assertNull(m.saveLookAsFilter("x", emptyList()))
        m.setLook(LookParam.saturation, -1.0)
        m.setLook(LookParam.vignette, 0.5)
        val f = m.saveLookAsFilter("Gray", listOf(LookParam.vignette))!!
        assertTrue(f.id.startsWith("my:"))
        assertEquals(listOf("vignette"), f.sliders)
        assertEquals(listOf("Gray"), MyFilterStore.load().map { it.name })
        // its colors draw (a gray look turns a red gray), at its strength
        val red = doubleArrayOf(0.8, 0.2, 0.2)
        val out = LookLut.filtered(red, LookFilter(f.id, own = f))
        assertEquals(out[0], out[1], 0.02)
        val half = LookLut.filtered(red, LookFilter(f.id, strength = 0.5, own = f))
        assertTrue(half[0] > out[0])
        // and its film effects (the vignette) come along
        assertEquals(0.5, cz.krechler.bombocut.model.FilterEffects.effects(cz.krechler.bombocut.model.Effects(), LookFilter(f.id, own = f)).vignette, 1e-9)
        MyFilterStore.remove(f.id)
        assertTrue(MyFilterStore.load().isEmpty())
        assertNotNull(f)
        dir.deleteRecursively()
    }
}
