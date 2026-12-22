package cz.krechler.bombocut

import cz.krechler.bombocut.model.*
import cz.krechler.bombocut.editor.startCrossPick
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.finishApplyPick
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS 1.5 24 CopyAnywhere: a setting from one kind of item onto another, each target takes what it can. */
class CrossCopyTest {
    private val clip = Clip(mediaFile = "a.mp4", sourceDuration = 4.0).withFXs(listOf(ClipFX.factory(FXKind.vhs), ClipFX.factory(FXKind.censor)))
    private val adj = Overlay(kind = OverlayKind.Adjustment, start = 0.0, duration = 2.0)
    private val text = Overlay(kind = OverlayKind.Text("Hi"), start = 0.0, duration = 2.0)
    private val st = ClipStack(clipIDs = emptyList(), layerIDs = listOf(text.id))
    private val p = Project(name = "p", clips = listOf(clip), overlays = listOf(adj, text), stacks = listOf(st))

    @Test fun effectsGoWhereTheyFit() {
        val takers = CrossCopy.takers(CopyProp.fx, clip.id, p, 0.5).map { it.id }.toSet()
        assertEquals(setOf(adj.id, text.id, st.id), takers)
        val (n, skipped) = CrossCopy.copy(CopyProp.fx, clip.id, setOf(adj.id, text.id, st.id), p, 0.5)
        assertEquals(listOf(FXKind.vhs, FXKind.censor), n.overlays.first { it.id == adj.id }.fxs.map { it.kind })   // both work on a frame (iOS 1.5.2 28)
        assertEquals(listOf(FXKind.censor), n.overlays.first { it.id == text.id }.fxs.map { it.kind }) // VHS isn't for texts
        assertEquals(listOf(FXKind.vhs), n.stacks.single().fxs.map { it.kind })
        assertEquals(2, skipped)
    }

    @Test fun placementAndLook() {
        val moved = p.copy(overlays = p.overlays.map { if (it.id == text.id) it.copy(transform = ClipTransform(x = 0.2, scale = 0.5)) else it })
        val (n, _) = CrossCopy.copy(CopyProp.transform, text.id, setOf(clip.id, st.id, adj.id), moved, 0.5)
        assertEquals(0.5, n.clips[0].transform.scale, 1e-9)
        assertEquals(0.2, n.stacks.single().transform.x, 1e-9)
        assertTrue(CrossCopy.takers(CopyProp.transform, text.id, moved, 0.5).none { it.id == adj.id })
    }
}

class CrossPickTest {
    @Test fun pickAnyKind() {
        val clip = Clip(mediaFile = "a.mp4", sourceDuration = 4.0).withFXs(listOf(ClipFX.factory(FXKind.vhs)))
        val adj = Overlay(kind = OverlayKind.Adjustment, start = 0.0, duration = 2.0)
        val m = cz.krechler.bombocut.editor.EditorModel(Project(name = "p", clips = listOf(clip), overlays = listOf(adj)), null)
        m.selectedClipID = clip.id
        m.startCrossPick(CopyProp.fx)
        m.selectOverlay(adj.id)
        m.finishApplyPick()
        assertEquals(listOf(FXKind.vhs), m.project.overlays.single().fxs.map { it.kind })
        assertEquals(clip.id, m.selectedClipID)
    }
}
