package cz.krechler.bombocut

import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.FontCatalog
import cz.krechler.bombocut.engine.TextRenderer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.UUID

/** The eight caption presets of 1.4 (iOS Tests/CaptionPresetTests.swift, fa38194). */
class CaptionPresetTest {
    private val b = CaptionTemplate.builtIns
    private val s = b.associate { it.name to it.style }

    @Test fun eightPresetsWithTheirOwnIds() {
        assertEquals(listOf("Clean", "Brainrot", "Box highlight", "Mixed font", "Cinematic", "Cinematic 2", "Write on basic", "Popping",
                            "Yellow Box", "Stacked emphasis", "Box karaoke", "VHS retro"),
            b.map { it.name })
        assertEquals(12, b.map { it.id }.toSet().size)
        assertEquals(UUID.fromString("00000000-0000-0000-0000-000000001421"), b[8].id)
        assertEquals(UUID.fromString("00000000-0000-0000-0000-000000001412"), b[11].id)
        assertFalse(b.any { it.id == CaptionTemplate.punchID || it.id == CaptionTemplate.boxID })
        assertTrue(b.all { it.builtIn })
        // same ids as iOS
        assertEquals(UUID.fromString("00000000-0000-0000-0000-000000001402"), b[1].id)
        assertEquals(UUID.fromString("00000000-0000-0000-0000-000000001408"), b[7].id)
    }

    @Test fun cleanIsUnchanged() {
        assertEquals(UUID.fromString("00000000-0000-0000-0000-0000000000C1"), b[0].id)
        assertEquals(CaptionTemplate.legacyBuiltIns[0].style, b[0].style)
    }

    @Test fun everyLookIsWhatItSays() {
        assertEquals(CaptionAnim.bounce, s["Brainrot"]?.anim)
        assertEquals("LuckiestGuy-Regular", s["Brainrot"]?.fontName)
        assertEquals(null, s["Brainrot"]?.wordColors)
        assertEquals(CaptionStyle.brainrotActive, s["Brainrot"]?.activeColors)
        assertEquals(true, s["Box highlight"]?.wordBox)
        assertEquals(CaptionAnim.highlight, s["Box highlight"]?.anim)
        assertEquals("InstrumentSerif-Italic", s["Mixed font"]?.mixFontName)
        assertEquals(CaptionAnim.words, s["Mixed font"]?.anim)
        assertEquals(42, s["Cinematic"]?.maxChars)
        assertEquals(true, s["Cinematic 2"]?.box)
        assertEquals(0.0, s["Cinematic 2"]!!.boxRadius!!, 0.0)
        assertEquals(true, s["Cinematic 2"]?.boxTight)
        assertEquals("Barlow-Medium", s["Cinematic 2"]?.fontName)
        assertEquals("Nunito-ExtraLight", s["Popping"]?.fontName)
        assertEquals(900.0, s["Popping"]!!.fontWeight!!, 0.0)
        assertEquals(CaptionAnim.typewriter, s["Write on basic"]?.anim)
        assertEquals(CaptionAnim.popWords, s["Popping"]?.anim)
    }

    @Test fun presetFontsComeWithTheApp() {
        for (t in b) t.style.fontName?.let { assertNotNull("${t.name}: $it", FontCatalog.source(it, t.style.fontWeight)) }
    }

    @Test fun styleFilesStayCompatible() {
        // a style without the new options writes none of them, and an older file reads as before
        val json = BomboJson.encodeToString(CaptionStyle.serializer(), CaptionStyle())
        for (k in listOf("wordColors", "shadowColor", "boxRadius", "wordBox", "mixFontName", "mixFontWeight", "boxTight", "activeColors"))
            assertFalse(k, json.contains(k))
        // an animation from a newer version falls back to Fade instead of failing the project
        val s = BomboJson.decodeFromString(CaptionStyle.serializer(), """{"anim":"spinAround","size":0.05}""")
        assertEquals(CaptionAnim.fade, s.anim)
        assertEquals(0.05, s.size, 0.0)
        val brainrot = b[1].style
        assertEquals(brainrot, BomboJson.decodeFromString(CaptionStyle.serializer(), BomboJson.encodeToString(CaptionStyle.serializer(), brainrot)))
        // what iOS writes for Brainrot's spoken word colors
        assertTrue(BomboJson.encodeToString(CaptionStyle.serializer(), brainrot).contains("\"activeColors\":[{"))
    }

    @Test fun movingWordsGoUpAndBack() {
        val (lift, scale) = TextRenderer.wordFx(CaptionAnim.bounce, 0.5)
        assertEquals(0.22, lift, 1e-9); assertEquals(1.16, scale, 1e-9)
        // the word box pops: past full size, then settles at 1
        assertEquals(0.78, TextRenderer.wordFx(CaptionAnim.highlight, 0.0).second, 1e-9)
        assertEquals(1.14, TextRenderer.wordFx(CaptionAnim.highlight, 0.4).second, 1e-9)
        assertEquals(1.0, TextRenderer.wordFx(CaptionAnim.highlight, 1.0).second, 1e-9)
        assertEquals(1.0, TextRenderer.wordFx(CaptionAnim.bounce, 0.0).second, 1e-9)
        assertEquals(0.5, TextRenderer.wordFx(CaptionAnim.popWords, 0.0).second, 1e-9)
        assertEquals(1.0, TextRenderer.wordFx(CaptionAnim.popWords, 1.0).second, 1e-9)
    }
}
