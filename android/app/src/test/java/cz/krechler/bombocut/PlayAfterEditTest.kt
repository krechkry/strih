package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.TimelinePlaces
import cz.krechler.bombocut.engine.ThumbnailCache
import cz.krechler.bombocut.model.*
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Test

/** 1.4.1 hotfixes (iOS PlayAfterEditTests and the timeline): Play goes on from where the edit landed, the timeline only
 *  builds what is near the screen, a frame that can't be read isn't read again and again. */
class PlayAfterEditTest {
    private fun clips(n: Int) = (0 until n).map { Clip(mediaFile = "$it.mp4", sourceDuration = 3.0) }

    @Test fun anEditWhilePlayingWinsOverTheOldPlayersClock() {
        val m = EditorModel(Project(name = "t", clips = clips(3)), null)
        m.followPlayer(4.0)
        assertEquals(4.0, m.currentTime, 0.0); assertEquals(0, m.moves)
        m.selectedClipID = m.project.clips[1].id
        m.deleteSelected()                        // the playhead lands on the cut at 3 s
        assertEquals(3.0, m.currentTime, 1e-9); assertEquals(1, m.moves)
        m.followPlayer(4.033)                     // a late tick of the old video
        assertEquals(3.0, m.currentTime, 1e-9)
        m.movesSeen = m.moves                     // the player is there now
        m.followPlayer(3.033)
        assertEquals(3.033, m.currentTime, 1e-9)
        // an edit that leaves the playhead alone is no move
        m.selectedClipID = m.project.clips[0].id
        m.mutate { it.copy(clips = it.clips.map { c -> c.copy(volume = 0.2) }) }
        assertEquals(1, m.moves)
    }

    @Test fun theTimelineBuildsOnlyWhatIsNearTheScreen() {
        val p = Project(name = "t", clips = clips(100))
        val place = TimelinePlaces(p)
        assertEquals(p.clipStarts, place.starts); assertEquals(300.0, place.duration, 1e-9)
        assertEquals((0 until 99).map { p.cutButtonTime(it) }, place.cuts)
        // 180 dp to either side of the playhead at 60 dp a second: at least its 3 s are in, wherever in the page it is
        for (t in listOf(0.0, 10.0, 11.99, 150.0)) {
            val s = TimelinePlaces.seen(Math.floor(t * 60 / 180).toInt(), 180f, 60f)
            assertTrue(s.start <= t - 3 && s.endInclusive >= t + 3)
            assertTrue(s.endInclusive - s.start < 20)
        }
    }

    @Test fun anUnreadableFrameIsNotReadOverAndOver() {
        val k = "broken@1"
        assertTrue(ThumbnailCache.mayTry(k, 0))
        ThumbnailCache.missed(k, 0)
        assertFalse(ThumbnailCache.mayTry(k, 4_000)); assertTrue(ThumbnailCache.mayTry(k, 5_000))
        for (n in 2..4) ThumbnailCache.missed(k, 0)
        assertFalse(ThumbnailCache.mayTry(k, 1_000_000))
    }
}
