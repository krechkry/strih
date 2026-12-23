package cz.krechler.bombocut

import cz.krechler.bombocut.editor.SoundLibraryFeature
import cz.krechler.bombocut.editor.ToolGroup
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS 28 (ToolBarOrderTests): the bar sorted by color group, the same order in every state. */
class ToolBarOrderTest {
    @Test fun nothingPicked() {
        val written = listOf("Split", "Adjustment", "Text", "Stack", "Overlay", "GIFs", "Add sound", "Voiceover", "Auto Mix", "BPM",
                             "Captions", "Remove silence", "Aspect", "Background")
        assertEquals(listOf("Split", "Stack", "BPM", "Text", "Captions", "Aspect", "Adjustment", "Overlay", "GIFs", "Background",
                            "Add sound", "Voiceover", "Auto Mix", "Remove silence"), ToolGroup.sorted(written))
    }

    @Test fun aClip() {
        val written = listOf("Close stack", "Split", "Captions", "Adjust", "Filters", "Effects", "Unstack", "Speed", "Slip", "Crop",
                             "Transform", "AutoZoom", "Track", "Mask", "Stabilize", "Motion blur", "Transition", "Freeze", "Reverse",
                             "Fill", "Reset", "Duplicate", "Copy as overlay", "Sound from video", "Speech", "Autotune", "Volume", "Remove silence", "Disable")
        // iOS 1.5 24: Freeze, Reverse and Copy as overlay at the end, Disable stays last
        assertEquals(listOf("Close stack", "Split", "Unstack", "Speed", "Slip", "Duplicate", "Captions",
                            "Crop", "Transform", "AutoZoom", "Track", "Fill", "Reset", "Adjust", "Filters", "Effects", "Mask",
                            "Stabilize", "Motion blur", "Transition", "Sound from video", "Speech", "Autotune", "Volume",
                            "Remove silence", "Freeze", "Reverse", "Copy as overlay", "Disable"), ToolGroup.sorted(written))
    }

    /** Area sits next to Track, which moves it (iOS 1.5.2 40). */
    @Test fun anAdjustmentLayer() {
        val written = listOf("Split", "Adjust", "Filters", "Effects", "Area", "Track", "Transition", "Opacity", "Duplicate", "Disable")
        assertEquals(listOf("Split", "Duplicate", "Area", "Track", "Adjust", "Filters", "Effects", "Transition", "Opacity", "Disable"), ToolGroup.sorted(written))
        assertEquals(ToolGroup.FRAME, ToolGroup.of("Area"))
    }

    @Test fun soundLibraryIsOn() = assertTrue(SoundLibraryFeature.on)
}
