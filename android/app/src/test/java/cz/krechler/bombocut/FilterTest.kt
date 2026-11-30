package cz.krechler.bombocut

import cz.krechler.bombocut.engine.ColorTimeline
import cz.krechler.bombocut.engine.FilterRenderer
import cz.krechler.bombocut.engine.LookColor
import cz.krechler.bombocut.engine.LookMath
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CubeLUT
import cz.krechler.bombocut.model.Ease
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FilterColors
import cz.krechler.bombocut.model.FilterFolders
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.FilterLooks
import cz.krechler.bombocut.model.Keyframe
import cz.krechler.bombocut.model.LUTLibrary
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.MyFilter
import cz.krechler.bombocut.model.MyFilterStore
import cz.krechler.bombocut.model.shownFX
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.nio.file.Files
import kotlin.math.abs

/** The iPhone's FilterTests / MyFilterTests / FilterFoldersTests, plus the Android LUT baking and colors over time. */
class FilterTest {
    private fun identity2(): String {
        val sb = StringBuilder("TITLE \"id\"\nLUT_3D_SIZE 2\n")
        for (b in 0..1) for (g in 0..1) for (r in 0..1) sb.append("$r $g $b\n")
        return sb.toString()
    }

    @Test fun cubeParses3D() {
        val lut = CubeLUT.parse(identity2())!!
        assertEquals(2, lut.size)
        assertEquals(2 * 2 * 2 * 4, lut.data.size)
        // index 1 = r 1, g 0, b 0
        assertEquals(1f, lut.data[4]); assertEquals(0f, lut.data[5]); assertEquals(0f, lut.data[6]); assertEquals(1f, lut.data[7])
    }

    @Test fun cubeParses1D() {
        val lut = CubeLUT.parse("LUT_1D_SIZE 2\n0 0 0\n1 0.5 0.25\n")!!
        assertEquals(33, lut.size)
        val last = (33 * 33 * 33 - 1) * 4
        assertEquals(1.0, lut.data[last].toDouble(), 1e-4)
        assertEquals(0.5, lut.data[last + 1].toDouble(), 1e-4)
        assertEquals(0.25, lut.data[last + 2].toDouble(), 1e-4)
    }

    @Test fun cubeDomainIsResampled() {
        val text = identity2().replace("LUT_3D_SIZE 2\n", "LUT_3D_SIZE 2\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 2 2 2\n")
        val lut = CubeLUT.parse(text)!!
        assertEquals(33, lut.size)
        val last = (33 * 33 * 33 - 1) * 4
        assertEquals(0.5, lut.data[last].toDouble(), 1e-3)
    }

    @Test fun brokenCubeIsRejected() {
        assertNull(CubeLUT.parse("LUT_3D_SIZE 4\n0 0 0\n"))
        assertNull(CubeLUT.parse("hello"))
    }

    @Test fun windowsLineEndsAndTabsRead() {
        val text = identity2().replace("\n", "\r\n").replace(" ", "\t")
        assertEquals(2, CubeLUT.parse(text)!!.size)
    }

    @Test fun trilinearSampleOfIdentityIsIdentity() {
        val lut = CubeLUT.parse(identity2())!!
        val o = lut.sample(doubleArrayOf(0.25, 0.5, 0.8))
        assertEquals(0.25, o[0], 1e-6); assertEquals(0.5, o[1], 1e-6); assertEquals(0.8, o[2], 1e-6)
    }

    @Test fun builtInLooks() {
        for (d in FilterLibrary.builtIn) {
            val name = (d.colors as? FilterColors.BuiltIn)?.name ?: continue
            for (c in listOf(doubleArrayOf(0.0, 0.0, 0.0), doubleArrayOf(1.0, 1.0, 1.0), doubleArrayOf(0.8, 0.4, 0.2), doubleArrayOf(0.1, 0.3, 0.7))) {
                val o = FilterLooks.apply(name, c)
                if (name == "bw" || name == "bwPunch") {
                    assertEquals(d.id, o[0], o[1], 1e-9); assertEquals(d.id, o[1], o[2], 1e-9)
                }
                for (v in o) assertTrue("${d.id} $v", v > -0.2 && v < 1.2)
            }
        }
        // the S-curve keeps its ends and its middle
        assertEquals(0.0, FilterLooks.apply("bw", doubleArrayOf(0.0, 0.0, 0.0))[0], 1e-9)
        assertEquals(1.0, FilterLooks.apply("bw", doubleArrayOf(1.0, 1.0, 1.0))[0], 1e-9)
        assertEquals(0.5, FilterLooks.apply("bw", doubleArrayOf(0.5, 0.5, 0.5))[0], 1e-9)
    }

    /** The Apple Log LUTs the app bundles (from Bombocut/Resources) read as 33-point cubes and lift the flat picture. */
    @Test fun appleLogLUTsRead() {
        val before = FilterRenderer.bundled
        FilterRenderer.bundled = { name -> java.io.File("../../Bombocut/Resources/$name.cube").takeIf { it.exists() }?.readText() }
        try {
            for (d in FilterLibrary.appleLog) {
                FilterRenderer.forget(d.id)
                val lut = FilterRenderer.cube(d.id)
                assertNotNull(d.id, lut)
                assertEquals(33, lut!!.size)
                // log grey (about 0.4) comes out brighter than black and darker than white
                val g = lut.sample(doubleArrayOf(0.4, 0.4, 0.4))
                assertTrue("${d.id} ${g[0]}", g[0] > 0.1 && g[0] < 0.9)
                FilterRenderer.forget(d.id)
            }
        } finally { FilterRenderer.bundled = before }
    }

    @Test fun libraryIdsMatchIOS() {
        assertEquals(listOf("bw", "bwPunch", "bwVintage", "orangeTeal", "retro", "warmFilm", "coolNight", "bleach", "matte", "vivid", "vhs"),
                     FilterLibrary.builtIn.map { it.id })
        assertEquals(listOf("logNeutral", "logCinematic", "logFilm"), FilterLibrary.appleLog.map { it.id })
        assertNull(FilterLibrary.def("lut:gone.cube"))
        assertNull(FilterLibrary.def("nothing"))
    }

    /** Full strength turns a red picture gray with BW; zero strength leaves it; half is half way. */
    @Test fun filterStrength() {
        val red = doubleArrayOf(0.8, 0.1, 0.1)
        val full = LookColor.pixel(red, Effects(), LookFilter("bw"))
        assertTrue(abs(full[0] - full[1]) < 0.01)
        val none = LookColor.pixel(red, Effects(), LookFilter("bw", strength = 0.0))
        assertEquals(0.8, none[0], 1e-9)
        val half = LookColor.pixel(red, Effects(), LookFilter("bw", strength = 0.5))
        assertEquals((0.8 + full[0]) / 2, half[0], 1e-9)
        assertNull(LookColor.colorFilter(LookFilter("bw", strength = 0.0)))
        assertNull(LookColor.colorFilter(LookFilter("lut:gone.cube")))
    }

    /** Adjust first, then the filter on the adjusted picture (iOS order). */
    @Test fun adjustThenFilter() {
        val e = Effects(exposure = 0.3)
        val c = doubleArrayOf(0.3, 0.4, 0.5)
        val want = FilterRenderer.cube("vivid")!!.sample(LookMath.color(c, e))
        val got = LookColor.pixel(c, e, LookFilter("vivid"))
        for (k in 0..2) assertEquals(want[k], got[k], 1e-9)
    }

    /** The baked cube is in Media3's bitmap order: index b + n * (g + n * r). */
    @Test fun cubeOrderIsMedia3s() {
        val n = 5
        val px = LookColor.cube(Effects(), LookFilter("bw", strength = 0.0), n)
        val i = 1 + n * (2 + n * 4)       // r 4, g 2, b 1
        val v = px[i]
        assertEquals(255, (v shr 16) and 0xFF); assertEquals(128, (v shr 8) and 0xFF); assertEquals(64, v and 0xFF)
        assertEquals(0xFF, (v ushr 24) and 0xFF)
    }

    @Test fun filterFXOverride() {
        val own = FilterRenderer.effects(Effects(), LookFilter("bwVintage"))
        assertEquals(0.45, own.vignette, 1e-9)
        var f = LookFilter("bwVintage", strength = 0.5)
        val fx = f.shownFX!!.copy(vignette = 0.8, grain = 0.0)
        f = f.copy(fx = fx)
        val mine = FilterRenderer.effects(Effects(), f)
        assertEquals(0.4, mine.vignette, 1e-9)
        assertEquals(0.0, mine.grain, 1e-9)
        assertEquals(f, BomboJson.decodeFromString(LookFilter.serializer(), BomboJson.encodeToString(LookFilter.serializer(), f)))
        val old = BomboJson.decodeFromString(LookFilter.serializer(), """{"id":"bwVintage","strength":1}""")
        assertNull(old.fx)
        assertEquals(FilterLibrary.def("bwVintage")!!.fx, old.shownFX)
    }

    private fun saved(): MyFilter = MyFilter("my:test", "Mine",
        Effects(exposure = 0.3, shadows = 0.5, grain = 0.4, curve = listOf(0.0, 0.1, 1.0, 0.9)), listOf("shadows", "grain"))

    @Test fun savedFilterMergesAndColors() {
        val m = FilterRenderer.merged(Effects(grain = 0.1, clarity = 0.2), Effects(grain = 0.8, grainSize = 0.7, clarity = 0.4), 0.5)
        assertEquals(0.4, m.grain, 1e-9); assertEquals(0.7, m.grainSize, 1e-9); assertEquals(0.4, m.clarity, 1e-9)
        val c = doubleArrayOf(0.2, 0.4, 0.6)
        val f = LookFilter("my:test", own = saved())
        val got = LookColor.pixel(c, Effects(), f)
        val want = LookMath.color(c, saved().effects)
        for (k in 0..2) assertEquals(want[k], got[k], 1e-9)
    }

    @Test fun myFilterStoreAndLUTLibrary() {
        val dir = Files.createTempDirectory("filters").toFile()
        MyFilterStore.folder = dir
        LUTLibrary.root = java.io.File(dir, "LUTs")
        try {
            MyFilterStore.add(saved())
            assertEquals("Mine", MyFilterStore.filter("my:test")?.name)
            assertEquals(FilterColors.Own, FilterLibrary.def("my:test")?.colors)
            assertNotNull(FilterLibrary.pick("my:test").own)
            assertNull(LUTLibrary.add("notes.txt", "hello"))
            assertEquals("Teal_Look.cube", LUTLibrary.add("Teal_Look.cube", identity2()))
            assertEquals("Teal_Look 2.cube", LUTLibrary.add("Teal_Look.cube", identity2()))
            assertEquals("Other.cube", LUTLibrary.add("Other", identity2()))
            assertEquals(3, LUTLibrary.files().size)
            val d = FilterLibrary.def("lut:Teal_Look.cube")!!
            assertEquals("Teal Look", d.name)
            assertNotNull(FilterRenderer.cube("lut:Teal_Look.cube"))
            LUTLibrary.remove("Teal_Look.cube"); FilterRenderer.forget("lut:Teal_Look.cube")
            assertNull(FilterLibrary.def("lut:Teal_Look.cube"))
            MyFilterStore.remove("my:test")
            assertNull(MyFilterStore.filter("my:test"))
        } finally {
            MyFilterStore.folder = null; LUTLibrary.root = null; dir.deleteRecursively()
        }
    }

    @Test fun foldersLikeIOS() {
        val logs = setOf("logNeutral")
        assertEquals(FilterFolders.mine, FilterFolders.folder("my:1", emptyMap(), logs))
        assertEquals(FilterFolders.mine, FilterFolders.folder("lut:a.cube", emptyMap(), logs))
        assertEquals(FilterFolders.log, FilterFolders.folder("logNeutral", emptyMap(), logs))
        assertNull(FilterFolders.folder("bw", emptyMap(), logs))
        val k = FilterFolders.key("Travel")
        var m = FilterFolders.moving("lut:a.cube", k, emptyMap(), logs)
        assertEquals(k, FilterFolders.folder("lut:a.cube", m, logs))
        m = FilterFolders.moving("lut:a.cube", null, m, logs)
        assertNull(FilterFolders.folder("lut:a.cube", m, logs))
        m = FilterFolders.moving("lut:a.cube", FilterFolders.mine, m, logs)
        assertTrue(m.isEmpty())
        assertEquals(mapOf("x" to k), FilterFolders.decodeMap(FilterFolders.encode(mapOf("x" to k))))
        // the same text iOS's JSONEncoder writes
        assertEquals("""["Travel","Night"]""", FilterFolders.encode(listOf("Travel", "Night")))
        assertEquals("Travel", FilterFolders.cleanName("  Travel ", emptyList()))
        assertNull(FilterFolders.cleanName("travel", listOf("Travel")))
        assertNull(FilterFolders.cleanName("   ", emptyList()))
        assertEquals("Travel", FilterFolders.name(k))
    }

    // MARK: Colors over time

    private fun keyed(): Clip = Clip.new("a.mp4", 10.0).copy(
        inPoint = 2.0, outPoint = 8.0,
        keyframes = listOf(
            Keyframe(t = 3.0, look = Look(effects = Effects(exposure = 0.0)), ease = Ease.linear),
            Keyframe(t = 5.0, look = Look(effects = Effects(exposure = 0.8, vignette = 0.5)), ease = Ease.linear),
        ))

    @Test fun staticWhenNoColorMoves() {
        val c = Clip.new("a.mp4", 10.0).copy(effects = Effects(contrast = 0.2))
        val t = ColorTimeline(c, 0.0)
        assertTrue(t.isStatic)
        assertEquals(0.2, t.fixed.contrast, 1e-9)
        // keyframes that only move the picture or the vignette: still one LUT
        val moves = c.copy(keyframes = listOf(
            Keyframe(t = 1.0, look = Look(effects = Effects(contrast = 0.2))),
            Keyframe(t = 2.0, look = Look(opacity = 0.5, effects = Effects(contrast = 0.2, vignette = 0.9)))))
        assertTrue(ColorTimeline(moves, 0.0).isStatic)
    }

    @Test fun keyframedColorsFollowTheTimeline() {
        // the clip starts at timeline 4 s: source 2 s there, 1x speed
        val t = ColorTimeline(keyed(), 4.0, steps = 8)
        assertTrue(!t.isStatic)
        assertEquals(3.0, t.source(5.0), 1e-9)
        // before the first keyframe and after the last: those looks
        assertEquals(0.0, t.at(4.5).a.exposure, 1e-9)
        assertEquals(0.8, t.at(9.5).a.exposure, 1e-9)
        // half way between the keyframes (source 4 s = timeline 6 s): the mix of the samples around it is the lerp
        val s = t.at(6.0)
        val e = s.a.exposure + (s.b.exposure - s.a.exposure) * s.mix
        assertEquals(0.4, e, 1e-9)
        // the vignette is not a color: it never makes a LUT differ
        assertEquals(0.0, s.a.vignette, 1e-9)
        // 9 samples, made ahead
        assertEquals(9, t.all().size)
    }

    @Test fun keyframedColorsFollowSpeed() {
        val c = keyed().copy(speed = 2.0)
        val t = ColorTimeline(c, 0.0)
        // at 2x, 1 s of timeline is 2 s of source: timeline 1 s = source 4 s, half way
        val s = t.at(1.0)
        assertEquals(0.4, s.a.exposure + (s.b.exposure - s.a.exposure) * s.mix, 1e-9)
    }
}
