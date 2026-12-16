package cz.krechler.bombocut

import cz.krechler.bombocut.engine.MaskTrack
import cz.krechler.bombocut.engine.maskSource
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.MaskMath
import cz.krechler.bombocut.model.SubjectMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

class SubjectMaskTest {
    /** A white square in the middle of a black w x h mask. */
    private fun square(w: Int, h: Int, r: Int) = FloatArray(w * h) { i ->
        val x = i % w; val y = i / w
        if (kotlin.math.abs(x - w / 2) <= r && kotlin.math.abs(y - h / 2) <= r) 1f else 0f
    }

    private fun area(m: FloatArray) = m.sum()

    @Test fun growShrinkAndInvert() {
        val w = 100; val h = 100
        val m = square(w, h, 20)
        val base = area(MaskMath.refine(m, w, h, SubjectMask()))
        val grown = area(MaskMath.refine(m, w, h, SubjectMask(grow = 1.0)))
        val shrunk = area(MaskMath.refine(m, w, h, SubjectMask(grow = -1.0)))
        assertTrue(grown > base * 1.2)
        assertTrue(shrunk < base * 0.8)
        val inv = MaskMath.refine(m, w, h, SubjectMask(invert = true))
        assertEquals(w * h - base, area(inv), 1f)
        // the center stays the subject, a corner stays background
        val r = MaskMath.refine(m, w, h, SubjectMask(feather = 1.0))
        assertTrue(r[50 * w + 50] > 0.95f)
        assertTrue(r[0] < 0.01f)
    }

    @Test fun featherSoftensTheEdge() {
        val w = 400; val h = 300
        val m = square(w, h, 80)
        val sharp = MaskMath.refine(m, w, h, SubjectMask())
        val soft = MaskMath.refine(m, w, h, SubjectMask(feather = 1.0))
        fun between(a: FloatArray) = a.count { it > 0.05f && it < 0.95f }
        assertTrue(between(soft) > between(sharp) * 2)
    }

    @Test fun storedTrackRoundTripsAndBlends() {
        val w = 16; val h = 9
        val a = FloatArray(w * h) { 0f }; val b = FloatArray(w * h) { 1f }
        val t = MaskTrack(w, h, 1.0, 2.0, doubleArrayOf(1.0, 2.0), listOf(MaskTrack.pack(a), MaskTrack.pack(b)))
        val f = File.createTempFile("mask", ".mask")
        t.write(f)
        val back = MaskTrack.read(f)!!
        f.delete()
        assertEquals(2, back.count)
        assertEquals(0.5f, back.at(1.5)[7], 0.01f)
        assertEquals(1f, back.at(5.0)[0], 0.01f)
        assertTrue(back.covers(1.0, 2.0))
        assertTrue(!back.covers(0.5, 2.0))
    }

    @Test fun clipSource() {
        val c = Clip(mediaFile = "a.mov", sourceDuration = 10.0, inPoint = 2.0, outPoint = 5.0)
        assertNull(c.maskSource)
        // custom with nothing painted: no mask yet (painted objects: CustomMaskTest)
        assertNull(c.copy(mask = SubjectMask(kind = SubjectMask.Kind.custom)).maskSource)
        val s = c.copy(mask = SubjectMask(kind = SubjectMask.Kind.subject)).maskSource
        assertNotNull(s)
        assertEquals(SubjectMask.Kind.subject, s!!.kind)
        assertEquals(2.0, s.t0, 1e-9); assertEquals(5.0, s.t1, 1e-9)
        // a photo clip (iOS 1.5): its one frame
        val p = c.copy(mask = SubjectMask(), still = true).maskSource!!
        assertEquals(true, p.still); assertEquals(0.0, p.t0, 1e-9); assertEquals(0.0, p.t1, 1e-9)
    }

    @Test fun resizeStretches() {
        val src = floatArrayOf(0f, 1f, 0f, 1f)
        val out = MaskMath.resize(src, 2, 2, 4, 2)
        assertEquals(0f, out[0], 0.01f); assertEquals(1f, out[3], 0.01f)
    }
}
