package cz.krechler.bombocut

import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CutStyle
import cz.krechler.bombocut.model.CutStyleCurve
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.CutStyleMath
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.GlitchCut
import cz.krechler.bombocut.model.LayerEdits
import cz.krechler.bombocut.model.LeakPalette
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.RGBA
import cz.krechler.bombocut.model.ShakeCut
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.abs

/** Transition looks (1.4 TRANS, iOS Tests/CutStyleTests.swift) and how Android's two rolls show them. */
class CutStyleTest {
    @Test fun cutKeepsItsStyle() {
        val st = CutStyle.factory(CutStyleKind.lightLeak).let { it.copy(leak = it.leakSettings.copy(count = 5, palette = LeakPalette.gold)) }
        val c = CutTransition(MotionAnim.fade, 0.6, style = st)
        val back = BomboJson.decodeFromString(CutTransition.serializer(), BomboJson.encodeToString(CutTransition.serializer(), c))
        assertEquals(c, back)
        val plain = BomboJson.encodeToString(CutTransition.serializer(), CutTransition(MotionAnim.fade, 0.5))
        assertFalse(plain.contains("style"))
        assertFalse(plain.contains("snap"))
        val old = BomboJson.decodeFromString(CutTransition.serializer(), """{"kind":"slideLeft","duration":0.4}""")
        assertNull(old.style)
        assertNull(old.handles)
    }

    @Test fun readsWhatTheIPhoneWrites() {
        val st = BomboJson.decodeFromString(CutStyle.serializer(), """{"kind":"flash","flash":{"glow":0.9}}""")
        assertEquals(0.9, st.flashSettings.glow, 1e-9)
        assertEquals(RGBA.white, st.flashSettings.color)
        assertEquals(GlitchCut(), st.glitchSettings)
    }

    @Test fun remembersTheLastSettings() {
        Defaults.store = MemorySettings()
        CutStyle(CutStyleKind.shake, shake = ShakeCut(intensity = 0.2, seed = 9)).remember()
        assertEquals(0.2, CutStyle.remembered(CutStyleKind.shake).shakeSettings.intensity, 1e-9)
        assertEquals(GlitchCut(), CutStyle.remembered(CutStyleKind.glitch).glitch)
    }

    @Test fun snappyCurve() {
        assertEquals(0.0, CutStyleCurve.snappy(0.0), 1e-6)
        assertEquals(1.0, CutStyleCurve.snappy(1.0), 1e-6)
        var last = -1.0
        for (k in 0..50) { val y = CutStyleCurve.snappy(k / 50.0); assertTrue(y >= last - 1e-9); last = y }
        assertTrue(CutStyleCurve.snappy(0.2) < 0.1)
        assertTrue(CutStyleCurve.snappy(0.6) - CutStyleCurve.snappy(0.4) > 0.3)
    }

    @Test fun flashPeaksWhereAsked() {
        for (pk in listOf(0.3, 0.5, 0.7)) {
            assertEquals(1.0, CutStyleCurve.flash(pk, pk), 1e-6)
            assertEquals(0.0, CutStyleCurve.flash(0.0, pk), 1e-6)
            assertEquals(0.0, CutStyleCurve.flash(1.0, pk), 1e-6)
        }
    }

    @Test fun shakeStaysInsideTheFrame() {
        assertEquals(0.0, CutStyleCurve.shake(0.0), 1e-9)
        assertEquals(0.0, CutStyleCurve.shake(1.0), 1e-9)
        assertEquals(1.0, CutStyleCurve.shake(0.5), 1e-9)
        val s = ShakeCut(intensity = 1.0, rotation = 1.0, frequency = 1.0)
        for (k in 0..120) {
            val o = CutStyleMath.shakePose(s, k / 120.0 * 0.8, 0.8, 9.0 / 16)
            assertTrue((o.zoom - 1) / 2 + 1e-9 >= maxOf(abs(o.dx), abs(o.dy)))
        }
        assertEquals(1.0, CutStyleMath.shakePose(s, 0.0, 0.8, 1.0).zoom, 1e-9)
    }

    @Test fun lightLeakIsBrightestAtTheCut() {
        val l = CutStyle.factory(CutStyleKind.lightLeak).leakSettings
        val (none, _) = CutStyleMath.leakPatches(l, 0.0, 1080.0, 1920.0)
        assertTrue(none.isEmpty())
        val (mid, wash) = CutStyleMath.leakPatches(l, 0.5, 1080.0, 1920.0)
        assertEquals(l.count, mid.size)
        assertTrue(wash.r > 0.1)
    }

    @Test fun movesAreSnappyAndSymmetric() {
        for (a in listOf(0.0, 0.65, 1.0)) {
            assertEquals(0.5, CutTransition.snappy(0.5, a), 1e-6)
            assertEquals(1.0, CutTransition.snappy(0.25, a) + CutTransition.snappy(0.75, a), 1e-6)
        }
        assertTrue(CutTransition.snappy(0.2, 1.0) < CutTransition.snappy(0.2, 0.0))
        val c = CutTransition(MotionAnim.zoomIn, 0.5)
        assertTrue(c.moves)
        assertEquals(180.0, c.shutterAngle, 0.0)
        assertFalse("a look draws itself", c.copy(style = CutStyle.factory(CutStyleKind.flash)).moves)
        assertFalse(CutTransition(MotionAnim.fade, 0.5).moves)
    }

    @Test fun snapAndShutterAreSaved() {
        val c = CutTransition(MotionAnim.pop, 0.5, snap = 0.9, shutter = 90.0)
        val back = BomboJson.decodeFromString(CutTransition.serializer(), BomboJson.encodeToString(CutTransition.serializer(), c))
        assertEquals(0.9, back.snap!!, 1e-9)
        assertEquals(90.0, back.shutterAngle, 1e-9)
        assertEquals("lands at full size", 1.0, back.poses(0.5, 0.5).second.scale, 1e-6)
    }

    @Test fun pickingAStyleKeepsTheLengthAndIsAFadeUnderneath() {
        val old = CutTransition(MotionAnim.slideLeft, 0.8)
        val n = LayerEdits.cutWithStyle(old, CutStyle.factory(CutStyleKind.glitch), 0.5)!!
        assertEquals(MotionAnim.fade, n.kind)
        assertEquals(0.8, n.duration, 1e-9)
        assertNull("the same look again changes nothing", LayerEdits.cutWithStyle(n, CutStyle.factory(CutStyleKind.glitch), 0.5))
        // the moves start with the snappiness and blur used last
        val z = LayerEdits.cutWithKind(null, MotionAnim.zoomIn, 0.5, 0.3, 90.0)!!
        assertEquals(0.3, z.snapAmount, 1e-9)
        assertEquals(90.0, z.shutterAngle, 1e-9)
        assertNull(LayerEdits.cutWithKind(null, MotionAnim.fade, 0.5, 0.3, 90.0)!!.snap)
    }

    /** The rolls: a flash switches at its peak, a glitch shows both clips in full (each draws its own rows). */
    @Test fun rollsSwitchUnderTheLook() {
        fun clip(f: String, cut: CutTransition? = null) = Clip(mediaFile = f, sourceDuration = 3.0, inPoint = 0.0, outPoint = 3.0, cut = cut)
        val flash = CutStyle.factory(CutStyleKind.flash).let { it.copy(flash = it.flashSettings.copy(peak = 0.3)) }
        val p = Project(name = "t", clips = listOf(clip("a.mp4"), clip("b.mp4", CutTransition(MotionAnim.fade, 1.0, handles = false, style = flash))))
        val placed = CompositionBuilder.placeRolls(p)
        val q = placed[1]
        val inRoll = q.roll; val outRoll = placed[0].roll
        fun shows(t: Double): Int {
            val a = CompositionBuilder.rollPose(placed, p, 0, t).alpha
            return if (a > 0.5) 0 else 1
        }
        // before the peak the clip going out shows, after it the one coming in
        assertEquals(outRoll, shows(q.start + 0.2))
        assertEquals(inRoll, shows(q.start + 0.4))
        val g = p.copy(clips = listOf(p.clips[0], p.clips[1].copy(cut = CutTransition(MotionAnim.fade, 1.0, handles = false,
            style = CutStyle.factory(CutStyleKind.glitch)))))
        val pg = CompositionBuilder.placeRolls(g)
        for (r in 0..1) assertEquals(1.0, CompositionBuilder.rollPose(pg, g, r, pg[1].start + 0.3).alpha, 1e-9)
    }
}
