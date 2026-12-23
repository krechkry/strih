package cz.krechler.bombocut

import cz.krechler.bombocut.engine.FaceFinder
import cz.krechler.bombocut.engine.FoundFace
import cz.krechler.bombocut.engine.RgbImage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.FloatBuffer
import kotlin.math.abs
import kotlin.math.hypot

/** Finding faces around the model (FaceFinder). The model itself can't run here: a stand-in takes a grey block with a red
 *  and a green dot for a face with two eyes. The real file was measured on pictures of people, see docs/android.md. */
class FaceFinderTest {
    /** A grey block of `size` around x, y on black; the red eye on its left, the green one on its right. */
    private fun picture(w: Int, h: Int, vararg faces: Triple<Int, Int, Int>) = RgbImage(w, h, IntArray(w * h) { i ->
        val x = i % w; val y = i / w
        faces.firstNotNullOfOrNull { (cx, cy, s) ->
            val dx = x - cx; val dy = y - cy; val eye = s / 4; val r = s / 10
            when {
                abs(dx) > s / 2 || abs(dy) > s / 2 -> null
                hypot((dx + eye).toDouble(), (dy + r).toDouble()) <= r -> 0xFF0000
                hypot((dx - eye).toDouble(), (dy + r).toDouble()) <= r -> 0x00FF00
                else -> 0x808080
            }
        } ?: 0
    })

    private var runs = 0

    /** The block nearest the middle, when it is there whole and big enough. */
    private fun standIn(b: FloatBuffer): Pair<FloatArray, FloatArray> {
        runs++
        val n = 128 * 128
        fun lit(i: Int, c: Int) = b.get(i + c * n) > -0.4f
        val boxes = FloatArray(896 * 16); val scores = FloatArray(896) { -100f }
        val red = (0 until n).filter { b.get(it) > 0.4f && b.get(it + n) < -0.4f }
        val green = (0 until n).filter { b.get(it + n) > 0.4f && b.get(it) < -0.4f }
        fun mid(p: List<Int>) = p.sumOf { it % 128 + 0.5 } / p.size to p.sumOf { it / 128 + 0.5 } / p.size
        // one face in sight only: eyes as spread as two faces would make them don't count
        if (red.size < 4 || green.size < 4 || red.any { hypot(it % 128 + 0.5 - mid(red).first, it / 128 + 0.5 - mid(red).second) > 16 }) return boxes to scores
        val (lx, ly) = mid(red); val (rx, ry) = mid(green)
        val apart = hypot(rx - lx, ry - ly); val size = 2 * apart
        if (size < 20 || (0 until n).count { lit(it, 0) || lit(it, 1) } < 0.8 * size * size) return boxes to scores
        val x = (lx + rx) / 2; val y = (ly + ry) / 2
        val k = 2 * ((y / 8).toInt() * 16 + (x / 8).toInt())
        val ax = (x / 8).toInt() * 8 + 4; val ay = (y / 8).toInt() * 8 + 4
        for ((i, v) in listOf(x - ax, y - ay, size, size, lx - ax, ly - ay, rx - ax, ry - ay).withIndex()) boxes[k * 16 + i] = v.toFloat()
        scores[k] = 3f
        return boxes to scores
    }

    private fun near(a: Double, b: Double, by: Double) = assertTrue("$a is not near $b", abs(a - b) <= by)

    @Test fun bigFaceWhereItIs() {
        val f = FaceFinder(::standIn).find(picture(480, 270, Triple(300, 140, 120))).single()
        near(f.x, 300.0, 3.0); near(f.y, 128.0, 3.0); near(f.w, 120.0, 6.0)
        near(f.lx, 270.0, 3.0); near(f.rx, 330.0, 3.0); near(f.ly, 128.0, 3.0); near(f.ry, 128.0, 3.0)
    }

    /** Too small for the look at the whole frame: found in one of the squares. */
    @Test fun smallFacesFoundInTheSquares() {
        runs = 0
        val f = FaceFinder(::standIn).find(picture(480, 270, Triple(110, 100, 44), Triple(380, 160, 44))).sortedBy { it.x }
        assertEquals(2, f.size)
        near(f[0].x, 110.0, 2.0); near(f[1].x, 380.0, 2.0); near(f[1].w, 44.0, 4.0)
        assertTrue("$runs looks at one frame", runs <= 16)
    }

    @Test fun nobodyThere() = assertTrue(FaceFinder(::standIn).find(picture(480, 270)).isEmpty())

    @Test fun tinyPictureIsLeftAlone() = assertTrue(FaceFinder { error("not asked") }.find(RgbImage(4, 4, IntArray(16))).isEmpty())

    @Test fun squaresCoverEverything() {
        assertEquals(listOf(50.0), FaceFinder.places(100.0, 200.0))
        val p = FaceFinder.places(576.0, 230.4)
        near(p.first(), 115.2, 1e-9); near(p.last(), 576 - 115.2, 1e-9)
        for ((a, b) in p.zipWithNext()) assertTrue(b - a <= 0.6 * 230.4 + 1e-9)
    }

    @Test fun borderIsMirrored() {
        assertEquals(listOf(2, 1, 0, 1, 2, 3, 2, 1, 0, 1), (-2..7).map { FaceFinder.mirror(it, 4) })
        assertEquals(0, FaceFinder.mirror(5, 1))
    }

    /** The same anchors the model was made with: 896, the first grid 8 pixels apart, the second 16. */
    @Test fun anchors() {
        val a = FaceFinder.ANCHORS
        assertEquals(896 * 2, a.size)
        assertEquals(4 / 128.0, a[0], 1e-12); assertEquals(4 / 128.0, a[2], 1e-12); assertEquals(12 / 128.0, a[4], 1e-12)
        assertEquals(8 / 128.0, a[1024], 1e-12); assertEquals(120 / 128.0, a[1791], 1e-12)
    }

    private fun face(x: Double, w: Double, sure: Double, eyes: Double = w / 2) = FoundFace(sure, x, 100.0, w, w, x - eyes / 2, 90.0, x + eyes / 2, 90.0)

    @Test fun seenTwiceIsOneFace() {
        val f = FaceFinder.joined(listOf(face(100.0, 40.0, 0.6), face(300.0, 40.0, 0.9), face(103.0, 42.0, 0.8)))
        assertEquals(2, f.size)
        assertEquals(300.0, f[0].x, 1e-9); assertEquals(0.8, f[1].sure, 1e-9)
        assertTrue(f[1].x > 100 && f[1].x < 103)
    }

    /** From the side the eyes nearly meet: the bar still gets a length. */
    @Test fun eyesFromTheSide() {
        assertEquals((80.0 to 90.0) to (120.0 to 90.0), FaceFinder.eyes(face(100.0, 80.0, 0.9)))
        val (l, r) = FaceFinder.eyes(face(100.0, 80.0, 0.9, eyes = 6.0))
        assertEquals(24.0, r.first - l.first, 1e-9); assertEquals(100.0, (l.first + r.first) / 2, 1e-9)
    }

    /** The file in the app is the one that was measured. */
    @Test fun theModelIsTheOneMeasured() {
        val f = File("src/main/assets/faces/blazeface_short.onnx").readBytes()
        val sum = java.security.MessageDigest.getInstance("SHA-256").digest(f).joinToString("") { "%02x".format(it) }
        assertEquals("a063b61abcd64f6000cf10e6592ef2d35e526a388c63e36f4c92e817ab7a4dce", sum)
        assertTrue(File("src/main/assets/faces/LICENSE.txt").readText().contains("Apache License"))
    }
}
