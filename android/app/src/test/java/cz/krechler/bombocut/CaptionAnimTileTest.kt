package cz.krechler.bombocut

import cz.krechler.bombocut.editor.CaptionAnimPose
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.RGBA
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Captions > Style > Animation tiles (iOS CaptionAnimTile): the loop's poses. */
class CaptionAnimTileTest {
    private val plain = CaptionStyle()
    private val preset = CaptionTemplate.builtIns.associate { it.name to it.style }

    @Test fun everyAnimationHasATile() {
        for (a in CaptionAnim.entries) assertEquals(3, CaptionAnimPose.line(a, plain, 3, 0.5, 12).words.size)
    }

    @Test fun inHoldOut() {
        assertEquals(0.0, CaptionAnimPose.line(CaptionAnim.fade, plain, 3, 0.0).opacity, 1e-9)
        assertEquals(1.0, CaptionAnimPose.line(CaptionAnim.fade, plain, 3, 0.5).opacity, 1e-9)
        assertEquals(0.0, CaptionAnimPose.line(CaptionAnim.fade, plain, 3, 0.98).opacity, 1e-9)
        assertEquals(16.0, CaptionAnimPose.line(CaptionAnim.slide, plain, 3, 0.0).drop, 1e-9)
        assertEquals(0.55, CaptionAnimPose.line(CaptionAnim.pop, plain, 3, 0.0).scale, 1e-9)
        assertEquals(1.0, CaptionAnimPose.line(CaptionAnim.none, plain, 3, 0.95).opacity, 1e-9)
    }

    @Test fun wordsComeInOneByOne() {
        val l = CaptionAnimPose.line(CaptionAnim.words, plain, 3, 0.25)
        assertEquals(listOf(true, true, false), l.words.map { it.visible })
        assertEquals(1, l.spoken)
        val p = CaptionAnimPose.line(CaptionAnim.popWords, plain, 3, 0.41)
        assertTrue(p.words[2].visible); assertTrue(p.words[2].scale < 1)
    }

    @Test fun theSpokenWordLightsJumpsOrGetsItsBox() {
        val h = CaptionAnimPose.line(CaptionAnim.highlight, plain, 3, 0.3)
        assertEquals(1, h.spoken)
        assertEquals(plain.highlight, h.words[1].ink); assertEquals(plain.text, h.words[0].ink)
        val box = CaptionAnimPose.line(CaptionAnim.highlight, preset["Box highlight"]!!, 3, 0.3)
        assertTrue(box.words[1].box != null); assertNull(box.words[0].box)
        val b = CaptionAnimPose.line(CaptionAnim.bounce, plain, 3, 0.1)
        assertTrue(b.words[0].lift > 0); assertEquals(0.0, b.words[1].lift, 0.0)
    }

    @Test fun brainrotsSpokenWordInItsColorMixedFontsInFontTwo() {
        val br = preset["Brainrot"]!!
        val l = CaptionAnimPose.line(CaptionAnim.bounce, br, 3, 0.3)
        assertEquals(br.activeInk(1), l.words[1].ink)
        assertEquals(RGBA.white, l.words[0].ink)
        val mix = preset["Mixed font"]!!
        assertEquals(1, CaptionAnimPose.mixIndex(mix, listOf("Ride", "with", "us"), 2))
        assertEquals(1, CaptionAnimPose.mixIndex(mix, listOf("Ride", "with", "us"), null))
        assertNull(CaptionAnimPose.mixIndex(plain, listOf("Ride"), 0))
    }

    @Test fun typewriterTypesTheLetters() {
        val l = CaptionAnimPose.line(CaptionAnim.typewriter, plain, 3, 0.35, 12)
        assertEquals(6, l.typed)
        assertEquals(12, CaptionAnimPose.line(CaptionAnim.typewriter, plain, 3, 0.8, 12).typed)
        assertFalse(CaptionAnimPose.line(CaptionAnim.typewriter, plain, 3, 0.8, 12).cursor)
    }
}
