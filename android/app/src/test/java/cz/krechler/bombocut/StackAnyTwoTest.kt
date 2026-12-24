package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.pickAll
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.stackOf
import cz.krechler.bombocut.model.stackableCount
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** Any two media make a Stack (iOS 1.6 05, StackAnyTwoTests.swift). */
class StackAnyTwoTest {
    /** Four clips of 2 s, a text over the first, another over the last. */
    private val p = Project(name = "any two", clips = List(4) { Clip(mediaFile = "a.mp4", sourceDuration = 2.0) },
                            overlays = listOf(0.5, 6.5).map { Overlay(kind = OverlayKind.Text("x"), start = it, duration = 1.0) })

    @Test fun aClipAndALayer() {
        assertEquals(6, p.stackableCount)
        val s = p.stackOf(setOf(p.clips[0].id, p.overlays[0].id))!!
        assertEquals(listOf(p.clips[0].id), s.stack.clipIDs)
        assertEquals(listOf(p.overlays[0].id), s.stack.layerIDs)
        assertFalse(s.reached)
    }

    @Test fun aLayerElsewhereBringsTheClipsBetween() {
        val m = EditorModel(p, null)
        assertTrue(m.stackClips(setOf(p.clips[1].id, p.overlays[1].id)))
        assertEquals(p.clips.subList(1, 4).map { it.id }, m.project.stacks.single().clipIDs)
        assertEquals(listOf(p.overlays[1].id), m.project.stacks.single().layerIDs)
        val back = p.stackOf(setOf(p.clips[2].id, p.overlays[0].id))!!
        assertEquals(p.clips.subList(0, 3).map { it.id }, back.stack.clipIDs)
        assertTrue(back.reached)
    }

    @Test fun oneThingIsNoStack() {
        assertNull(p.stackOf(setOf(p.clips[0].id)))
        assertNull(p.stackOf(setOf(p.overlays[0].id)))
    }

    @Test fun allWithOneClipPicksTheLayers() {
        val m = EditorModel(p.copy(clips = p.clips.take(1)), null)
        m.stackPick = emptySet()
        m.pickAll()
        assertEquals((listOf(p.clips[0].id) + p.overlays.map { it.id }).toSet(), m.stackPick)
    }
}
