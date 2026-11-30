package cz.krechler.bombocut

import cz.krechler.bombocut.engine.FilterRenderer
import cz.krechler.bombocut.engine.LookColor
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.LookFilter
import kotlinx.serialization.Serializable
import org.junit.Assume.assumeTrue
import org.junit.Test
import java.io.File
import kotlin.math.abs
import kotlin.math.roundToInt

/**
 * shared/parity/filters.json (ParityFixtures.testWriteFilters on the Mac): 125 colors through each built-in and
 * Apple Log filter, at part strength and after Adjust, on the iPhone (Core Image). Writes build/filter-report.txt.
 */
class FilterParityTest {
    @Serializable data class FilterCase(val name: String, val effects: Effects, val filter: LookFilter, val output: List<List<Int>>)
    @Serializable data class FilterFixture(val input: List<List<Int>>, val cases: List<FilterCase>)

    /** iOS 1.4 filters Android doesn't have yet (VHS: EFF-03, block "06 / Efekty a přechody" removes it from here). */
    private val notYet = emptySet<String>()

    @Test fun filtersLikeTheIPhone() {
        val f = File("../../shared/parity/filters.json")
        assumeTrue("fixtures not written yet (run ParityFixtures.testWriteFilters on the Mac)", f.exists())
        FilterRenderer.bundled = { name -> File("../../Bombocut/Resources/$name.cube").takeIf { it.exists() }?.readText() }
        val fx = BomboJson.decodeFromString(FilterFixture.serializer(), f.readText())
        val report = StringBuilder()
        val bad = mutableListOf<String>()
        for (c in fx.cases) {
            var worst = 0; var at = ""
            fx.input.forEachIndexed { k, rgb ->
                val got = LookColor.pixel(DoubleArray(3) { rgb[it] / 255.0 }, c.effects, c.filter).map { (it * 255).roundToInt() }
                val d = (0..2).maxOf { abs(got[it] - c.output[k][it]) }
                if (d > worst) { worst = d; at = "$rgb -> iOS ${c.output[k]}, Android $got" }
            }
            report.append("${c.name}: $worst levels${if (worst > 0) "  (worst $at)" else ""}\n")
            if (worst > 3 && c.name !in notYet) bad += "${c.name} off by $worst"
        }
        File("build").mkdirs()
        File("build/filter-report.txt").writeText(report.toString())
        println(report)
        if (bad.isNotEmpty()) throw AssertionError(bad.joinToString("; ") + "\n" + report)
    }
}
