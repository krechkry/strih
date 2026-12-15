package cz.krechler.bombocut

import cz.krechler.bombocut.editor.CaptionAnimPose
import cz.krechler.bombocut.editor.CaptionStyling
import cz.krechler.bombocut.engine.TextRenderer
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionWord
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** Word rise (iOS 1.5, Tests/CaptionWordRiseTests.swift): each word rises into place on its own time. */
class CaptionWordRiseTest {
    @Test fun codableRoundTrip() {
        val s = CaptionStyle().copy(anim = CaptionAnim.wordRise)
        val json = BomboJson.encodeToString(CaptionStyle.serializer(), s)
        assertTrue(json.contains("\"wordRise\""))
        assertEquals(CaptionAnim.wordRise, BomboJson.decodeFromString(CaptionStyle.serializer(), json).anim)
        assertEquals("Word rise", CaptionAnim.wordRise.title)
    }

    @Test fun curveStartsFastAndSettles() {
        val e = TextRenderer::riseEase
        assertEquals(0.0, e(0.0), 1e-9); assertEquals(1.0, e(1.0), 1e-9)
        assertEquals(1.0, e(2.0), 1e-9); assertEquals(0.0, e(-1.0), 1e-9)
        // one frame at 30 fps already more than half way, 0.9 within the first third
        assertTrue(e(1.0 / 30 / TextRenderer.riseTime) > 0.5)
        assertTrue(e(0.3) > 0.9)
        assertTrue(e(0.5) < 0.99)
        var last = 0.0; var lastStep = 1.0
        for (i in 1..60) {
            val v = e(i / 60.0)
            assertTrue(v > last); assertTrue(v - last < lastStep)
            lastStep = v - last; last = v
        }
        assertTrue(TextRenderer.riseTime <= 0.6)
    }

    @Test fun shownInFullOnceTheLastWordIsUp() {
        val words = listOf(CaptionWord("Ride", 0.0, 0.5), CaptionWord("with", 1.0, 1.4), CaptionWord("us", 2.0, 2.5))
        val cue = CaptionCue(start = 0.0, end = 3.0, text = "Ride with us", words = words)
        val w = CaptionStyling.fullyShown(cue, CaptionAnim.wordRise)
        assertEquals(2.0 + TextRenderer.riseTime, w.start, 1e-9)
        assertEquals(w.endInclusive, CaptionStyling.bestFrame(cue, CaptionAnim.wordRise), 1e-9)
    }

    @Test fun tileWordsRiseOneAfterAnother() {
        val p = CaptionAnimPose.line(CaptionAnim.wordRise, CaptionStyle(), 3, 0.1)
        assertTrue(p.words[0].visible); assertTrue(!p.words[2].visible)
        assertTrue(p.words[0].rise!! > 0.9)
    }
}
