package cz.krechler.bombocut

import cz.krechler.bombocut.engine.EndCard
import cz.krechler.bombocut.engine.ExportSettings
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test
import java.util.UUID

/** The BOMBOCUT end card after the last clip (iOS EndCard). */
class EndCardTest {
    @Test fun oneClipMoreAfterTheLastWithAPlainCut() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 3.0)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 2.0, cut = CutTransition(MotionAnim.fade, 0.5))
        val p = Project(name = "t", clips = listOf(a, b))
        val e = EndCard.appended(p, 1.2)
        assertEquals(3, e.clips.size)
        assertEquals(UUID.fromString("B0B0CA7D-0000-4000-8000-00000000E0DC"), e.clips.last().id)
        assertEquals("endcard-v1.mp4", e.clips.last().mediaFile)
        assertNull(e.clips.last().cut)
        assertEquals(p.duration + 1.2, e.duration, 1e-9)
        // nothing else moves
        assertEquals(p.clips, e.clips.dropLast(1))
        assertEquals(0, EndCard.appended(Project(name = "empty")).clips.size)
    }

    @Test fun offUnlessAsked() {
        assertFalse(ExportSettings(720, 1280, 30.0, 4.0, false).endCard)
    }
}
