package cz.krechler.bombocut

import cz.krechler.bombocut.engine.LookLut
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.FilterLooks
import cz.krechler.bombocut.model.LookFilter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** The built-in filters (iOS FilterLooks): what they do to colors, their strength, how a clip stores one. */
class FilterLooksTest {
    @Test fun looks() {
        assertEquals(11, FilterLibrary.builtIn.size)
        // BW: gray, black stays black, white stays white
        val g = FilterLooks.apply("bw", doubleArrayOf(0.8, 0.3, 0.1))
        assertEquals(g[0], g[1], 1e-12); assertEquals(g[1], g[2], 1e-12)
        assertEquals(0.0, FilterLooks.apply("bw", doubleArrayOf(0.0, 0.0, 0.0))[0], 1e-9)
        assertEquals(1.0, FilterLooks.apply("bw", doubleArrayOf(1.0, 1.0, 1.0))[0], 1e-9)
        // Faded Matte lifts black to its floor
        assertEquals(0.12, FilterLooks.apply("matte", doubleArrayOf(0.0, 0.0, 0.0))[0], 1e-9)
        // every filter changes a mid color, unknown ones leave it
        for (f in FilterLibrary.builtIn) assertNotEquals(f.id, 0.5, FilterLooks.apply(f.id, doubleArrayOf(0.6, 0.45, 0.3))[2], 1e-6)
        assertEquals(0.3, FilterLooks.apply("nope", doubleArrayOf(0.6, 0.45, 0.3))[2], 0.0)
    }

    @Test fun strengthMixes() {
        val c = doubleArrayOf(0.8, 0.3, 0.1)
        val full = LookLut.filtered(c, LookFilter("bw"))
        val half = LookLut.filtered(c, LookFilter("bw", strength = 0.5))
        assertEquals((c[0] + full[0]) / 2, half[0], 1e-9)
        assertEquals(c.toList(), LookLut.filtered(c, null).toList())
    }

    @Test fun clipKeepsItsFilterLikeIOS() {
        val c = Clip(mediaFile = "a.mp4", sourceDuration = 2.0, filter = LookFilter("orangeTeal", strength = 0.7))
        val json = BomboJson.encodeToString(Clip.serializer(), c)
        assertTrue(json.contains("\"filter\":{\"id\":\"orangeTeal\",\"strength\":0.7"))
        assertEquals(c.filter, BomboJson.decodeFromString(Clip.serializer(), json).filter)
    }
}
