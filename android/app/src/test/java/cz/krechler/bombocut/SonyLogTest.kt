package cz.krechler.bombocut

import cz.krechler.bombocut.engine.LogFootage
import cz.krechler.bombocut.engine.LookLut
import cz.krechler.bombocut.engine.SonyLog
import cz.krechler.bombocut.model.CubeLUT
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.LUTLibrary
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.SLog3
import cz.krechler.bombocut.model.SLog3.Gamut
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.io.File
import kotlin.math.abs
import kotlin.math.roundToInt

/** Port of Tests/SonyLogTests.swift: Sony S-Log3 found by the camera's metadata in the file, converted with Sony's own curve
 *  and gamut. The files here are made up byte by byte, no camera file is in the repo. */
class SonyLogTest {
    @get:Rule val tmp = TemporaryFolder()
    private val shipped = LUTLibrary.bundled

    @Before fun looks() { LUTLibrary.bundled = { name -> File("../../Bombocut/Resources/$name.cube").readText() } }
    @After fun back() { LUTLibrary.bundled = shipped }

    // MARK: Made-up files

    private fun box(type: String, body: ByteArray, long: Boolean = false): ByteArray = ByteArrayOutputStream().also { o ->
        val d = DataOutputStream(o)
        d.writeInt(if (long) 1 else body.size + 8)
        d.write(type.toByteArray())
        if (long) d.writeLong(body.size + 16L)
        d.write(body)
    }.toByteArray()

    private fun xml(gamma: String?, colors: String?, extra: String = ""): ByteArray {
        var s = "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n<NonRealTimeMeta xmlns=\"urn:schemas-professionalDisc:nonRealTimeMeta:ver.2.20\">\n<AcquisitionRecord><Group name=\"CameraUnitMetadataSet\">\n"
        if (gamma != null) s += "<Item name=\"CaptureGammaEquation\" value=\"$gamma\"/>\n"
        if (colors != null) s += "<Item name=\"CaptureColorPrimaries\" value=\"$colors\"/>\n"
        return (s + extra + "<Item name=\"CodingEquations\" value=\"rec709\"/></Group></AcquisitionRecord></NonRealTimeMeta>\n\u0000").toByteArray()
    }

    /** `meta` the way Sony writes it: version, a handler, big picture data, then the XML. */
    private fun meta(x: ByteArray, version: Boolean = true) =
        box("meta", ByteArray(if (version) 4 else 0) + box("hdlr", ByteArray(47)) + box("idat", ByteArray(4000)) + box("xml ", ByteArray(4) + x))

    private fun file(b: ByteArray): File = tmp.newFile().apply { writeBytes(b) }
    private val head = box("ftyp", "XAVC0000".toByteArray()) + box("free", ByteArray(300))

    // MARK: Detection

    @Test fun readsTheCamerasMetadata() {
        val video = box("mdat", ByteArray(700_000))
        val cine = xml("s-log3-cine", "s-gamut3-cine")
        val whole = file(head + video + box("moov", ByteArray(64)) + meta(cine))
        assertEquals(Gamut.cine, SonyLog.gamut(whole))
        assertEquals(LogFootage.Kind.sLog3Cine, LogFootage.kind(whole))
        assertEquals(Gamut.full, SonyLog.gamut(file(head + video + meta(xml("s-log3", "s-gamut3")))))
        // a clip over 4 GB has long box sizes, a QuickTime `meta` no version, and it may sit in moov / udta
        assertEquals(Gamut.cine, SonyLog.gamut(file(head + box("mdat", ByteArray(9000), long = true) + meta(cine))))
        assertEquals(Gamut.cine, SonyLog.gamut(file(head + box("moov", box("udta", meta(cine, version = false))) + video)))
        // the XML somewhere else near the end or the start of the file
        assertEquals(Gamut.cine, SonyLog.gamut(file(head + video + box("uuid", ByteArray(16) + cine))))
        assertEquals(Gamut.cine, SonyLog.gamut(file(head + box("uuid", ByteArray(16) + cine) + video + video)))
    }

    @Test fun anythingElseIsNotSLog3() {
        for ((g, c) in listOf("s-log2" to "s-gamut", "rec709" to "rec709", "s-cinetone" to "rec709", "rec2100-hlg" to "rec2020",
                              "s-log3-cine" to "rec709", "s-log4" to "s-gamut3-cine", "s-log3-cine" to null, null to "s-gamut3-cine")) {
            assertNull("$g $c", SonyLog.gamut(file(head + meta(xml(g, c)))))
        }
        // two different answers in one file: not guessed
        assertNull(SonyLog.gamut(xml("s-log3-cine", "s-gamut3-cine", extra = "<Item name=\"CaptureGammaEquation\" value=\"rec709\"/>")))
        // no XML at all (a copy the gallery made)
        assertNull(LogFootage.kind(file(head + box("mdat", ByteArray(3000)) + box("moov", ByteArray(64)))))
    }

    /** Broken and cut-off files: no answer, no crash, no endless walk. */
    @Test fun brokenFiles() {
        assertNull(SonyLog.gamut(File("/nothing/here.mp4")))
        for (b in listOf(ByteArray(0), ByteArray(3), ByteArray(5000), ByteArray(5000) { -1 },
                         head + byteArrayOf(0, 0, 0, 1) + "mdat".toByteArray() + ByteArray(8) { -1 },
                         head + byteArrayOf(0, 0, 0, 3) + "meta".toByteArray() + ByteArray(40))) assertNull(SonyLog.gamut(file(b)))
        val whole = head + meta(xml("s-log3-cine", "s-gamut3-cine"))
        assertNull(SonyLog.gamut(file(whole.copyOf(whole.size - 200))))
        // thousands of tiny boxes
        assertNull(SonyLog.gamut(file(ByteArray(160_000) { byteArrayOf(0, 0, 0, 8, 102, 114, 101, 101)[it % 8] })))
    }

    // MARK: Curve and gamut

    /** Sony's table: 0 %, 18 % and 90 % reflection are the 10-bit codes 95, 420 and 598. */
    @Test fun curveAgainstSonysTable() {
        for ((light, code) in listOf(0.0 to 95, 0.18 to 420, 0.9 to 598)) assertEquals(code, (SLog3.signal(light) * 1023).roundToInt())
        assertEquals(0.18, SLog3.light(420.0 / 1023), 1e-9)
        assertEquals(0.0, SLog3.light(95.0 / 1023), 1e-9)
        // both parts of the curve meet
        assertEquals(0.01125, SLog3.light(171.2102946929 / 1023), 1e-6)
        for (k in 0..100) { val y = k / 100.0; assertEquals(y, SLog3.signal(SLog3.light(y)), 1e-6) }
    }

    /** Sony's printed matrices from camera colours to CIE XYZ, and white staying white in Rec.709 and Rec.2020. */
    @Test fun gamutsAgainstSonysMatrices() {
        val printed = mapOf(
            Gamut.cine to doubleArrayOf(0.5990839208, 0.2489255161, 0.1024464902, 0.2150758201, 0.8850685017, -0.1001443219, -0.0320658495, -0.0276583907, 1.1487819910),
            Gamut.full to doubleArrayOf(0.7064827132, 0.1288010498, 0.1151721641, 0.2709796708, 0.7866064112, -0.0575860820, -0.0096778454, 0.0046000375, 1.0941355587),
        )
        for (g in Gamut.entries) {
            assertTrue("$g", printed[g]!!.contentEqualsWithin(SLog3.toXYZ(g.primaries), 1e-8))
            for (m in listOf(g.toRec709, g.toRec2020)) assertTrue(doubleArrayOf(1.0, 1.0, 1.0).contentEqualsWithin(SLog3.apply(m, doubleArrayOf(1.0, 1.0, 1.0)), 1e-9))
        }
        // Rec.709's own matrix, as everyone prints it
        assertEquals(0.7152, SLog3.toXYZ(SLog3.rec709)[4], 1e-4)
    }

    private fun DoubleArray.contentEqualsWithin(b: DoubleArray, d: Double) = size == b.size && indices.all { abs(this[it] - b[it]) < d }

    // MARK: The filters

    private fun lut(id: String) = LUTLibrary.cube(id)!!
    private fun CubeLUT.grey(y: Double) = apply(doubleArrayOf(y, y, y))

    /** The same scene shot in S-Log3 and in Apple Log looks alike: greys the same up to diffuse white, no colour in them, and
     *  S-Log3's brightest highlights still have steps where Apple Log's are over. */
    @Test fun neutralMatchesLogNeutral() {
        val sony = lut("sLog3Neutral"); val full = lut("sGamut3Neutral"); val apple = lut("logNeutral")
        for (light in listOf(0.02, 0.05, 0.09, 0.18, 0.36, 0.6, 0.9)) {
            val a = apple.grey(SLog3.appleLog(light))[1]
            for (s in listOf(sony, full)) {
                val v = s.grey(SLog3.signal(light))
                assertEquals("$light", a, v[1], 0.006)
                assertEquals(v[1], v[0], 0.002); assertEquals(v[1], v[2], 0.002)
            }
        }
        var last = -1.0
        for (light in listOf(1.0, 2.0, 4.0, 8.0, 12.0, 20.0, 30.0, 38.0)) {
            val v = sony.grey(SLog3.signal(light))[1]
            assertTrue("$light", v > last + 0.002)
            last = v
        }
        assertTrue(last <= 1)
        // a saturated colour keeps its hue: red stays the strongest, and S-Gamut3 comes out as strong or stronger
        val red = doubleArrayOf(SLog3.signal(0.4), SLog3.signal(0.1), SLog3.signal(0.08))
        val c = sony.apply(red); val f = full.apply(red)
        assertTrue(c[0] > c[1] + 0.2); assertTrue(f[0] - f[1] > 0.2)
    }

    @Test fun theSonyFiltersMakeAFinishedPicture() {
        assertEquals(listOf("sLog3Neutral", "sLog3Cinematic", "sLog3Film", "sGamut3Neutral"), FilterLibrary.sonyLog.map { it.id })
        assertEquals(7, FilterLibrary.log.size)
        val grey = SLog3.signal(0.18); val black = SLog3.signal(0.0); val white = SLog3.signal(0.9)
        for (d in FilterLibrary.sonyLog) {
            val l = lut(d.id)
            assertTrue(d.id, l.grey(grey)[1] in 0.4..0.55)
            assertTrue(d.id, l.grey(black)[1] < 0.06)
            assertTrue(d.id, l.grey(white)[1] > 0.75)
        }
        // through the clip's own table (iOS draws it for real: 0.446)
        val px = LookLut.lookup(LookLut.cube(Effects(), 65, LookFilter("sLog3Neutral")), grey, grey, grey)
        for (sh in listOf(16, 8, 0)) assertEquals(0.446, (px shr sh and 0xFF) / 255.0, 0.01)
        // the film looks bring their grain, and only the log looks do without a formula
        assertEquals(0.35, FilterLibrary.def("sLog3Film")!!.fx!!.grain, 0.0)
        assertEquals(FilterLibrary.def("logFilm")!!.fx, FilterLibrary.def("sLog3Film")!!.fx)
    }

    /** The conversion is drawn from a table as fine as the iPhone's: it agrees with it within one step of 8 bits, where the
     *  33 points of every other look are off by more. */
    @Test fun theTableIsFineEnough() {
        val f = LookFilter("sGamut3Neutral")
        assertEquals(65, LookLut.ownSize(f, 16384)); assertEquals(64, LookLut.ownSize(f, 4096)); assertNull(LookLut.ownSize(f, 2048))
        assertEquals(65, LookLut.ownSize(LookFilter("sLog3Neutral"), 8192))
        // these have 33 points themselves
        for (id in listOf("sLog3Film", "logNeutral", "noir")) assertNull(id, LookLut.ownSize(LookFilter(id), 16384))
        fun worst(n: Int): Double {
            val table = LookLut.cube(Effects(), n, f); val ios = lut(f.id)
            return (0..400).maxOf { k -> val y = k / 400.0; abs((LookLut.lookup(table, y, y, y) shr 16 and 0xFF) - ios.grey(y)[0] * 255) }
        }
        assertTrue("65: ${worst(65)}", worst(65) <= 1.01)
        assertTrue("33: ${worst(33)}", worst(33) > 2)
    }
}
