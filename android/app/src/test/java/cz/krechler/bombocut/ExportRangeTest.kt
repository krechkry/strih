package cz.krechler.bombocut

import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.CaptionExport
import cz.krechler.bombocut.model.ExportRange
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.cutAfter
import cz.krechler.bombocut.model.blankBefore
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Export part of the timeline (iOS 1.5 08 ExportRange): the same rules and the same saved key as iOS. */
class ExportRangeTest {
    @Test fun inAndOutLikeIos() {
        assertEquals(ExportRange(2.0, 10.0), ExportRange.settingIn(null, 2.0, 10.0))
        assertNull(ExportRange.settingIn(null, 9.95, 10.0))
        // the end would come before the start: it goes to the end of the video
        assertEquals(ExportRange(6.0, 10.0), ExportRange.settingIn(ExportRange(1.0, 5.0), 6.0, 10.0))
        assertEquals(ExportRange(1.0, 4.0), ExportRange.settingOut(ExportRange(1.0, 5.0), 4.0, 10.0))
        assertEquals(ExportRange(0.0, 0.5), ExportRange.settingOut(ExportRange(1.0, 5.0), 0.5, 10.0))
        assertNull(ExportRange(9.0, 12.0).clamped(9.05))
        assertEquals(ExportRange(4.9, 5.0), ExportRange(1.0, 5.0).moving(true, 7.0, 10.0))
        assertEquals(3.0, ExportRange.snap(3.1, listOf(3.0), listOf(3.2), 0.2, 0.1)!!, 0.0)
        assertEquals(3.2, ExportRange.snap(3.25, listOf(2.0), listOf(3.2), 0.2, 0.1)!!, 0.0)
        assertNull(ExportRange.snap(5.0, listOf(2.0), listOf(3.2), 0.2, 0.1))
        assertEquals(30 to 60, ExportRange(1.0, 2.0).frames(1.0 / 30))
    }

    @Test fun savedUnderTheIosKey() {
        val p = Project(name = "p", exportRange = ExportRange(1.0, 2.5))
        val json = BomboJson.encodeToString(Project.serializer(), p)
        assertTrue(json.contains("\"exportRange\":{\"start\":1.0,\"end\":2.5}"))
        assertEquals(p.exportRange, BomboJson.decodeFromString(Project.serializer(), json).exportRange)
        assertNull(BomboJson.decodeFromString(Project.serializer(), """{"name":"x"}""").exportRange)
    }

    @Test fun srtOfThePart() {
        fun cue(t: String, a: Double, b: Double) = CaptionCue(text = t, start = a, end = b, words = emptyList())
        val caps = Captions(language = "cs", words = emptyList(), cues = listOf(cue("a", 0.5, 1.5), cue("b", 2.0, 3.0), cue("c", 5.0, 6.0)),
                            style = cz.krechler.bombocut.model.CaptionStyle())
        val srt = CaptionExport.srt(caps, 10.0, ExportRange(1.0, 2.5))
        assertEquals("1\r\n00:00:00,000 --> 00:00:00,500\r\na\r\n\r\n2\r\n00:00:01,000 --> 00:00:01,500\r\nb\r\n", srt)
    }
}

class CutAfterTest {
    @Test fun nothingAfterThePartIsRendered() {
        val clips = (0 until 3).map { cz.krechler.bombocut.model.Clip(mediaFile = "c$it.mp4", sourceDuration = 4.0, fadeOut = 0.5) }
        val p = Project(name = "p", clips = clips)
        val n = p.cutAfter(5.0)
        assertEquals(2, n.clips.size)
        assertEquals(5.0, n.duration, 1e-9)
        assertEquals(0.5, n.clips[0].fadeOut, 0.0)      // a whole clip keeps its way out
        assertEquals(0.0, n.clips[1].fadeOut, 0.0)      // the cut one doesn't fade at the cut
        assertEquals(p, p.cutAfter(20.0))
    }
}

class BlankBeforeTest {
    private fun clip(n: String) = cz.krechler.bombocut.model.Clip(mediaFile = n, sourceDuration = 4.0)

    @org.junit.Test fun clipsWellBeforeThePartPlayTheBlankAtTheSameTimes() {
        val c = listOf(clip("a.mp4"), clip("b.mp4"), clip("c.mp4"), clip("d.mp4"))
        val p = cz.krechler.bombocut.model.Project(name = "p", clips = c)
        val q = p.blankBefore(13.0, "blank.mp4", 30.0)
        // a ends at 4, b at 8 (more than 3 s before 13), c ends at 12: kept for a transition into the part
        org.junit.Assert.assertEquals(listOf("blank.mp4", "blank.mp4", "c.mp4", "d.mp4"), q.clips.map { it.mediaFile })
        org.junit.Assert.assertEquals(c.map { it.id }, q.clips.map { it.id })
        org.junit.Assert.assertEquals(p.clipStarts, q.clipStarts)
        org.junit.Assert.assertEquals(p.duration, q.duration, 1e-9)
        // a part near the start: nothing to do
        org.junit.Assert.assertSame(p, p.blankBefore(2.0, "blank.mp4", 30.0))
    }

    @org.junit.Test fun aStackedClipStays() {
        val c = listOf(clip("a.mp4"), clip("b.mp4"), clip("c.mp4"), clip("d.mp4"))
        val p = cz.krechler.bombocut.model.Project(name = "p", clips = c, stacks = listOf(cz.krechler.bombocut.model.ClipStack(clipIDs = listOf(c[0].id))))
        org.junit.Assert.assertEquals(listOf("a.mp4", "blank.mp4", "c.mp4", "d.mp4"), p.blankBefore(13.0, "blank.mp4", 30.0).clips.map { it.mediaFile })
    }
}
