package cz.krechler.bombocut

import cz.krechler.bombocut.engine.VhsCaption
import org.junit.Assert.assertArrayEquals
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** VHS retro captions against numbers measured from the iOS look (letters 220 px, a 400 x 300 picture). */
class VhsCaptionTest {
    private val w = 400; private val h = 300
    private fun flat(c: Int) = VhsCaption.look(IntArray(w * h) { c }, w, h, 0, 220.0)
    private fun mean(p: IntArray, up: Int): Double { val y = h - 1 - up; return (20 until 380).map { p[y * w + it] and 0xFF }.average() }

    @Test fun scanlinesLikeIOS() {
        val p = flat(-1)
        for ((up, want) in listOf(164 to 252.7, 160 to 238.1, 159 to 212.7, 158 to 189.2, 155 to 184.2, 151 to 187.7, 150 to 209.8,
                                  149 to 236.0, 148 to 251.5, 145 to 252.4, 140 to 233.8, 139 to 207.4, 135 to 183.3, 130 to 215.0))
            assertEquals("row $up", want, mean(p, up), 2.0)
    }

    @Test fun noiseLikeIOS() {
        val p = flat(0xFF000000.toInt())
        val hist = IntArray(26)
        for (y in 0 until h) for (x in 20 until 380) hist[(p[y * w + x] and 0xFF) / 10]++
        val ios = listOf(3245, 3169, 5067, 7613, 9549, 11944, 14414, 16704, 19183, 17112)
        ios.forEachIndexed { i, n -> assertEquals("shade $i", n.toDouble(), hist[i].toDouble(), 700.0) }
        assertArrayEquals(p, flat(0xFF000000.toInt()))
        assertTrue(!p.contentEquals(VhsCaption.look(IntArray(w * h) { 0xFF000000.toInt() }, w, h, 1, 220.0)))
    }

    /** A white bar: soft edges, red out to the right and blue to the left, nothing far from it. */
    @Test fun fringesAreSoft() {
        val p = VhsCaption.look(IntArray(w * h) { if (it % w in 150 until 250) -1 else 0 }, w, h, 0, 220.0)
        val y = h - 1 - 164
        fun at(x: Int) = p[y * w + x]
        val right = at(254); val left = at(145)
        assertTrue((right shr 16 and 0xFF) > 200 && (right shr 8 and 0xFF) < 120 && (right and 0xFF) < 120)
        assertTrue((left and 0xFF) > 200 && (left shr 8 and 0xFF) < 120 && (left shr 16 and 0xFF) < 120)
        assertTrue((at(258) ushr 24) in 10..235)
        assertEquals(0, at(275)); assertEquals(0, at(120))
    }

    /** By hand: VHS_IN (raw RGBA, premultiplied, 900 x 260) is drawn to VHS_OUT to lay next to the iOS picture. */
    @Test fun drawNextToIOS() {
        val src = System.getenv("VHS_IN") ?: return
        val d = File(src).readBytes(); val ww = 900; val hh = 260
        val px = IntArray(ww * hh) { i -> val a = d[i * 4 + 3].toInt() and 0xFF
            fun c(k: Int) = if (a == 0) 0 else ((d[i * 4 + k].toInt() and 0xFF) * 255 / a).coerceAtMost(255)
            (a shl 24) or (c(0) shl 16) or (c(1) shl 8) or c(2) }
        val t = System.nanoTime()
        val o = VhsCaption.look(px, ww, hh, 15, System.getenv("VHS_FS")?.toDouble() ?: 110.0)
        println("vhs look ${(System.nanoTime() - t) / 1000000} ms")
        File(System.getenv("VHS_OUT")!!).writeBytes(ByteArray(o.size * 4) { i -> val p = o[i / 4]; val a = p ushr 24
            (when (i % 4) { 0 -> (p shr 16 and 0xFF) * a / 255; 1 -> (p shr 8 and 0xFF) * a / 255; 2 -> (p and 0xFF) * a / 255; else -> a }).toByte() })
    }
}
