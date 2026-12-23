package cz.krechler.bombocut

import androidx.compose.ui.geometry.Rect
import cz.krechler.bombocut.editor.Confetti
import cz.krechler.bombocut.editor.exportSmile
import cz.krechler.bombocut.engine.ExportGuard
import cz.krechler.bombocut.engine.ExportMath
import cz.krechler.bombocut.engine.StallWatch
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.EditEffort
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class ExportGuardTest {
    @Test fun aStuckExportIsToldFromASlowOne() {
        val w = StallWatch(limit = 45.0)
        assertFalse(w.stuck(0.0, 0.0, 0))
        assertFalse("slow, but the file grows", w.stuck(44.0, 0.0, 10))
        assertFalse(w.stuck(88.0, 0.0, 20))
        assertFalse("a percent further", w.stuck(130.0, 0.01, 20))
        assertFalse(w.stuck(174.0, 0.01, 20))
        assertTrue(w.stuck(176.0, 0.01, 20))
    }

    @Test fun whatAnExportNeeds() {
        // 10 s at 16 Mbps: about 20 MB, twice, and room to spare
        val n = ExportGuard.need(10.0, 16.0)
        assertTrue("$n", n > 40_000_000 + ExportGuard.spaceFloor && n < 60_000_000 + ExportGuard.spaceFloor)
    }

    @Test fun tooLittleMemoryIsRecognised() {
        assertTrue(ExportGuard.outOfMemory(OutOfMemoryError()))
        assertTrue(ExportGuard.outOfMemory(RuntimeException("frame", IllegalStateException("glError: GL_OUT_OF_MEMORY"))))
        assertFalse(ExportGuard.outOfMemory(IllegalStateException("no encoder")))
        assertFalse(ExportGuard.outOfMemory(null))
        assertEquals("Could not read the clip.", ExportGuard.advice(3002))
        assertTrue(ExportGuard.advice(4001).startsWith("This phone couldn't make the video"))
    }

    @Test fun aTypedBitrate() {
        assertEquals(12.5, ExportMath.typedMbps("12,5")!!, 1e-9)
        assertEquals(200.0, ExportMath.typedMbps("200")!!, 1e-9)
        assertNull(ExportMath.typedMbps("")); assertNull(ExportMath.typedMbps("0")); assertNull(ExportMath.typedMbps("999"))
    }

    @Test fun theMoreOfTheEditorTheBiggerTheParty() {
        Defaults.store = MemorySettings()
        val plain = Project(name = "a", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 5.0, outPoint = 5.0, aspect = 9.0 / 16)))
        assertEquals(emptyList<EditEffort.Function>(), EditEffort.used(plain))
        assertEquals(EditEffort.Tier.low, EditEffort.tier(plain))
        val c = plain.clips[0]
        val more = plain.copy(clips = listOf(c.copy(speed = 2.0, volume = 0.5), c.copy(opacity = 0.5)))
        assertEquals(listOf(EditEffort.Function.cutting, EditEffort.Function.speed, EditEffort.Function.sound, EditEffort.Function.framing), EditEffort.used(more))
        assertEquals(EditEffort.Tier.mid, EditEffort.tier(more))
        // never the same meme twice in a row
        var last = ""
        repeat(20) { val m = EditEffort.doneMeme(more); assertTrue(m in EditEffort.Tier.mid.memes); assertNotEquals(last, m); last = m }
        assertEquals(1, Confetti.plan(0.0).first); assertEquals(14, Confetti.plan(0.0).second.size)
        assertEquals(5, Confetti.plan(1.0).first); assertEquals(230, Confetti.plan(1.0).second.size)
        val b = Confetti.plan(0.5).second[0]
        assertNull(b.at(0.0, Rect(0f, 0f, 100f, 100f))); assertNotNull(b.at(1.0, Rect(0f, 0f, 100f, 100f))); assertNull(b.at(3.0, Rect(0f, 0f, 100f, 100f)))
    }

    @Test fun heSmilesNearTheEnd() {
        assertEquals(0.0, exportSmile(0.3), 1e-9)
        assertTrue(exportSmile(0.7) < 0.3)
        assertEquals(1.0, exportSmile(1.0), 1e-9)
    }
}
