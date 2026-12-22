package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.deleteSelectedStack
import cz.krechler.bombocut.editor.duplicateStack
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.selectedStack
import cz.krechler.bombocut.editor.setStackMembers
import cz.krechler.bombocut.editor.splitStack
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.editor.startStackLayersPick
import cz.krechler.bombocut.editor.toggleStackOpen
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.StackLayers
import cz.krechler.bombocut.model.drawnPose
import cz.krechler.bombocut.model.stack
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI

/** Layers in a Stack and Open stack (iOS setStackMembers, toggleStackOpen, a layer drawn under its Stack's layer). */
class StackLayersTest {
    private val over = Overlay(kind = OverlayKind.Text("hi"), start = 0.5, duration = 1.0)
    private val late = Overlay(kind = OverlayKind.Text("late"), start = 2.5, duration = 1.0)
    private val after = Overlay(kind = OverlayKind.Text("after"), start = 5.0, duration = 0.5)

    private fun model(): EditorModel {
        val clips = (1..3).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0, aspect = 16.0 / 9) }
        return EditorModel(Project(name = "t", clips = clips, overlays = listOf(over, late, after)), null)
            .also { it.stackClips(setOf(clips[0].id, clips[1].id)) }
    }

    @Test fun onlyLayersOverTheClipsJoin() {
        val m = model()
        val sid = m.selectedStack!!.id
        m.startStackLayersPick()
        m.selectOverlay(over.id); m.selectOverlay(after.id); m.selectOverlay(late.id)
        // the one that isn't over the Stack's clips never joins
        assertEquals(setOf(m.project.clips[0].id, m.project.clips[1].id, over.id, late.id), m.stackLayersPick!!.second)
        m.setStackMembers(sid, m.stackLayersPick!!.second + after.id)
        assertEquals(listOf(over.id, late.id), m.project.stacks[0].layerIDs)
        // a layer of a closed Stack picks the Stack; opened, the layer itself
        m.stackLayersPick = null
        m.selectedStackID = null
        m.selectOverlay(over.id)
        assertNull(m.selectedOverlayID); assertEquals(sid, m.selectedStackID)
        m.toggleStackOpen(sid)
        assertTrue(m.project.stacks[0].open)
        m.selectOverlay(over.id)
        assertEquals(over.id, m.selectedOverlayID)
        m.tapClip(m.project.clips[0].id)
        assertEquals(m.project.clips[0].id, m.selectedClipID)
        // the file keeps them (the same key as iOS)
        val back = BomboJson.decodeFromString(Project.serializer(), BomboJson.encodeToString(Project.serializer(), m.project))
        assertEquals(listOf(over.id, late.id), back.stacks[0].layerIDs)
    }

    @Test fun splitDuplicateDeleteTakeTheLayers() {
        val m = model()
        val sid = m.selectedStack!!.id
        m.setStackMembers(sid, m.selectedStack!!.clipIDs.toSet() + setOf(over.id, late.id))
        m.currentTime = 2.0
        assertTrue(m.splitStack())
        assertEquals(listOf(over.id), m.project.stacks[0].layerIDs)
        assertEquals(listOf(late.id), m.project.stacks[1].layerIDs)
        m.undo()
        m.selectedStackID = sid
        m.duplicateStack()
        assertEquals(5, m.project.overlays.size)
        val copy = m.selectedStack!!
        assertEquals(2, copy.layerIDs.size)
        assertEquals(4.5, m.project.overlays.first { it.id == copy.layerIDs[0] }.start, 1e-9)
        m.selectedStackID = sid
        m.deleteSelectedStack()
        assertTrue(m.project.overlays.none { it.id == over.id || it.id == late.id })
    }

    @Test fun layersSitUnderTheStacksPlacement() {
        // turned a quarter clockwise and twice the size: a layer right of the middle goes below it
        val s = ClipTransform(x = 0.1, y = 0.0, scale = 2.0, rotation = PI / 2)
        val p = StackLayers.place(s, ClipTransform(x = 0.1, y = 0.0), 1.0)
        assertEquals(0.1, p.x, 1e-9)
        assertEquals(0.2, p.y, 1e-9)
        assertEquals(2.0, p.scale, 1e-9)
        assertEquals(PI / 2, p.rotation, 1e-9)
        val m = model()
        m.setStackMembers(m.selectedStack!!.id, m.selectedStack!!.clipIDs.toSet() + over.id)
        m.mutate { pr -> pr.copy(stacks = pr.stacks.map { it.copy(transform = ClipTransform(x = 0.2), opacity = 0.5) }) }
        val (tr, op) = m.project.drawnPose(m.project.overlays.first { it.id == over.id }, 1.0)
        assertEquals(0.2, tr.x, 1e-9)
        assertEquals(0.5, op, 1e-9)
        // a layer outside any Stack is left alone
        assertEquals(0.0, m.project.drawnPose(after, 5.1).first.x, 1e-9)
        assertEquals(m.project.stacks[0].id, m.project.stack(ofLayer = over.id)?.id)
    }
}
