package cz.krechler.bombocut

import cz.krechler.bombocut.engine.LookLut
import cz.krechler.bombocut.engine.LookMath
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.MyFilter
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** The graphics chip grades with a matrix and (only when it has to) a table: the same colors as the whole math. */
class GradePlanTest {
    private val plain = Effects(exposure = 0.12, contrast = 0.2, saturation = -0.3, temperature = 0.3, tint = 0.2)
    private val toned = plain.copy(highlights = -0.5, shadows = 0.4)
    private val colors = (0..4).flatMap { r -> (0..4).flatMap { g -> (0..4).map { b -> doubleArrayOf(r / 4.0, g / 4.0, b / 4.0) } } }

    private fun drawn(p: LookLut.Plan, c: DoubleArray): DoubleArray {
        val m = DoubleArray(3) { i -> maxOf(0.0, p.plain[i * 4] * c[0] + p.plain[i * 4 + 1] * c[1] + p.plain[i * 4 + 2] * c[2] + p.plain[i * 4 + 3]) }
        val t = p.table?.invoke(DoubleArray(3) { minOf(m[it], 1.0) }) ?: return m
        return DoubleArray(3) { m[it] + (t[it] - m[it]) * p.mix }
    }

    private fun same(e: Effects, f: LookFilter?, colors: List<DoubleArray> = this.colors) {
        val p = LookLut.plan(e, f)!!
        for (c in colors) {
            val want = LookLut.filtered(LookMath.color(c, e), f); val got = drawn(p, c)
            // over white is kept for what comes after, on the screen it is white
            for (i in 0..2) assertEquals("${c.toList()} $i", want[i].coerceIn(0.0, 1.0), got[i].coerceIn(0.0, 1.0), 0.004)
        }
    }

    @Test fun theMatrixAloneIsTheWholeMath() { same(plain, null); assertNull(LookLut.plan(plain, null)!!.table) }
    @Test fun highlightsAndShadowsComeFromATable() { same(toned, null); assertNotNull(LookLut.plan(toned, null)!!.table) }
    @Test fun aSavedLookOfPlainSlidersNeedsNoTable() {
        val own = LookFilter(id = "own", strength = 0.6, own = MyFilter("m", "Mine", plain, MyFilter.changed(plain).map { it.name }))
        assertNull(LookLut.plan(Effects(exposure = -0.1), own)!!.table)
        // (the slow math cuts the saved look at white before it is mixed in, the iPhone doesn't: colors far from white)
        same(Effects(exposure = -0.1), own, colors.filter { c -> c.all { it in 0.2..0.8 } })
    }
    @Test fun nothingChangedIsNoPlan() = assertNull(LookLut.plan(Effects(), null))
    @Test fun aBrightPictureKeepsWhatIsOverWhite() =
        assertTrue(drawn(LookLut.plan(Effects(exposure = 1.0), null)!!, doubleArrayOf(0.9, 0.9, 0.9))[0] > 1.0)
}
