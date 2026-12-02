package cz.krechler.bombocut

import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectTempo
import cz.krechler.bombocut.model.TapTempo
import cz.krechler.bombocut.editor.snapped
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Test

/** Project BPM (iOS Tests/TempoTests.swift, b5c2bfc): the grid, snapping, tap tempo, old projects. */
class TempoTest {
    private fun times(a: List<Double>, b: List<Double>) {
        assertEquals("$a vs $b", b.size, a.size)
        a.zip(b).forEach { (x, y) -> assertEquals(y, x, 1e-9) }
    }

    @Test fun gridAt120WithOffset() {
        val m = ProjectTempo.make(120.0, offset = 0.5).marks(0.5, 4.5)
        times(m.map { it.t }, listOf(0.5, 1.0, 1.5, 2.0, 2.5, 3.0, 3.5, 4.0, 4.5))
        assertEquals(listOf(2, 1, 1, 1, 2, 1, 1, 1, 2), m.map { it.level })
    }

    @Test fun gridRunsBackBeforeTheFirstBeat() {
        val m = ProjectTempo.make(120.0, offset = 0.5).marks(0.0, 0.6)
        times(m.map { it.t }, listOf(0.0, 0.5))
        assertEquals(listOf(1, 2), m.map { it.level })
    }

    @Test fun noteValues() {
        val t = ProjectTempo.make(120.0)
        times(t.times(0.0, 4.0, note = 1), listOf(0.0, 2.0, 4.0))
        times(t.times(0.0, 2.0, note = 2), listOf(0.0, 1.0, 2.0))
        val eighths = t.marks(0.0, 1.0, note = 8)
        times(eighths.map { it.t }, listOf(0.0, 0.25, 0.5, 0.75, 1.0))
        assertEquals(listOf(2, 0, 1, 0, 1), eighths.map { it.level })
        assertEquals(listOf(2, 1, 1, 2, 1, 1, 2), ProjectTempo.make(60.0, beatsPerBar = 3).marks(0.0, 6.0).map { it.level })
    }

    @Test fun snapLimitsTidyAndTap() {
        val t = ProjectTempo.make(120.0)
        assertEquals(1.0, t.nearest(1.2), 1e-9); assertEquals(1.5, t.nearest(1.3), 1e-9); assertEquals(0.0, t.nearest(0.1), 1e-9)
        assertEquals(10.2, ProjectTempo.make(100.0).nearest(10.31), 1e-9)
        assertEquals(60 / 128.5, ProjectTempo.make(128.5).beat, 1e-12)
        assertEquals(20.0, ProjectTempo.make(5.0).bpm, 0.0)
        assertEquals(400.0, ProjectTempo.make(9000.0).bpm, 0.0)
        assertEquals(120.0, ProjectTempo.make(Double.NaN).bpm, 0.0)
        assertEquals(1.3, ProjectTempo.tidyOffset(5.3, 120.0, 4), 1e-9)
        assertEquals(1.5, ProjectTempo.tidyOffset(-0.5, 120.0, 4), 1e-9)
        val tap = TapTempo()
        assertNull(tap.tap(10.0)); assertEquals(120.0, tap.tap(10.5)!!, 1e-9); assertEquals(120.0, tap.tap(11.0)!!, 1e-9)
        assertNull(tap.tap(20.0))
    }

    @Test fun projectsWithAndWithoutTempo() {
        val p = Project(name = "t")
        val json = BomboJson.encodeToString(Project.serializer(), p)
        assertFalse("a project without BPM writes no tempo key", json.contains("tempo"))
        assertNull(BomboJson.decodeFromString(Project.serializer(), json).tempo)
        val withTempo = p.copy(tempo = ProjectTempo.make(128.0, offset = 0.3, beatsPerBar = 3, on = false, note = 8))
        val back = BomboJson.decodeFromString(Project.serializer(), BomboJson.encodeToString(Project.serializer(), withTempo))
        assertEquals(withTempo.tempo, back.tempo)
        // what iOS writes with only the tempo
        val short = BomboJson.decodeFromString(Project.serializer(), """{"name":"x","tempo":{"bpm":90}}""")
        assertEquals(ProjectTempo.make(90.0), short.tempo)
    }
}

class TempoGridTest {
    @org.junit.Test fun gridDensityFollowsZoom() {
        // iOS: quarters 25 pt apart, beats 10, bars 12, nothing
        val t = ProjectTempo.make(120.0, note = 16)
        assertEquals(0, cz.krechler.bombocut.editor.tempoLeast(t, 200f))
        assertEquals(1, cz.krechler.bombocut.editor.tempoLeast(t, 20f))
        assertEquals(2, cz.krechler.bombocut.editor.tempoLeast(t, 6f))
        assertEquals(3, cz.krechler.bombocut.editor.tempoLeast(t, 2f))
    }
}

class TempoSnapTest {
    @org.junit.Test fun edgesSnapToTheProjectGrid() {
        val clip = cz.krechler.bombocut.model.Clip(mediaFile = "a.mp4", sourceDuration = 10.0)
        val p = Project(name = "t", clips = listOf(clip), tempo = ProjectTempo.make(120.0, offset = 0.25))
        val m = cz.krechler.bombocut.editor.EditorModel(p, null)
        m.currentTime = 9.0
        val skip = java.util.UUID.randomUUID()
        // 120 BPM from 0.25: beats at 0.25, 0.75, 1.25...; 1.3 is near 1.25
        assertEquals(1.25, m.snapped(1.3, 0.1, skip), 1e-9)
        // grid off: no beat there, stays
        val off = cz.krechler.bombocut.editor.EditorModel(p.copy(tempo = p.tempo!!.copy(on = false)), null)
        off.currentTime = 9.0
        assertEquals(1.3, off.snapped(1.3, 0.1, skip), 1e-9)
    }
}
