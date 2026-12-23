package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.setStackMembers
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.CaptionWord
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SpeedPoint
import cz.krechler.bombocut.model.followFootage
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.util.UUID

/** Captions, layers and sounds follow the footage they belong to when clips are cut, moved or change their speed. The same
 *  cases and numbers as on the iPhone (Tests/FollowFootageTests.swift, StackMoveTests.swift). */
class FollowFootageTest {
    private fun text(s: String, start: Double, duration: Double) = Overlay(kind = OverlayKind.Text(s), start = start, duration = duration)
    private fun sound(start: Double) = AudioItem(file = "m.m4a", name = "m", sourceDuration = 60.0, start = start, duration = 4.0)
    private fun whole(media: String, length: Double) = Clip(mediaFile = media, sourceDuration = length, inPoint = 0.0, outPoint = length)

    /** Two files, three clips of 10 s, ten words a clip (one a second, 0.6 s long), five words on a line. */
    private fun project(): Project {
        fun clip(m: String, a: Double, b: Double) = Clip(mediaFile = m, sourceDuration = 40.0, inPoint = a, outPoint = b)
        val words = (0 until 30).map { CaptionWord("slovo$it", it + 0.2, it + 0.8) }
        val cues = words.chunked(5).map { w -> CaptionCue(start = w[0].start, end = w[4].end, text = w.joinToString(" ") { it.text }, words = w) }
        return Project(name = "t", clips = listOf(clip("a.mov", 0.0, 10.0), clip("b.mov", 5.0, 15.0), clip("a.mov", 20.0, 30.0)),
                       captionTracks = listOf(Captions("cs", words, cues, CaptionStyle())))
    }

    private fun Project.cues() = captionTracks[0].cues
    private fun Project.withCue(k: Int, change: (CaptionCue) -> CaptionCue) =
        copy(captionTracks = listOf(captionTracks[0].copy(cues = cues().mapIndexed { i, q -> if (i == k) change(q) else q })))

    /** This stretch of the first clip's footage goes out and the gap closes. */
    private fun cut(p: Project, from: Double, to: Double): Project {
        val c = p.clips[0]
        val pieces = if (from > c.inPoint) listOf(c.copy(outPoint = from), c.copy(id = UUID.randomUUID(), inPoint = to)) else listOf(c.copy(inPoint = to))
        return p.copy(clips = pieces + p.clips.drop(1)).followFootage(p)
    }

    private fun near(want: List<Double>, got: List<Double>) {
        assertEquals("$want / $got", want.size, got.size)
        want.zip(got).forEach { (w, g) -> assertEquals("$want / $got", w, g, 0.01) }
    }

    @Test fun lineStartsWithTheFirstWordThatStayed() {
        val q = cut(project(), 0.0, 1.9).cues()
        assertEquals(6, q.size)
        assertEquals("slovo2 slovo3 slovo4", q[0].text)
        near(listOf(0.3, 2.9, 3.3), listOf(q[0].start, q[0].end, q[1].start))
    }

    @Test fun lineLastsOverACutInsideIt() {
        val q = cut(project(), 2.0, 3.0).cues()
        assertEquals(6, q.size)
        assertEquals("slovo0 slovo1 slovo3 slovo4", q[0].text)
        assertEquals(3.8, q[0].end, 0.01)
        near(listOf(0.2, 1.2, 2.2, 3.2), q[0].words.map { it.start })
    }

    @Test fun lineIsGoneOnlyWithAllItsWords() {
        val q = cut(project(), 0.0, 5.1).cues()
        assertEquals(5, q.size)
        assertEquals("slovo5 slovo6 slovo7 slovo8 slovo9", q[0].text)
    }

    /** Several pauses taken out of one line (Remove silence): it goes on to its last word and keeps its tail. */
    @Test fun lineLastsOverMoreCuts() {
        val p = project().withCue(0) { it.copy(end = 4.95) }
        val pieces = listOf(0.0 to 0.9, 1.1 to 1.9, 2.1 to 2.9, 3.1 to 10.0).mapIndexed { k, (a, b) ->
            p.clips[0].copy(id = if (k > 0) UUID.randomUUID() else p.clips[0].id, inPoint = a, outPoint = b)
        }
        val q = p.copy(clips = pieces + p.clips.drop(1)).followFootage(p).cues()[0]
        assertEquals(p.cues()[0].text, q.text)
        assertEquals(4.35, q.end, 0.01)
    }

    /** A line over two clips keeps its length when something else on the timeline changes. */
    @Test fun lineOverTwoClipsStaysWhole() {
        val whole = project().withCue(1) { it.copy(end = 11.5, words = it.words + CaptionWord("konec", 10.9, 11.4)) }
        val p = whole.copy(captionTracks = listOf(whole.captionTracks[0].copy(cues = whole.cues().filterIndexed { i, _ -> i != 2 })))
        val n = p.copy(clips = p.clips.take(2) + p.clips[2].copy(outPoint = 29.0)).followFootage(p)
        assertEquals(11.5, n.cues()[1].end, 0.01)
    }

    /** The other half of a line moved elsewhere: the line stays where its first half is, it doesn't stretch there. */
    @Test fun lineDoesNotReachOverOtherClips() {
        val p = project()
        val (a, b) = EditorModel.clipHalves(p.clips[0], 2.0)!!
        val n = p.copy(clips = listOf(a, p.clips[1], p.clips[2], b)).followFootage(p)
        assertEquals(2.0, n.cues().first { it.id == p.cues()[0].id }.end, 0.03)
    }

    /** The text of a line that was rewritten stays as it was written, line breaks of the others stay too. */
    @Test fun textOfTheLine() {
        val p = project().withCue(0) { it.copy(text = "Slovo0 slovo1,\nslovo2 slovo3 slovo4") }
        assertEquals("Slovo0 slovo1,\nslovo3 slovo4", cut(p, 2.0, 3.0).cues()[0].text)
        assertEquals("Slovo0\nslovo2 slovo3 slovo4", cut(p, 1.0, 2.0).cues()[0].text)
        assertEquals("Úplně jiný text", cut(p.withCue(0) { it.copy(text = "Úplně jiný text") }, 2.0, 3.0).cues()[0].text)
    }

    /** A word made big or small by tapping (Stacked emphasis) stays that way when its clip is cut or moved. */
    @Test fun bigWordsStayBig() {
        val p = project().withCue(0) { q -> q.copy(words = q.words.mapIndexed { i, w -> w.copy(big = if (i == 3) true else if (i == 4) false else null) }) }
        assertEquals(listOf(null, true, false), cut(p, 0.0, 1.9).cues()[0].words.map { it.big })
    }

    /** A text and a sound whose very start was cut out start with the first moment under them that stayed. */
    @Test fun layerAndSoundStartWithWhatStayed() {
        val p = project().copy(overlays = listOf(text("a", 1.0, 4.0), text("b", 6.0, 2.0)), audio = listOf(sound(1.0)))
        val n = cut(p, 0.0, 3.0)
        near(listOf(0.0, 3.0), n.overlays.map { it.start })
        assertEquals(0.0, n.audio[0].start, 0.01)
        // cut in the middle of the clip: from its end on
        val m = cut(p, 0.5, 3.0)
        assertEquals(0.5, m.overlays[0].start, 0.01)
        assertEquals(0.5, m.audio[0].start, 0.01)
    }

    /** Nothing under a layer stayed: it stays where it was, like before. */
    @Test fun layerWithNoFootageLeftStays() {
        val p = project().copy(overlays = listOf(text("a", 1.0, 1.0)))
        assertEquals(1.0, cut(p, 0.0, 3.0).overlays[0].start, 0.001)
    }

    /** A layer added in the same edit was placed on the new timeline already. */
    @Test fun aNewLayerStaysWhereItWasPut() {
        val p = project()
        val n = p.copy(clips = p.clips.drop(1), overlays = listOf(text("new", 12.0, 1.0))).followFootage(p)
        assertEquals(12.0, n.overlays[0].start, 1e-9)
    }

    private fun starts(m: EditorModel) = listOf(m.project.cues()[0].start, m.project.overlays[0].start, m.project.audio[0].start)

    /** A clip dropped into a fast Stack plays fast right away: what comes after it follows by its real length. */
    @Test fun clipPutIntoAFastStack() {
        val base = project()
        val clips = listOf(base.clips[0], whole("c.mov", 10.0)) + base.clips.drop(1)
        val x = CaptionWord("x", 12.0, 13.0)
        val p = base.copy(clips = clips, stacks = listOf(ClipStack(clipIDs = listOf(clips[0].id, clips[1].id), speed = 2.0)),
                          captionTracks = listOf(base.captionTracks[0].copy(words = listOf(x), cues = listOf(CaptionCue(start = 12.0, end = 14.0, text = "x", words = listOf(x))))),
                          overlays = listOf(text("a", 12.0, 2.0)), audio = listOf(sound(12.0))).syncStackSpeeds()   // 0...5, 5...10, 10...20, 20...30
        val m = EditorModel(p, null)
        val d = whole("d.mov", 4.0)
        m.mutate { q -> q.copy(clips = q.clips.take(1) + d + q.clips.drop(1)) }
        assertEquals(3, m.project.stacks[0].clipIDs.size)
        assertEquals(32.0, m.project.duration, 0.001)          // 4 s at 2x
        near(listOf(14.0, 14.0, 14.0), starts(m))
        // out of the Stack again: it plays 4 s, everything after it moves with it
        m.mutate { q -> q.copy(clips = q.clips.filter { it.id != d.id } + q.clips[1]).leaveStackIfMovedAway(d.id) }
        near(listOf(12.0, 12.0, 12.0), starts(m))
    }

    /** Reverse on a clip with a trimmed start, and back again: what is over it stays where it was. */
    @Test fun reverseMovesNothing() {
        val even = project()
        val curved = even.clips[1].copy(speedCurve = listOf(SpeedPoint(0.0, 1.0), SpeedPoint(0.5, 3.0), SpeedPoint(1.0, 1.0)))
        val p = even.copy(clips = listOf(even.clips[0], curved, even.clips[2])).followFootage(even)
            .copy(overlays = listOf(text("a", 11.0, 2.0), text("b", 2.0, 1.0)), audio = listOf(sound(12.0)))
        fun times(q: Project) = q.cues().flatMap { listOf(it.start, it.end) } + q.captionTracks[0].words.map { it.start } + q.overlays.map { it.start } + q.audio.map { it.start }
        val m = EditorModel(p, null)
        m.setReversed(curved.id, "r.mov", 10.0)
        assertEquals("r.mov", m.project.clips[1].mediaFile)
        assertEquals(6, m.project.cues().size)
        near(times(p), times(m.project))
        m.unreverse(curved.id)
        assertNull(m.project.clips[1].reversed)
        assertEquals(5.0, m.project.clips[1].inPoint, 0.001)
        near(times(p), times(m.project))
    }

    /** A Stack with its own speed that gets another clip in front, or gives one up at an end and takes one at the other: its
     *  layers stay on their moments, and so does everything after it. */
    @Test fun membersOfAFastStackKeepTheirPlace() {
        val clips = (0 until 4).map { whole("$it.mov", 4.0) }
        val mine = text("A", 9.6, 0.4)     // 3.2 s into the third clip
        val after = text("B", 11.0, 1.0)   // 1 s into the fourth
        val st = ClipStack(clipIDs = listOf(clips[2].id), layerIDs = listOf(mine.id), speed = 2.0)
        val m = EditorModel(Project(name = "fast", clips = clips, overlays = listOf(mine, after), stacks = listOf(st)).cleanStacks(), null)
        fun start(o: Overlay) = m.project.overlays.first { it.id == o.id }.start
        near(listOf(0.0, 4.0, 8.0, 10.0), m.project.clipStarts)
        m.setStackMembers(st.id, setOf(clips[1].id, clips[2].id, mine.id))
        near(listOf(0.0, 4.0, 6.0, 8.0), m.project.clipStarts)
        assertEquals(listOf(mine.id), m.project.stacks[0].layerIDs)
        near(listOf(7.6, 9.0), listOf(start(mine), start(after)))
        // the second clip out, the fourth in: as long as before, but not the same Stack moved
        m.setStackMembers(st.id, setOf(clips[2].id, clips[3].id, mine.id))
        near(listOf(0.0, 4.0, 8.0, 10.0), m.project.clipStarts)
        assertEquals(listOf(mine.id), m.project.stacks[0].layerIDs)
        near(listOf(9.6, 10.5), listOf(start(mine), start(after)))
    }

    /** Its own volume and fades change no times: nothing moves. */
    @Test fun membersOfAQuietStackMoveNothing() {
        val clips = (0 until 4).map { whole("$it.mov", 4.0) }
        val mine = text("A", 8.5, 1.0)
        val st = ClipStack(clipIDs = listOf(clips[1].id, clips[2].id), layerIDs = listOf(mine.id), volume = 0.5, fadeIn = 1.0)
        val m = EditorModel(Project(name = "quiet", clips = clips, overlays = listOf(mine), stacks = listOf(st)), null)
        m.setStackMembers(st.id, setOf(clips[2].id, clips[3].id, mine.id))
        assertEquals(8.5, m.project.overlays[0].start, 1e-6)
        assertEquals(listOf(mine.id), m.project.stacks[0].layerIDs)
    }
}
