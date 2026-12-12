package cz.krechler.bombocut

import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.Strings
import cz.krechler.bombocut.editor.AddIsland
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.LaneLayout
import cz.krechler.bombocut.editor.newCaptionTrackFromLane
import cz.krechler.bombocut.editor.openCaptionTrackFromLane
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File

/** The + column left of the timeline (iOS EditorView addIsland). */
class AddIslandTest {
    /** The layers lane is always there, tall enough for + Text and + Overlay (iOS lanes.layers, Pro). */
    @Test fun layersLane() {
        assertEquals(LaneLayout.empty * 2 + LaneLayout.gap, LaneLayout.layersLane(0, island = true))
        assertEquals(LaneLayout.empty * 2 + LaneLayout.gap, LaneLayout.layersLane(1, island = true))
        assertEquals(LaneLayout.stack(3, LaneLayout.layer), LaneLayout.layersLane(3, island = true))
        assertEquals(0.dp, LaneLayout.layersLane(0, island = false))
    }

    /** + clips: Photos or Files (iOS addMenuItems); a captions mark held: Edit captions / New captions track. */
    @Test fun menus() {
        assertEquals(listOf("Photos", "Files"), AddIsland.clipItems({}, {}).map { it.first })
        assertEquals(listOf("Edit captions", "New captions track"), AddIsland.captionMenu)
    }

    /** Tap a mark: that track in the panel; hold > New captions track: the generate page for a new track. */
    @Test fun captionMarks() {
        val style = CaptionTemplate.builtIns[0].style
        fun track(t: String, a: Double) = Captions("cs", emptyList(), listOf(CaptionCue(text = t, start = a, end = a + 1, words = emptyList())), style)
        val m = EditorModel(Project(name = "t", captionTracks = listOf(track("a", 0.0), track("b", 2.0))), null)
        assertEquals("captions", m.openCaptionTrackFromLane(1))
        assertEquals(1, m.project.activeCaption)
        assertFalse(m.captionsGenerator)
        assertEquals("captions", m.newCaptionTrackFromLane())
        assertTrue(m.captionsNewTrack)
        assertTrue(m.captionsGenerator)
        assertEquals(null, m.selectedCue)
    }

    @Test fun czech() {
        val cs = Strings.fromXcstrings(File("../../Bombocut/Localizable.xcstrings").readText(), "cs")
        for (k in listOf("Photos", "Files", "Edit captions", "New captions track", "Captions track %lld", "Overlay"))
            assertNotEquals(k, cs.translate(k))
    }
}
