package cz.krechler.bombocut

import androidx.compose.ui.graphics.Color
import cz.krechler.bombocut.editor.ToolGroup
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Tool groups and their soft icon colors, same as iOS ToolGroups.swift. */
class ToolGroupTest {
    @Test fun groupsLikeIos() {
        assertEquals(ToolGroup.CUT, ToolGroup.of("Split"))
        assertEquals(ToolGroup.LOOK, ToolGroup.of("Adjust"))
        assertEquals(ToolGroup.LOOK, ToolGroup.of("Overlay"))
        assertEquals(ToolGroup.FRAME, ToolGroup.of("Transform"))
        // Crop is its own tool again (iOS 3d01d79b), in the frame group
        assertEquals(ToolGroup.FRAME, ToolGroup.of("Crop"))
        assertEquals(ToolGroup.TEXT, ToolGroup.of("Captions"))
        assertEquals(ToolGroup.TEXT, ToolGroup.of("Import SRT"))
        assertEquals(ToolGroup.SOUND, ToolGroup.of("Remove silence"))
        assertEquals(ToolGroup.OTHER, ToolGroup.of("Delete"))
    }

    @Test fun cuttingStaysWhiteAndLimeWins() {
        assertNull(ToolGroup.CUT.tint)
        assertEquals(Color.White, ToolGroup.iconTint("Split", Color.White))
        assertEquals(Color(1.0f, 0.82f, 0.56f), ToolGroup.iconTint("Volume", Color.White))
        val lime = Color(0.8f, 1f, 0f)
        assertEquals(lime, ToolGroup.iconTint("Volume", lime))
    }

    @Test fun switchOffKeepsWhite() {
        ToolGroup.colorsOn = false
        try {
            assertEquals(Color.White, ToolGroup.iconTint("Adjust", Color.White))
        } finally {
            ToolGroup.colorsOn = true
        }
    }
}
