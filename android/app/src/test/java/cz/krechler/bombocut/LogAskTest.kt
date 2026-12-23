package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.addVideoLayer
import cz.krechler.bombocut.engine.LogFootage
import cz.krechler.bombocut.engine.LogFootage.Kind
import cz.krechler.bombocut.engine.LogTag
import cz.krechler.bombocut.home.LogAsk
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.LUTLibrary
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.yield
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayOutputStream
import java.io.DataOutputStream
import java.util.UUID

/** Port of Tests/LogAskTests.swift, and reading the tag from the file. */
class LogAskTest {
    @get:Rule val tmp = TemporaryFolder()
    private val log = Clip(mediaFile = "log.mov", sourceDuration = 12.0, outPoint = 12.0)
    private val normal = Clip(mediaFile = "normal.mov", sourceDuration = 5.0, outPoint = 5.0)

    @Before fun fresh() { Defaults.store = MemorySettings() }

    /** Runs `treat`, waits for the question, checks the card was gone by then, and answers it. */
    private fun run(convert: Boolean, remember: Boolean = false): List<Clip> = runBlocking {
        val ask = LogAsk()
        var cardUp = true
        val job = async(Dispatchers.Unconfined) { ask.treat(listOf(log, normal), { cardUp = false }) { mapOf(log.id to Kind.appleLog) } }
        repeat(100) { if (ask.asking == null) yield() }
        assertEquals(listOf(Kind.appleLog), ask.asking)
        assertFalse("the import card must be gone when the LOG question shows", cardUp)
        ask.answer(convert, remember)
        assertNull(ask.asking)
        job.await()
    }

    @Test fun convertPutsLogNeutralOnTheLogClipOnly() {
        val out = run(convert = true)
        assertEquals("logNeutral", out[0].filter?.id)
        for (k in Kind.entries) assertTrue(k.filter, FilterLibrary.log.any { it.id == k.filter } && LUTLibrary.isLut(k.filter))
        assertNull(out[1].filter)
        assertEquals(LogFootage.Choice.ask, LogFootage.choice)
    }

    @Test fun dontConvertLeavesTheClipsFlat() { assertTrue(run(convert = false).all { it.filter == null }) }

    @Test fun dontAskAgainKeepsTheAnswer() {
        run(convert = true, remember = true)
        assertEquals(LogFootage.Choice.convert, LogFootage.choice)
        // no question any more: converted straight away
        var asked = false
        val out = runBlocking { LogAsk().treat(listOf(log, normal), { asked = true }) { mapOf(log.id to Kind.appleLog) } }
        assertFalse(asked)
        assertEquals("logNeutral", out[0].filter?.id)
        run2(LogFootage.Choice.keep) { assertNull(it[0].filter) }
    }

    private fun run2(c: LogFootage.Choice, check: (List<Clip>) -> Unit) {
        LogFootage.choice = c
        check(runBlocking { LogAsk().treat(listOf(log, normal)) { mapOf(log.id to Kind.appleLog) } })
    }

    /** A video added as a layer is asked about too, and gets the filter made for its own log (iOS 1.5.2 40). */
    @Test fun layerIsTreatedLikeAClip() = runBlocking {
        val ask = LogAsk()
        var cardUp = true
        val job = async(Dispatchers.Unconfined) { ask.layerFilter("layer.mov", { cardUp = false }) { c ->
            assertEquals(listOf("layer.mov"), c.map { it.mediaFile })
            mapOf(c[0].id to Kind.sLog3Cine)
        } }
        repeat(100) { if (ask.asking == null) yield() }
        assertEquals(listOf(Kind.sLog3Cine), ask.asking)
        assertFalse(cardUp)
        ask.answer(true, remember = false)
        val filter = job.await()
        assertEquals("sLog3Neutral", filter?.id)
        // footage in normal colors: no question, no filter
        assertNull(LogAsk().layerFilter("layer.mov") { emptyMap() })
        // the filter lands on the layer
        val m = EditorModel(Project(name = "layer", clips = listOf(normal)), null)
        m.addVideoLayer("layer.mov", 3.0, 16.0 / 9, filter)
        assertEquals("sLog3Neutral", m.project.overlays.single().filter?.id)
    }

    @Test fun noLogClipsNoQuestion() {
        var asked = false
        val out = runBlocking { LogAsk().treat(listOf(log, normal), { asked = true }) { emptyMap() } }
        assertFalse(asked); assertNull(out[0].filter)
    }

    /** An iPhone, a Sony and an ordinary clip in one import: one question about both log clips, each gets the conversion
     *  made for its own log (iOS 1.5.2 39). */
    @Test fun mixedImportGetsItsOwnConversions() = runBlocking {
        val sony = Clip(mediaFile = "C0001.MP4", sourceDuration = 8.0, outPoint = 8.0); val wide = sony.copy(id = UUID.randomUUID(), mediaFile = "C0002.MP4")
        val ask = LogAsk()
        val job = async(Dispatchers.Unconfined) { ask.treat(listOf(sony, normal, log, wide)) { mapOf(log.id to Kind.appleLog, sony.id to Kind.sLog3Cine, wide.id to Kind.sLog3Full) } }
        repeat(100) { if (ask.asking == null) yield() }
        assertEquals(listOf(Kind.sLog3Cine, Kind.appleLog, Kind.sLog3Full), ask.asking)
        ask.answer(true, remember = false)
        assertEquals(listOf("sLog3Neutral", null, "logNeutral", "sGamut3Neutral"), job.await().map { it.filter?.id })
    }

    @Test fun theQuestionNamesTheLogAndTheFilters() {
        assertEquals("The Log Neutral filter, you can change it in Filters", LogAsk.filters(listOf(Kind.appleLog, Kind.appleLog)))
        assertEquals("The S-Gamut3 Neutral filter, you can change it in Filters", LogAsk.filters(listOf(Kind.sLog3Full)))
        assertEquals("The filters S-Log3 Neutral, Log Neutral, you can change them in Filters", LogAsk.filters(listOf(Kind.sLog3Cine, Kind.appleLog, Kind.sLog3Cine)))
        assertTrue(LogAsk.what(listOf(Kind.appleLog)).startsWith("Apple Log looks"))
        assertTrue(LogAsk.what(listOf(Kind.sLog3Cine, Kind.sLog3Full)).startsWith("Sony S-Log3 looks"))
        assertTrue(LogAsk.what(listOf(Kind.sLog3Cine, Kind.appleLog)).startsWith("Apple Log and Sony S-Log3 look"))
    }

    private fun box(name: String, vararg inside: ByteArray): ByteArray = ByteArrayOutputStream().also { o ->
        val d = DataOutputStream(o); d.writeInt(8 + inside.sumOf { it.size }); d.write(name.toByteArray()); inside.forEach { d.write(it) }
    }.toByteArray()

    /** The boxes the way iOS writes them: sound first, the video's entry with colr and (LOG) `logs`. */
    private fun movie(tag: String?): ByteArray {
        val own = listOfNotNull(box("hvcC", ByteArray(20)), box("colr", "nclc".toByteArray(), byteArrayOf(0, 9, 0, 2, 0, 9)), tag?.let { box("logs", it.toByteArray()) })
        val video = box("hvc1", ByteArray(78), *own.toTypedArray())
        fun track(entry: ByteArray) = box("trak", box("tkhd", ByteArray(84)), box("mdia", box("hdlr", ByteArray(24)), box("minf", box("stbl", box("stsd", byteArrayOf(0, 0, 0, 0, 0, 0, 0, 1), entry), box("stts", ByteArray(8))))))
        return box("ftyp", "qt  ".toByteArray(), ByteArray(8)) + box("mdat", ByteArray(500)) + box("moov", box("mvhd", ByteArray(100)), track(box("mp4a", ByteArray(28))), track(video))
    }

    @Test fun theTagIsReadFromTheFile() {
        fun read(b: ByteArray) = tmp.newFile().apply { writeBytes(b) }.let { LogTag.read(it) to LogFootage.isAppleLog(it) }
        assertEquals("com.apple.rec2020.apple-log" to true, read(movie("com.apple.rec2020.apple-log")))
        assertEquals(null to false, read(movie(null)))
        assertEquals("another curve isn't treated", "com.apple.apple-log-2" to false, read(movie("com.apple.apple-log-2")))
        // not a movie, cut off, empty
        assertNull(read("hello, this is no movie".toByteArray()).first)
        assertNull(read(movie("com.apple.rec2020.apple-log").copyOf(700)).first)
        assertNull(read(ByteArray(0)).first)
    }
}
