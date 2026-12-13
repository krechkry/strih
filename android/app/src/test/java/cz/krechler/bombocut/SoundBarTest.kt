package cz.krechler.bombocut

import cz.krechler.bombocut.app.Strings
import cz.krechler.bombocut.editor.LaneLayout
import cz.krechler.bombocut.editor.SoundBar
import cz.krechler.bombocut.editor.ToolGroup
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Test
import java.io.File

/** The sound tools (iOS b33f26f7, SoundBarTests): "Add sound" instead of one "Audio" menu, no Music (robo) in 1.4. */
class SoundBarTest {
    @Test fun soundTools() {
        assertEquals(ToolGroup.SOUND, ToolGroup.of("Add sound"))
        assertEquals(ToolGroup.SOUND, ToolGroup.of("Sound library"))
        assertEquals(ToolGroup.SOUND, ToolGroup.of("Audio"))
        assertEquals(listOf("From Files", "From a video in Photos"), SoundBar.addSoundItems({}, {}).map { it.first })
    }

    /** The + beside the timeline's sound row (iOS addIsland): Add sound's items, then Sound library; the lane is
     *  always there, empty it is just tall enough for the +. */
    @Test fun soundLanePlus() {
        assertEquals(listOf("From Files", "From a video in Photos") + (if (cz.krechler.bombocut.editor.SoundLibraryFeature.on) listOf("Sound library") else emptyList()),
                     SoundBar.laneItems({}, {}, {}).map { it.first })
        assertEquals(LaneLayout.empty, LaneLayout.soundLane(0))
        assertEquals(LaneLayout.sound, LaneLayout.soundLane(1))
    }

    @Test fun czech() {
        val cs = Strings.fromXcstrings(File("../../Bombocut/Localizable.xcstrings").readText(), "cs")
        assertEquals("Přidat zvuk", cs.translate("Add sound"))
        for (k in listOf("From Files", "From a video in Photos", "Smooth slow motion", "Invents in-between frames", "Buy for %@ to keep it off"))
            assertNotEquals(k, cs.translate(k))
    }
}
