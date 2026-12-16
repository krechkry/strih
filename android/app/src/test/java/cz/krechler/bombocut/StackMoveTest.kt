package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.addSelectedToStack
import cz.krechler.bombocut.editor.addToStackTarget
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.selectionOff
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.withStackFXOnLayers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** iOS 1.5 24: a clip moves cleanly into another Stack (putStack), Join stack takes the clips between too. */
class StackMoveTest {
    private val clips = (0 until 5).map { Clip(mediaFile = "c$it.mp4", sourceDuration = 2.0) }

    @Test fun movingOutOfTheMiddleSplitsTheOldStack() {
        val old = ClipStack(clipIDs = clips.subList(0, 5).map { it.id })
        val p = Project(name = "p", clips = clips, stacks = listOf(old))
        val n = p.putStack(ClipStack(clipIDs = listOf(clips[2].id)).copy(clipIDs = listOf(clips[2].id)))
        val sets = n.stacks.map { it.clipIDs }.sortedBy { ids -> clips.indexOfFirst { it.id == ids[0] } }
        assertEquals(listOf(clips.subList(0, 2).map { it.id }, listOf(clips[2].id), clips.subList(3, 5).map { it.id }), sets)
    }

    // iOS fb2231f8 (Krystof 2026-12-16): an old Stack left with one thing and no look dissolves
    @Test fun anOldStackLeftWithOneClipDissolves() {
        val p = Project(name = "p", clips = clips, stacks = listOf(ClipStack(clipIDs = listOf(clips[0].id, clips[1].id))))
        val n = p.putStack(ClipStack(clipIDs = listOf(clips[1].id, clips[2].id)))
        assertEquals(listOf(listOf(clips[1].id, clips[2].id)), n.stacks.map { it.clipIDs })
    }

    @Test fun anOldStackWithALookKeepsItsLastClip() {
        val a = ClipStack(clipIDs = listOf(clips[0].id, clips[1].id)).withFXs(listOf(cz.krechler.bombocut.model.ClipFX(cz.krechler.bombocut.model.FXKind.vhs)))
        val n = Project(name = "p", clips = clips, stacks = listOf(a)).putStack(ClipStack(clipIDs = listOf(clips[1].id, clips[2].id)))
        assertEquals(2, n.stacks.size)
        assertEquals(listOf(clips[0].id), n.stacks.first { it.id == a.id }.clipIDs)
    }

    @Test fun aLayerStackLeftWithOneLayerDissolves() {
        val l = (0 until 3).map { cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Text("x"), start = 0.0, duration = 2.0) }
        val old = ClipStack(layerIDs = listOf(l[0].id, l[1].id))
        val n = Project(name = "p", clips = clips.take(1), overlays = l, stacks = listOf(old))
            .putStack(ClipStack(layerIDs = listOf(l[1].id, l[2].id)))
        assertEquals(listOf(listOf(l[1].id, l[2].id)), n.stacks.map { it.layerIDs })
    }

    @Test fun joinStackTakesTheClipsBetween() {
        val st = ClipStack(clipIDs = listOf(clips[0].id, clips[1].id))
        val m = EditorModel(Project(name = "p", clips = clips, stacks = listOf(st)), null)
        m.selectedClipID = clips[3].id
        assertEquals(st.id, m.addToStackTarget?.id)
        m.addSelectedToStack()
        assertEquals(clips.subList(0, 4).map { it.id }, m.project.stacks.single().clipIDs)
        m.selectedStackID = null; m.selectedClipID = clips[1].id
        assertNull(m.addToStackTarget)
    }
}

/** iOS 1.5 24: a Stack of layers only. */
class LayerStackTest {
    @Test fun twoLayersMakeAStackThatStays() {
        val clip = Clip(mediaFile = "a.mp4", sourceDuration = 6.0)
        val a = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Text("A"), start = 1.0, duration = 2.0)
        val b = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Text("B"), start = 2.5, duration = 2.0)
        val m = EditorModel(Project(name = "p", clips = listOf(clip), overlays = listOf(a, b)), null)
        org.junit.Assert.assertTrue(m.stackClips(setOf(a.id, b.id)))
        val st = m.project.stacks.single()
        org.junit.Assert.assertTrue(st.isLayersOnly)
        assertEquals(1.0 to 4.5, m.project.stackTime(st))
        // saved and read back, cleaned: it stays
        val p2 = cz.krechler.bombocut.model.BomboJson.decodeFromString(Project.serializer(),
            cz.krechler.bombocut.model.BomboJson.encodeToString(Project.serializer(), m.project)).cleanStacks()
        assertEquals(listOf(a.id, b.id), p2.stacks.single().layerIDs)
        // a layer of the closed Stack picks the Stack
        m.selectOverlay(a.id)
        assertEquals(st.id, m.selectedStackID)
        // no Disable / Enable on it: it has no clips (it showed Enable as if it were off)
        assertNull(m.selectionOff)
    }
    @Test fun effectsOfALayersOnlyStackGoOnItsLayers() {
        val clip = Clip(mediaFile = "a.mp4", sourceDuration = 6.0)
        val a = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Text("A"), start = 1.0, duration = 2.0)
        val pic = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Image("p.jpg"), start = 1.0, duration = 2.0)
        val other = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Text("C"), start = 1.0, duration = 2.0)
        val lq = cz.krechler.bombocut.model.ClipFX(cz.krechler.bombocut.model.FXKind.lowQuality)
        val blur = cz.krechler.bombocut.model.ClipFX(cz.krechler.bombocut.model.FXKind.lensBlur)
        val st = cz.krechler.bombocut.model.ClipStack(layerIDs = listOf(a.id, pic.id)).withFXs(listOf(lq, blur))
        val p = Project(name = "p", clips = listOf(clip), overlays = listOf(a, pic, other), stacks = listOf(st))
        val q = p.withStackFXOnLayers()
        val kinds = q.overlays.map { o -> o.fxs.map { it.kind } }
        // the text can't take Lens Blur, the picture takes both, the layer outside the Stack nothing
        assertEquals(listOf(listOf(cz.krechler.bombocut.model.FXKind.lowQuality),
                            listOf(cz.krechler.bombocut.model.FXKind.lowQuality, cz.krechler.bombocut.model.FXKind.lensBlur),
                            emptyList()), kinds)
        // nothing to add: the same project
        // an adjustment layer in the Stack doesn't take them (they would go over the whole frame)
        val adj = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Adjustment, start = 1.0, duration = 2.0)
        val p2 = p.copy(overlays = p.overlays + adj, stacks = listOf(st.copy(layerIDs = st.layerIDs + adj.id)))
        assertEquals(emptyList<cz.krechler.bombocut.model.FXKind>(), p2.withStackFXOnLayers().overlays.first { it.id == adj.id }.fxs.map { it.kind })
        val none = p.copy(stacks = emptyList())
        org.junit.Assert.assertSame(none, none.withStackFXOnLayers())
    }
}

class UnstackClipTest {
    @org.junit.Test fun innerStackBackOnTheTimeline() {
        val a = cz.krechler.bombocut.model.Clip(mediaFile = "a.mov", sourceDuration = 3.0)
        val b = cz.krechler.bombocut.model.Clip(mediaFile = "b.mov", sourceDuration = 3.0)
        val cut = cz.krechler.bombocut.model.CutTransition(duration = 0.7)
        val holder = cz.krechler.bombocut.model.Clip(mediaFile = "a.mov", sourceDuration = 3.0, stack = listOf(a, b), cut = cut)
        val other = cz.krechler.bombocut.model.Clip(mediaFile = "c.mov", sourceDuration = 3.0)
        val p = cz.krechler.bombocut.model.Project(name = "t", clips = listOf(other, holder))
        val q = cz.krechler.bombocut.editor.unstackClip(p, holder.id)!!
        org.junit.Assert.assertEquals(listOf(other.id, a.id, b.id), q.clips.map { it.id })
        org.junit.Assert.assertEquals(cut, q.clips[1].cut)
        org.junit.Assert.assertNull(cz.krechler.bombocut.editor.unstackClip(p, other.id))
    }
}
