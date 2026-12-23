package cz.krechler.bombocut

import cz.krechler.bombocut.engine.LogFootage
import cz.krechler.bombocut.engine.LogTag
import cz.krechler.bombocut.home.LogAsk
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.LUTLibrary
import cz.krechler.bombocut.model.MemorySettings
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
        val job = async(Dispatchers.Unconfined) { ask.treat(listOf(log, normal), { cardUp = false }) { setOf(log.id) } }
        repeat(100) { if (ask.count == null) yield() }
        assertEquals(1, ask.count)
        assertFalse("the import card must be gone when the LOG question shows", cardUp)
        ask.answer(convert, remember)
        assertNull(ask.count)
        job.await()
    }

    @Test fun convertPutsLogNeutralOnTheLogClipOnly() {
        val out = run(convert = true)
        assertEquals("logNeutral", out[0].filter?.id)
        assertTrue(LUTLibrary.appleLog.any { it.id == LogFootage.convertFilter } && LUTLibrary.isLut(LogFootage.convertFilter))
        assertNull(out[1].filter)
        assertEquals(LogFootage.Choice.ask, LogFootage.choice)
    }

    @Test fun dontConvertLeavesTheClipsFlat() { assertTrue(run(convert = false).all { it.filter == null }) }

    @Test fun dontAskAgainKeepsTheAnswer() {
        run(convert = true, remember = true)
        assertEquals(LogFootage.Choice.convert, LogFootage.choice)
        // no question any more: converted straight away
        var asked = false
        val out = runBlocking { LogAsk().treat(listOf(log, normal), { asked = true }) { setOf(log.id) } }
        assertFalse(asked)
        assertEquals("logNeutral", out[0].filter?.id)
        run2(LogFootage.Choice.keep) { assertNull(it[0].filter) }
    }

    private fun run2(c: LogFootage.Choice, check: (List<Clip>) -> Unit) {
        LogFootage.choice = c
        check(runBlocking { LogAsk().treat(listOf(log, normal)) { setOf(log.id) } })
    }

    @Test fun noLogClipsNoQuestion() {
        var asked = false
        val out = runBlocking { LogAsk().treat(listOf(log, normal), { asked = true }) { emptySet() } }
        assertFalse(asked); assertNull(out[0].filter)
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
