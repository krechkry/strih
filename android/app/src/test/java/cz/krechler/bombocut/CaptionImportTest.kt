package cz.krechler.bombocut

import cz.krechler.bombocut.model.CaptionImport
import cz.krechler.bombocut.model.CaptionStyle
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.fail
import org.junit.Test
import java.io.File

/**
 * shared/srt: the same .srt files the iPhone's CaptionImportSharedTests reads (BOM, CRLF, Windows-1250, dots,
 * tags, loose blocks, broken files), with the lines both apps must find. Plus the iOS CaptionImportTests rules.
 */
class CaptionImportTest {
    @Serializable data class Want(val start: Double, val end: Double, val text: String)
    @Serializable data class Case(val file: String, val cues: List<Want>? = null, val error: String? = null)
    @Serializable data class Fixture(val about: String = "", val cases: List<Case>)

    @Test fun sharedFiles() {
        val dir = File("../../shared/srt")
        val fixture = Json { ignoreUnknownKeys = true }.decodeFromString(Fixture.serializer(), File(dir, "expected.json").readText())
        assert(fixture.cases.isNotEmpty())
        for (c in fixture.cases) {
            val data = File(dir, c.file).readBytes()
            if (c.error != null) {
                try { CaptionImport.parse(data); fail("${c.file}: should fail") } catch (e: CaptionImport.Failure) {
                    assertEquals(c.file, c.error, e.code)
                }
                continue
            }
            val got = CaptionImport.parse(data)
            assertEquals(c.file, c.cues!!.map { it.text }, got.map { it.text })
            assertEquals(c.file, c.cues.map { it.start }, got.map { it.start })
            assertEquals(c.file, c.cues.map { it.end }, got.map { it.end })
        }
    }

    @Test fun seconds() {
        assertEquals(3725.5, CaptionImport.seconds("01:02:05,500")!!, 1e-9)
        assertEquals(3725.5, CaptionImport.seconds("1:02:05.5")!!, 1e-9)
        assertEquals(125.25, CaptionImport.seconds("02:05,250")!!, 1e-9)
        assertNull(CaptionImport.seconds("00:61:00,000"))
        assertNull(CaptionImport.seconds("ahoj"))
    }

    @Test fun captionsEndAndOverlap() {
        val cues = listOf(CaptionImport.Cue(0.0, 3.0, "a"), CaptionImport.Cue(2.0, 6.0, "b"), CaptionImport.Cue(8.0, 9.0, "c"))
        val c = CaptionImport.captions(cues, "en", CaptionStyle(), null, 5.0)
        assertEquals(listOf("a", "b"), c.cues.map { it.text })
        assertEquals(listOf(2.0, 5.0), c.cues.map { it.end })
        assertEquals(listOf(2.0), c.cuts)
        try { CaptionImport.captions(listOf(cues[2]), "en", CaptionStyle(), null, 5.0); fail() } catch (e: CaptionImport.Failure) {
            assertEquals("pastEnd", e.code)
        }
    }

    @Test fun adding() {
        val old = CaptionImport.captions(listOf(CaptionImport.Cue(0.0, 1.0, "stará jedna"), CaptionImport.Cue(2.0, 3.0, "stará dvě")),
                                         "cs", CaptionStyle(caps = true), null, 10.0)
        val c = CaptionImport.adding(listOf(CaptionImport.Cue(2.5, 4.0, "nová")), old, 10.0)
        assertEquals(listOf("stará jedna", "nová"), c.cues.map { it.text })
        assertEquals(listOf("stará", "jedna", "nová"), c.words.map { it.text })
        assert(c.style.caps)
        assertEquals(listOf("Ahoj", "řeko"), CaptionImport.captions(listOf(CaptionImport.Cue(1.0, 2.5, "Ahoj řeko")), "cs", CaptionStyle(), null, 0.0)
            .cues.first().words.map { it.text })
    }
}
