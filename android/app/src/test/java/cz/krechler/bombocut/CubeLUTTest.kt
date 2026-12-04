package cz.krechler.bombocut

import cz.krechler.bombocut.model.CubeLUT
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File

class CubeLUTTest {
    private fun near(a: DoubleArray, vararg b: Double) { for (k in 0..2) assertEquals(b[k], a[k], 1e-6) }

    @Test fun identity3DKeepsColors() {
        val rows = buildString {
            append("TITLE \"id\"\n# comment\nLUT_3D_SIZE 2\n")
            for (b in 0..1) for (g in 0..1) for (r in 0..1) append("$r $g $b\n")
        }
        val lut = CubeLUT.parse(rows)!!
        near(lut.apply(doubleArrayOf(0.25, 0.5, 0.75)), 0.25, 0.5, 0.75)
    }

    @Test fun invert1DWithDomain() {
        val lut = CubeLUT.parse("LUT_1D_SIZE 2\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 2 2 2\n1 1 1\n0 0 0\n")!!
        near(lut.apply(doubleArrayOf(0.0, 1.0, 2.0)), 1.0, 0.5, 0.0)
    }

    @Test fun notALut() {
        assertNull(CubeLUT.parse("hello world"))
        assertNull(CubeLUT.parse("LUT_3D_SIZE 3\n0 0 0\n"))
    }

    @Test fun bundledAppleLogLooksParse() {
        val dir = File("../../Bombocut/Resources")
        val cubes = dir.listFiles { f -> f.extension == "cube" }.orEmpty()
        for (f in cubes) assertNotNull(f.name, CubeLUT.parse(f.readText()))
    }
}
