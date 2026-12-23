package cz.krechler.bombocut

import cz.krechler.bombocut.app.UIMode
import cz.krechler.bombocut.editor.ApplyKind
import cz.krechler.bombocut.editor.BasicMode
import cz.krechler.bombocut.editor.LayerApply
import cz.krechler.bombocut.editor.TextTab
import cz.krechler.bombocut.home.Steps
import cz.krechler.bombocut.model.CaptionLanguage
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

class BasicModeTest {
    @Before fun fresh() { Defaults.store = MemorySettings(); UIMode.forget() }
    @After fun back() { UIMode.forget() }

    @Test fun everybodyHasEverythingUntilTheyPick() {
        assertTrue(UIMode.isPro); assertTrue(UIMode.unset)
        UIMode.current = UIMode.basic
        assertFalse(UIMode.isPro); assertFalse(UIMode.unset)
        assertEquals("saved the way iOS saves it", "basic", Defaults.store.string("uiMode"))
        UIMode.forget()
        assertEquals(UIMode.basic, UIMode.current)
    }

    @Test fun whatBasicLeavesOut() {
        for (p in BasicMode.Picked.entries) assertTrue(BasicMode.hidden(true, p).isEmpty())
        assertEquals(setOf("Adjustment", "Stack", "Overlay"), BasicMode.hidden(false, BasicMode.Picked.nothing))
        val clip = BasicMode.hidden(false, BasicMode.Picked.clip)
        for (t in listOf("Mask", "Track", "Transition", "Copy as overlay")) assertTrue(t, t in clip)
        for (t in listOf("Split", "Captions", "Filters", "Effects", "Speed", "Crop", "Transform", "Volume", "Fill")) assertFalse(t, t in clip)
        // a layer keeps its Transition, an adjustment layer its Adjust
        assertFalse("Transition" in BasicMode.hidden(false, BasicMode.Picked.layer))
        assertTrue(BasicMode.hidden(false, BasicMode.Picked.adjustment).isEmpty())
    }

    @Test fun panelsInBasic() {
        assertFalse(BasicMode.hides(ApplyKind.speed)); assertEquals(TextTab.entries.toList(), BasicMode.textTabs)
        UIMode.current = UIMode.basic
        assertTrue(BasicMode.hides(ApplyKind.speed)); assertTrue(BasicMode.hides(ApplyKind.volume)); assertFalse(BasicMode.hides(ApplyKind.filter))
        assertTrue(BasicMode.hides(LayerApply.speed)); assertFalse(BasicMode.hides(LayerApply.font))
        assertEquals(listOf(TextTab.text, TextTab.font, TextTab.presets), BasicMode.textTabs)
        // the + Overlay lane: only when the project has a picture already
        val p = Project(name = "a", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 5.0, outPoint = 5.0)))
        assertFalse(BasicMode.overlayLane(p))
        assertFalse(BasicMode.overlayLane(p.copy(overlays = listOf(Overlay(kind = OverlayKind.Text("hi"))))))
        assertTrue(BasicMode.overlayLane(p.copy(overlays = listOf(Overlay(kind = OverlayKind.Image("a.png"))))))
    }

    @Test fun lengthsGoInSteps() {
        assertEquals(0.6, Steps.next(0.5, 0.1, 0.1..2.0), 1e-9)
        assertEquals(0.1, Steps.next(0.1, -0.1, 0.1..2.0), 1e-9)
        assertEquals(2.5, Steps.next(2.0, 0.5, 0.5..10.0), 1e-9)
        assertEquals(10.0, Steps.next(10.0, 0.5, 0.5..10.0), 1e-9)
    }

    @Test fun captionLanguagesByCountry() {
        assertEquals(setOf("en", "cs"), CaptionLanguage.suggestedSet("cz"))
        assertEquals(setOf("en", "de"), CaptionLanguage.suggestedSet("AT"))
        assertEquals(setOf("en"), CaptionLanguage.suggestedSet("US"))
        assertEquals(setOf("en"), CaptionLanguage.suggestedSet(null))
    }
}
