package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.SilenceReader
import cz.krechler.bombocut.editor.removeSilence
import cz.krechler.bombocut.editor.silenceMergeStack
import cz.krechler.bombocut.editor.silenceTargets
import cz.krechler.bombocut.engine.Silence
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.MemorySettings
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test

/** Tests/SilenceTests.swift, and what Remove silence does to the project (Merge into Stack, iOS 1.5.2 35). */
class SilenceTest {
    @Before fun fresh() { Defaults.store = MemorySettings() }

    /** Loudness steps: -20 dB speech, -60 dB pauses; `pattern` is (seconds, speaking). */
    private fun levels(vararg pattern: Pair<Double, Boolean>): List<Float> =
        pattern.flatMap { (len, talk) -> List((len * Silence.rate).toInt()) { if (talk) -20f else -60f } }

    @Test fun pausesAreFoundAndShortOnesStay() {
        val lv = levels(0.5 to false, 2.0 to true, 0.3 to false, 2.0 to true, 1.0 to false, 1.0 to true)
        val q = Silence.quiet(lv, -40.0, 0.5)
        assertEquals(2, q.size)
        assertEquals(0.0, q[0].start, 0.011)
        assertEquals(4.8, q[1].start, 0.011)
        assertEquals(5.8, q[1].endInclusive, 0.011)
    }

    @Test fun aBlipDoesNotBreakAPause() {
        val lv = levels(1.0 to true, 1.0 to false, 1.0 to true).toMutableList()
        lv[150] = -10f
        val q = Silence.quiet(lv, -40.0, 0.5)
        assertEquals(1, q.size)
        assertEquals(1.0, q[0].endInclusive - q[0].start, 0.011)
    }

    @Test fun cutsKeepAroundSpeech() {
        val s = Silence.Settings(before = 0.1, after = 0.2)
        val cuts = Silence.cuts(listOf(0.0..0.5, 3.0..4.0, 6.0..7.0), 7.0, s)
        assertEquals(3, cuts.size)
        assertEquals(0.0, cuts[0].start, 0.0)
        assertEquals(0.4, cuts[0].endInclusive, 1e-9)
        assertEquals(3.2, cuts[1].start, 1e-9)
        assertEquals(3.9, cuts[1].endInclusive, 1e-9)
        assertEquals(7.0, cuts[2].endInclusive, 0.0)
    }

    @Test fun autoThresholdSitsBetweenNoiseAndVoice() {
        val t = Silence.autoThreshold(levels(3.0 to true, 3.0 to false))
        assertTrue(t < -20 && t > -60)
    }

    @Test fun piecesCutTheClip() {
        val c = Clip(mediaFile = "talk.mov", sourceDuration = 20.0, inPoint = 2.0, outPoint = 12.0, fadeIn = 0.5, fadeOut = 0.4)
        val pieces = Silence.pieces(c, listOf(0.0..1.0, 4.0..5.0), 0.03)!!
        assertEquals(2, pieces.size)
        assertEquals(c.id, pieces[0].id)
        assertEquals(3.0, pieces[0].inPoint, 1e-9); assertEquals(6.0, pieces[0].outPoint, 1e-9)
        assertEquals(7.0, pieces[1].inPoint, 1e-9); assertEquals(12.0, pieces[1].outPoint, 1e-9)
        assertEquals(0.03, pieces[0].fadeOut, 1e-9)
        assertEquals(0.03, pieces[1].fadeIn, 1e-9)
        assertEquals(0.4, pieces[1].fadeOut, 1e-9)
        assertNotEquals(c.id, pieces[1].id)
    }

    @Test fun nothingToCutChangesNothing() =
        assertNull(Silence.pieces(Clip(mediaFile = "talk.mov", sourceDuration = 5.0, outPoint = 5.0), emptyList(), 0.03))

    @Test fun settingsAreRemembered() {
        assertEquals(Silence.Settings(), Silence.Settings.saved)
        assertTrue(silenceMergeStack)
        val s = Silence.Settings(threshold = -33.0, minSilence = 0.8, before = 0.2, after = 0.0, fade = 0.1)
        Silence.Settings.saved = s
        silenceMergeStack = false
        assertEquals(s, Silence.Settings.saved)
        assertFalse(silenceMergeStack)
        // what iOS writes (no threshold: Auto)
        Defaults.store.set(Silence.Settings.key, """{"minSilence":0.7,"before":0.1,"after":0.15,"fade":0.03}""")
        assertEquals(Silence.Settings(minSilence = 0.7), Silence.Settings.saved)
    }

    // MARK: On the project

    private fun clip(n: String, still: Boolean = false) = Clip(mediaFile = n, sourceDuration = 4.0, outPoint = 4.0, still = still)

    /** 1 s talk, 1 s pause, 2 s talk in each of these clips. */
    private fun model(p: Project, talking: List<Clip> = p.clips) = EditorModel(p, null).also { m ->
        for (c in talking) m.silence.levels[SilenceReader.key(c)] = levels(1.0 to true, 1.0 to false, 2.0 to true)
    }

    @Test fun thePiecesBecomeOneStackInOneUndo() {
        val a = clip("a.mov"); val b = clip("b.mov")
        val m = model(Project(name = "P", clips = listOf(a, b)))
        assertTrue(m.removeSilence(m.silenceTargets(all = true), Silence.Settings(), stack = true))
        assertEquals(4, m.project.clips.size)
        assertEquals(2, m.project.stacks.size)
        assertEquals(m.project.clips.map { it.id }, m.project.stacks.sortedBy { s -> m.project.clips.indexOfFirst { it.id == s.clipIDs[0] } }.flatMap { it.clipIDs })
        m.undo()
        assertEquals(listOf(a.id, b.id), m.project.clips.map { it.id })
        assertTrue(m.project.stacks.isEmpty())
        assertFalse(m.canUndo)
    }

    @Test fun withoutTheSwitchNoStack() {
        val m = model(Project(name = "P", clips = listOf(clip("a.mov"))))
        m.removeSilence(m.silenceTargets(true), Silence.Settings(), stack = false)
        assertEquals(2, m.project.clips.size)
        assertTrue(m.project.stacks.isEmpty())
    }

    /** The last clip of a Stack: its pieces stay in (they used to fall out on Android). */
    @Test fun aClipInAStackKeepsItsPiecesInIt() {
        for (k in 0..1) {
            val a = clip("a.mov"); val b = clip("b.mov"); val c = clip("c.mov")
            val st = ClipStack(clipIDs = listOf(a.id, b.id), opacity = 0.5)
            val m = model(Project(name = "P", clips = listOf(a, b, c), stacks = listOf(st)))
            m.selectedClipID = listOf(a, b)[k].id
            assertTrue(m.removeSilence(m.silenceTargets(false), Silence.Settings(), stack = true))
            assertEquals(4, m.project.clips.size)
            assertEquals(1, m.project.stacks.size)
            assertEquals(st.id, m.project.stacks[0].id)
            assertEquals(m.project.clips.take(3).map { it.id }, m.project.stacks[0].clipIDs)
            assertEquals(0.5, m.project.stacks[0].opacity, 0.0)
        }
    }

    @Test fun onePieceMakesNoStack() {
        val a = clip("a.mov")
        val m = model(Project(name = "P", clips = listOf(a)), emptyList())
        m.silence.levels[SilenceReader.key(a)] = levels(1.0 to false, 3.0 to true)
        assertTrue(m.removeSilence(m.silenceTargets(true), Silence.Settings(), stack = true))
        assertEquals(1, m.project.clips.size)
        assertEquals(0.9, m.project.clips[0].inPoint, 1e-9)
        assertTrue(m.project.stacks.isEmpty())
    }

    @Test fun stillsAreLeftOutAndNothingToCutSaysSo() {
        val still = clip("p.jpg", still = true); val a = clip("a.mov")
        val m = model(Project(name = "P", clips = listOf(still, a)), emptyList())
        assertEquals(listOf(a.id), m.silenceTargets(true).map { it.id })
        assertNull(m.silence.cuts(a, Silence.Settings()))
        // no sound at all: nothing to cut, not "still reading"
        m.silence.levels[SilenceReader.key(a)] = emptyList()
        assertNotNull(m.silence.cuts(a, Silence.Settings()))
        assertFalse(m.removeSilence(m.silenceTargets(true), Silence.Settings(), stack = true))
        assertFalse(m.canUndo)
        assertNotNull(m.toastNote)
    }
}
