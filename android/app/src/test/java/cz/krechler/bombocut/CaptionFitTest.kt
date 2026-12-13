package cz.krechler.bombocut

import cz.krechler.bombocut.editor.captionFirstWords
import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.engine.Transcriber
import cz.krechler.bombocut.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Captions for one short clip (iOS Tests/CaptionFitTests.swift): the words and lines stay inside the clip, only its
 *  stretch of the timeline is read. */
class CaptionFitTest {
    private val clip = 75.0..75.5

    @Test fun aWordStampedJustBeforeTheClipStaysAndMovesIn() {
        val out = CaptionFit.words(listOf(CaptionWord("Preset", 74.86, 75.1), CaptionWord("Brainrot", 75.15, 75.45)), listOf(clip))
        assertEquals(listOf("Preset", "Brainrot"), out.map { it.text })
        assertEquals(75.0, out[0].start, 1e-4); assertEquals(75.1, out[0].end, 1e-4); assertEquals(75.45, out[1].end, 1e-4)
    }

    @Test fun aWordFarFromTheClipGoes() =
        assertEquals(listOf("tady"), CaptionFit.words(listOf(CaptionWord("mimo", 70.0, 70.3), CaptionWord("tady", 75.1, 75.3)), listOf(clip)).map { it.text })

    @Test fun theLineEndsWithTheClip() {
        val style = CaptionStyle(lines = 2, maxChars = 34)
        val cues = CaptionCutter.cues(listOf(CaptionWord("Brain", 75.05, 75.25), CaptionWord("rot", 75.28, 75.45)), style)
        assertTrue(cues.last().end > clip.endInclusive)
        val fit = CaptionFit.cues(cues, listOf(clip))
        assertEquals(75.05, fit.first().start, 1e-4); assertEquals(75.5, fit.last().end, 1e-4)
    }

    @Test fun clipsSideBySideAreOneStretch() {
        assertEquals(listOf(0.0..3.0, 5.0..6.0), CaptionFit.merged(listOf(2.0..3.0, 0.0..1.0, 1.0..2.0, 5.0..6.0)))
        val cue = CaptionCue(start = 0.8, end = 1.6, text = "a b", words = listOf(CaptionWord("a", 0.8, 0.95), CaptionWord("b", 1.1, 1.4)))
        val fit = CaptionFit.cues(listOf(cue), listOf(0.0..1.0, 1.0..2.0))[0]
        assertEquals(0.8, fit.start, 1e-4); assertEquals(1.6, fit.end, 1e-4)
    }

    @Test fun onlyTheClipsStretchIsRead() {
        val p = Project(name = "t", clips = (0 until 4).map { Clip(mediaFile = "$it.mp4", sourceDuration = 4.0) })
        assertNull(CompositionBuilder.audioTrims(p, 0, 4.5..5.0))
        assertNull(CompositionBuilder.audioTrims(p, 2, 4.5..8.0))
        val (h, t) = CompositionBuilder.audioTrims(p, 1, 4.5..5.0)!!
        assertEquals(0.5, h, 1e-9); assertEquals(3.0, t, 1e-9)
        assertEquals(0.0 to 0.0, CompositionBuilder.audioTrims(p, 1))
        // silence around it, so half a second is long enough for the model
        assertEquals(40_000, Transcriber.padded(FloatArray(8_000) { 1f }, 16_000).size)
        assertEquals(1f, Transcriber.padded(FloatArray(8_000) { 1f }, 16_000)[16_000])
    }

    @Test fun firstWordsFitARow() {
        fun caps(vararg t: String) = Captions("cs", emptyList(), t.map { CaptionCue(start = 0.0, end = 1.0, text = it, words = emptyList()) }, CaptionStyle(), null)
        assertEquals("Dneska si ukážeme", captionFirstWords(caps("", "Dneska si\nukážeme spoustu věcí")))
        assertEquals(cz.krechler.bombocut.app.loc("Ride with us"), captionFirstWords(caps()))
    }
}
