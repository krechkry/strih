package cz.krechler.bombocut

import cz.krechler.bombocut.editor.setStackMembers
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.cancelPick
import cz.krechler.bombocut.editor.finishPick
import cz.krechler.bombocut.editor.pickIsEnough
import cz.krechler.bombocut.editor.pickKind
import cz.krechler.bombocut.editor.pickedIDs
import cz.krechler.bombocut.editor.startStackLayersPick
import cz.krechler.bombocut.editor.togglePick
import cz.krechler.bombocut.editor.stackClips
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.selectionOff
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Keyframe
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** iOS 1.5 24: a clip moves cleanly into another Stack (putStack); clips join and leave a Stack through its Layers (1.5.2 33). */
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

    /** Clips go in and out of a Stack only through its Layers (iOS 1.5.2 33): a clip joins with the clips between, only an
     *  end clip leaves, the keyframes stay on their moments, one undo step. */
    @Test fun stackMembersThroughLayers() {
        val st = ClipStack(clipIDs = listOf(clips[2].id), keyframes = listOf(Keyframe(t = 0.5, look = cz.krechler.bombocut.model.Look())))
        val m = EditorModel(Project(name = "members", clips = clips, stacks = listOf(st)), null)
        m.selectedStackID = st.id
        m.startStackLayersPick()
        assertEquals(setOf(clips[2].id), m.pickedIDs)
        m.togglePick(clips[4].id)
        assertEquals(clips.subList(2, 5).map { it.id }.toSet(), m.pickedIDs)   // clip 3 joins too
        m.togglePick(clips[3].id)                                              // the middle one can't leave
        assertTrue(clips[3].id in m.pickedIDs)
        m.togglePick(clips[1].id)
        m.finishPick {}
        assertEquals(clips.subList(1, 5).map { it.id }, m.project.stacks.single().clipIDs)
        assertEquals(st.id, m.selectedStackID)
        // the Stack starts 2 s earlier now: its keyframe moves to 2.5 s of Stack time (the same moment)
        assertEquals(2.5, m.project.stacks[0].keyframes[0].t, 1e-6)
        m.undo()
        assertEquals(listOf(clips[2].id), m.project.stacks[0].clipIDs)

        // taking out the first clip: the Stack starts 2 s later, the keyframe stays on its moment
        m.selectedStackID = st.id
        m.startStackLayersPick()
        m.togglePick(clips[3].id); m.togglePick(clips[2].id)
        m.finishPick {}
        assertEquals(listOf(clips[3].id), m.project.stacks[0].clipIDs)
        assertEquals(-1.5, m.project.stacks[0].keyframes[0].t, 1e-6)

        // everything out: nothing to apply (Unstack takes a Stack apart)
        m.selectedStackID = st.id
        m.startStackLayersPick()
        m.togglePick(clips[3].id)
        assertFalse(m.pickIsEnough)
        m.cancelPick {}
        assertNull(m.pickKind)
    }

    /** A layer joins only over the Stack's clips; one that stops being over them when a clip leaves lets go. */
    @Test fun stackLayersFollowTheClips() {
        val three = clips.take(3)
        val st = ClipStack(clipIDs = three.take(2).map { it.id })
        val early = Overlay(kind = OverlayKind.Text("A"), start = 0.2, duration = 1.0)    // over clip 0
        val late = Overlay(kind = OverlayKind.Text("B"), start = 4.5, duration = 1.0)     // over clip 2 only
        val m = EditorModel(Project(name = "layers", clips = three, overlays = listOf(early, late), stacks = listOf(st)), null)
        m.selectedStackID = st.id
        m.startStackLayersPick()
        m.togglePick(late.id)                       // not over the Stack's clips
        assertFalse(late.id in m.pickedIDs)
        m.togglePick(early.id)
        m.togglePick(three[2].id)                   // now it is
        m.togglePick(late.id)
        assertTrue(late.id in m.pickedIDs)
        m.togglePick(three[0].id)                   // clip 0 leaves: the text over it lets go
        assertFalse(early.id in m.pickedIDs)
        m.finishPick {}
        assertEquals(three.drop(1).map { it.id }, m.project.stacks[0].clipIDs)
        assertEquals(listOf(late.id), m.project.stacks[0].layerIDs)
    }

    /** A Stack with its own speed that gets another clip in front, or gives one up at an end and takes one at the other:
     *  its keyframes and layers stay on their moments, and so does everything after it (iOS testMembersOfAFastStackKeepTheirPlace). */
    @Test fun membersOfAFastStackKeepTheirPlace() {
        val c = (0..3).map { Clip(mediaFile = "$it.mov", sourceDuration = 4.0) }
        val mine = Overlay(kind = OverlayKind.Text("A"), start = 9.6, duration = 0.4)     // 3.2 s into the third clip
        val after = Overlay(kind = OverlayKind.Text("B"), start = 11.0, duration = 1.0)   // 1 s into the fourth
        val st = ClipStack(clipIDs = listOf(c[2].id), layerIDs = listOf(mine.id), speed = 2.0,
                           keyframes = listOf(cz.krechler.bombocut.model.Keyframe(t = 0.5, look = cz.krechler.bombocut.model.Look())))    // 1 s into the third clip
        val p = Project(name = "fast", clips = c, overlays = listOf(mine, after), stacks = listOf(st)).cleanStacks()
        fun start(q: Project, o: Overlay) = q.overlays.first { it.id == o.id }.start
        assertEquals(listOf(0.0, 4.0, 8.0, 10.0), p.clipStarts)

        val m = EditorModel(p, null)
        m.setStackMembers(st.id, setOf(c[1].id, c[2].id, mine.id))
        assertEquals(listOf(0.0, 4.0, 6.0, 8.0), m.project.clipStarts)
        assertEquals(2.5, m.project.stacks[0].keyframes[0].t, 1e-6)
        assertEquals(listOf(mine.id), m.project.stacks[0].layerIDs)
        assertEquals(7.6, start(m.project, mine), 0.01)
        assertEquals(9.0, start(m.project, after), 0.01)

        // the second clip out, the fourth in: as long as before, but not the same Stack moved
        m.setStackMembers(st.id, setOf(c[2].id, c[3].id, mine.id))
        assertEquals(listOf(0.0, 4.0, 8.0, 10.0), m.project.clipStarts)
        assertEquals(0.5, m.project.stacks[0].keyframes[0].t, 1e-6)
        assertEquals(listOf(mine.id), m.project.stacks[0].layerIDs)
        assertEquals(9.6, start(m.project, mine), 0.01)
        assertEquals(10.5, start(m.project, after), 0.01)
    }

    /** Its own volume and fades change no times: nothing moves. */
    @Test fun membersOfAQuietStackMoveNothing() {
        val c = (0..3).map { Clip(mediaFile = "$it.mov", sourceDuration = 4.0) }
        val mine = Overlay(kind = OverlayKind.Text("A"), start = 8.5, duration = 1.0)
        val st = ClipStack(clipIDs = listOf(c[1].id, c[2].id), layerIDs = listOf(mine.id), volume = 0.5, fadeIn = 1.0)
        val m = EditorModel(Project(name = "quiet", clips = c, overlays = listOf(mine), stacks = listOf(st)), null)
        m.setStackMembers(st.id, setOf(c[2].id, c[3].id, mine.id))
        assertEquals(8.5, m.project.overlays[0].start, 1e-6)
        assertEquals(listOf(mine.id), m.project.stacks[0].layerIDs)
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
