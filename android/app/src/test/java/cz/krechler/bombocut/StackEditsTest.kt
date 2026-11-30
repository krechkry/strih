package cz.krechler.bombocut

import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Keyframe
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.deletingStack
import cz.krechler.bombocut.model.disablingStack
import cz.krechler.bombocut.model.duplicatingStack
import cz.krechler.bombocut.model.fittingStack
import cz.krechler.bombocut.model.settingStackSpeed
import cz.krechler.bombocut.model.splittingStack
import cz.krechler.bombocut.model.stackOff
import cz.krechler.bombocut.model.stackingClips
import cz.krechler.bombocut.model.togglingStackOpen
import cz.krechler.bombocut.model.unstacking
import cz.krechler.bombocut.model.unstackingInner
import cz.krechler.bombocut.model.withStackSound
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.followFootage
import cz.krechler.bombocut.model.settingStackLayers
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class StackEditsTest {
    private val e = 1e-9

    private fun project(n: Int = 4) = Project(name = "t", clips = (0 until n).map { Clip(mediaFile = "c$it.mp4", sourceDuration = 4.0, outPoint = 2.0, aspect = 16.0 / 9) })

    /** A cut like EditorModel.clipHalves (without curves). */
    private val halves: (Clip, Double) -> Pair<Clip, Clip>? = { c, src ->
        if (src - c.inPoint <= 0.05 || c.outPoint - src <= 0.05) null
        else c.copy(outPoint = src) to c.copy(id = java.util.UUID.randomUUID(), inPoint = src, cut = null)
    }

    @Test fun stackingTakesTheClipsBetween() {
        val p = project()
        val (s, id) = p.stackingClips(setOf(p.clips[0].id, p.clips[2].id))!!
        val st = s.stacks.single()
        assertEquals(id, st.id)
        // the clip between the picked ones joins
        assertEquals(p.clips.subList(0, 3).map { it.id }, st.clipIDs)
        assertEquals(0.0 to 6.0, s.stackTime(st))
        // one clip is no Stack
        assertNull(p.stackingClips(setOf(p.clips[1].id)))
    }

    @Test fun aClipMovesOverFromAnotherStack() {
        val p = project()
        val (a, _) = p.stackingClips(setOf(p.clips[0].id, p.clips[1].id))!!
        val (b, id) = a.stackingClips(setOf(p.clips[1].id, p.clips[3].id))!!
        val clean = b.cleanStacks()
        assertEquals(2, clean.stacks.size)
        assertEquals(listOf(p.clips[0].id), clean.stacks[0].clipIDs)
        assertEquals(id, clean.stacks[1].id)
        assertEquals(p.clips.subList(1, 4).map { it.id }, clean.stacks[1].clipIDs)
    }

    @Test fun unstackKeepsTheClips() {
        val p = project()
        val (s, id) = p.stackingClips(setOf(p.clips[0].id, p.clips[1].id))!!
        val fast = s.settingStackSpeed(id, 2.0)
        assertEquals(6.0, fast.duration, 1e-6)   // two 2 s clips at 2x: 2 s, plus 4 s
        val u = fast.unstacking(id)
        assertTrue(u.stacks.isEmpty())
        assertEquals(p.clips.map { it.id }, u.clips.map { it.id })
        assertEquals(8.0, u.duration, 1e-6)
        assertTrue(u.clips.all { it.outerSpeed == 1.0 })
    }

    @Test fun innerClipsComeBack() {
        val inner = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 2.0), Clip(mediaFile = "b.mp4", sourceDuration = 3.0))
        val cut = cz.krechler.bombocut.model.CutTransition(kind = MotionAnim.fade, duration = 0.5)
        val holder = Clip(mediaFile = "x.mp4", sourceDuration = 5.0, stack = inner, cut = cut)
        val p = Project(name = "t", clips = listOf(Clip(mediaFile = "y.mp4", sourceDuration = 1.0), holder))
        val u = p.unstackingInner(holder.id)!!
        assertEquals(listOf("y.mp4", "a.mp4", "b.mp4"), u.clips.map { it.mediaFile })
        // the cut into the holder goes onto its first clip
        assertEquals(cut, u.clips[1].cut)
        assertNull(p.unstackingInner(p.clips[0].id))
    }

    @Test fun speedScalesKeyframes() {
        val p = project()
        val (s, id) = p.stackingClips(setOf(p.clips[0].id, p.clips[1].id))!!
        val keyed = s.copy(stacks = s.stacks.map { it.copy(keyframes = listOf(Keyframe(t = 1.0, look = Look()), Keyframe(t = 3.0, look = Look()))) })
        val fast = keyed.settingStackSpeed(id, 2.0)
        val st = fast.stacks.single()
        assertEquals(2.0, st.speed, e)
        // the same moments of the footage: twice as early
        assertEquals(listOf(0.5, 1.5), st.keyframes.map { it.t })
        assertEquals(0.0 to 2.0, fast.stackTime(st))
        // clamped like iOS
        assertEquals(15.0, keyed.settingStackSpeed(id, 40.0).stacks.single().speed, e)
    }

    @Test fun splitMakesTwoStacks() {
        val p = project()
        val (s, id) = p.stackingClips(setOf(p.clips[0].id, p.clips[2].id))!!
        val keyed = s.copy(stacks = s.stacks.map { it.copy(keyframes = listOf(
            Keyframe(t = 0.0, look = Look(transform = ClipTransform(scale = 1.0))),
            Keyframe(t = 6.0, look = Look(transform = ClipTransform(scale = 2.0))))) })
        // in the middle of the second clip: it is split too
        val (n, second) = keyed.splittingStack(id, 3.0, halves)!!
        assertEquals(5, n.clips.size)
        assertEquals(2, n.stacks.size)
        val (a, b) = n.stacks
        assertEquals(id, a.id)
        assertEquals(second, b.id)
        assertEquals(0.0 to 3.0, n.stackTime(a))
        assertEquals(3.0 to 6.0, n.stackTime(b))
        // each keeps its part of the layer: the second's keyframes start at its own 0
        assertEquals(3.0, a.keyframes.last().t, e)
        assertEquals(0.0, b.keyframes.first().t, e)
        assertEquals(a.keyframes.last().look, b.keyframes.first().look)
        assertEquals(3.0, b.keyframes.last().t, e)
        // too near the ends: nothing
        assertNull(keyed.splittingStack(id, 0.05, halves))
        assertNull(keyed.splittingStack(id, 7.0, halves))
    }

    @Test fun splitOnACut() {
        val p = project()
        val (s, id) = p.stackingClips(setOf(p.clips[0].id, p.clips[2].id))!!
        // right on the cut between the first two clips: no clip is split
        val (n, _) = s.splittingStack(id, 2.0, halves)!!
        assertEquals(4, n.clips.size)
        assertEquals(listOf(p.clips[0].id), n.stacks[0].clipIDs)
        assertEquals(listOf(p.clips[1].id, p.clips[2].id), n.stacks[1].clipIDs)
    }

    @Test fun duplicateAndDelete() {
        val p = project(3)
        val (s, id) = p.stackingClips(setOf(p.clips[0].id, p.clips[1].id))!!
        val opened = s.togglingStackOpen(id)
        assertTrue(opened.stacks.single().open)
        val (d, copy) = opened.duplicatingStack(id)!!
        assertEquals(5, d.clips.size)
        assertEquals(2, d.stacks.size)
        val c = d.stacks.first { it.id == copy }
        assertFalse(c.open)
        assertEquals(d.clips.subList(2, 4).map { it.id }, c.clipIDs)
        assertTrue(c.clipIDs.none { it in p.clips.map { cl -> cl.id } })
        val gone = d.deletingStack(id)
        assertEquals(3, gone.clips.size)
        assertEquals(listOf(copy), gone.stacks.map { it.id })
    }

    @Test fun fitFillsEveryClip() {
        val p = Project(name = "t", clips = listOf(Clip(mediaFile = "a", sourceDuration = 2.0, aspect = 16.0 / 9, transform = ClipTransform(x = 0.3)),
                                                   Clip(mediaFile = "b", sourceDuration = 2.0, aspect = 16.0 / 9)))
        val (s, id) = p.stackingClips(p.clips.map { it.id }.toSet())!!
        val f = s.fittingStack(id, fill = true)
        // a wide clip filling a 9:16 canvas: (16/9) / (9/16) times bigger
        for (c in f.clips) {
            assertEquals(0.0, c.transform.x, e)
            assertEquals((16.0 / 9) / (9.0 / 16), c.transform.scale, 1e-6)
        }
        assertTrue(f.fittingStack(id, fill = false).clips.all { it.transform.isIdentity })
    }

    @Test fun disableTheWholeStack() {
        val p = project(3)
        val (s, id) = p.stackingClips(setOf(p.clips[0].id, p.clips[1].id))!!
        assertEquals(false, s.stackOff(id))
        val off = s.disablingStack(id, true)
        assertEquals(true, off.stackOff(id))
        assertFalse(off.clips[2].isOff)
        assertEquals(false, off.disablingStack(id, false).stackOff(id))
    }

    @Test fun stackSoundOnItsClips() {
        val p = project(3)
        val (s, id) = p.stackingClips(setOf(p.clips[0].id, p.clips[1].id))!!
        val loud = s.copy(stacks = s.stacks.map { it.copy(volume = 0.5, fadeIn = 0.4, fadeOut = 0.6) })
        val heard = loud.withStackSound()
        assertEquals(listOf(0.5, 0.5, 1.0), heard.clips.map { it.volume })
        assertEquals(0.4, heard.clips[0].fadeIn, e)
        assertEquals(0.0, heard.clips[1].fadeIn, e)
        assertEquals(0.6, heard.clips[1].fadeOut, e)
        assertEquals(0.0, heard.clips[0].fadeOut, e)
        // nothing to do: the same project
        assertTrue(s.withStackSound() === s)
        assertNotNull(id)
    }

    @Test fun layerAndLookOnStackTime() {
        val st = ClipStack(clipIDs = emptyList())
        assertFalse(st.hasLayer)
        val keyed = st.applyLook(0.0) { it.copy(opacity = 0.5) }
        assertTrue(keyed.hasLayer)
        assertEquals(0.5, keyed.look(3.0).opacity, e)
    }

    // MARK: iOS 1.4 STK-01: layers in a Stack

    private fun withText(start: Double, duration: Double = 1.0): Pair<Project, Overlay> {
        val o = Overlay(kind = OverlayKind.Text("Hi"), start = start, duration = duration)
        return project().copy(overlays = listOf(o)) to o
    }

    @Test fun aLayerOverTheClipsJoins() {
        val (p, o) = withText(1.0)
        val (s, id) = p.stackingClips(setOf(p.clips[0].id, p.clips[1].id, o.id))!!
        assertEquals(listOf(o.id), s.stacks.single().layerIDs)
        assertEquals(o.id, s.stackOfLayer(o.id)?.let { o.id })
        // one clip and a layer make a Stack too
        assertNotNull(p.stackingClips(setOf(p.clips[0].id, o.id)))
        // a layer outside the Stack's clips stays out
        val (far, f) = withText(6.5)
        assertTrue(far.stackingClips(setOf(far.clips[0].id, far.clips[1].id, f.id))!!.first.stacks.single().layerIDs.isEmpty())
        assertNull(far.stackingClips(setOf(far.clips[0].id, f.id)))
        // the Layers pick: exactly the picked ones that fit
        assertTrue(s.settingStackLayers(id, emptySet()).stacks.single().layerIDs.isEmpty())
    }

    @Test fun layersGoWithTheStack() {
        val (p, o) = withText(1.0)
        val (s, id) = p.stackingClips(setOf(p.clips[0].id, p.clips[1].id, o.id))!!
        // delete: the layer goes too
        assertTrue(s.deletingStack(id).overlays.isEmpty())
        // duplicate: a copy of the layer, as far after as the copy is
        val (d, copy) = s.duplicatingStack(id)!!
        assertEquals(2, d.overlays.size)
        val c = d.overlays.last()
        assertEquals(5.0, c.start, e)
        assertEquals(listOf(c.id), d.stacks.first { it.id == copy }.layerIDs)
        // split: each layer with the half it starts in
        val (n, second) = s.splittingStack(id, 0.5, halves)!!
        assertEquals(listOf(o.id), n.stacks.first { it.id == second }.layerIDs)
        assertTrue(n.stacks.first { it.id == id }.layerIDs.isEmpty())
    }

    @Test fun movedStackTakesItsLayers() {
        val (p, o) = withText(1.0)
        val (s, _) = p.stackingClips(setOf(p.clips[0].id, p.clips[1].id, o.id))!!
        // the Stack's two clips moved to the end
        val moved = s.copy(clips = s.clips.drop(2) + s.clips.take(2))
        val after = moved.followFootage(s).cleanStacks()
        assertEquals(5.0, after.overlays.single().start, 1e-6)
        assertEquals(listOf(o.id), after.stacks.single().layerIDs)
        // a layer no longer over the clips drops out
        val off = s.copy(overlays = s.overlays.map { it.copy(start = 7.0) }).cleanStacks()
        assertTrue(off.stacks.single().layerIDs.isEmpty())
    }

    @Test fun layerIDsWrittenOnlyWhenThere() {
        val plain = BomboJson.encodeToString(ClipStack.serializer(), ClipStack(clipIDs = emptyList()))
        assertFalse(plain.contains("layerIDs"))
        val id = java.util.UUID.randomUUID()
        val with = BomboJson.encodeToString(ClipStack.serializer(), ClipStack(clipIDs = emptyList(), layerIDs = listOf(id)))
        assertTrue(with.contains("layerIDs"))
        assertEquals(listOf(id), BomboJson.decodeFromString(ClipStack.serializer(), with).layerIDs)
    }
}
