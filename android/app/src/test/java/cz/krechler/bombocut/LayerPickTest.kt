package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.LayerApply
import cz.krechler.bombocut.editor.PickTarget
import cz.krechler.bombocut.editor.SoundApply
import cz.krechler.bombocut.editor.applyLayerAll
import cz.krechler.bombocut.editor.finishApplyPick
import cz.krechler.bombocut.editor.selectAudio
import cz.krechler.bombocut.editor.selectOverlay
import cz.krechler.bombocut.editor.startLayerPick
import cz.krechler.bombocut.editor.startSoundPick
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.AnimPair
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Apply to > Pick overlays / Pick texts / Pick sounds (iOS PickSession with picksLayers / forSounds), and the look of a
 *  layer (iOS .overlayStyle). */
class LayerPickTest {
    private val clip = Clip(mediaFile = "c.mp4", sourceDuration = 20.0)

    @Test fun pickTextsForStyle() {
        val t0 = Overlay(kind = OverlayKind.Text("a"))
        val src = t0.copy(style = t0.style.copy(size = 0.2, x = 0.3, box = true))
        val t1 = Overlay(kind = OverlayKind.Text("b"), style = t0.style.copy(x = -0.4))
        val t2 = Overlay(kind = OverlayKind.Text("c"))
        val pic = Overlay(kind = OverlayKind.Image("p.jpg"))
        val m = EditorModel(Project(name = "t", clips = listOf(clip), overlays = listOf(src, t1, t2, pic)), null)
        m.selectOverlay(src.id)
        m.startLayerPick(LayerApply.textStyle)
        assertEquals(PickTarget.texts, m.applyPick!!.target)
        m.selectOverlay(t1.id)
        m.selectOverlay(pic.id)   // a picture can't take a text style
        m.selectOverlay(src.id)   // nor the source
        m.finishApplyPick()
        assertNull(m.applyPick)
        val o = listOf(src, t1, t2, pic).map { x -> m.project.overlays.first { it.id == x.id } }
        assertEquals(0.2, o[1].style.size, 1e-9)
        assertEquals(true, o[1].style.box)
        assertEquals(-0.4, o[1].style.x, 1e-9)   // keeps its own place
        assertEquals(t2.style, o[2].style)
        assertEquals(src.id, m.selectedOverlayID)
        m.undo()
        assertEquals(t1.style, m.project.overlays.first { it.id == t1.id }.style)
    }

    @Test fun pickOverlaysForLook() {
        val anim = AnimPair(inAnim = MotionAnim.slideUp)
        val src = Overlay(kind = OverlayKind.Image("a.jpg"), blend = BlendMode.screen, opacity = 0.5, behindSubject = true, anim = anim)
        val pic = Overlay(kind = OverlayKind.Image("b.jpg"))
        val adj = Overlay(kind = OverlayKind.Adjustment)
        val other = Overlay(kind = OverlayKind.Image("c.jpg"))
        val m = EditorModel(Project(name = "t", clips = listOf(clip), overlays = listOf(src, pic, adj, other)), null)
        m.selectOverlay(src.id)
        m.startLayerPick(LayerApply.style)
        assertEquals(PickTarget.layers, m.applyPick!!.target)
        m.selectOverlay(pic.id); m.selectOverlay(adj.id)
        m.selectOverlay(other.id); m.selectOverlay(other.id)   // twice: let go
        m.finishApplyPick()
        val o = listOf(src, pic, adj, other).map { x -> m.project.overlays.first { it.id == x.id } }
        assertEquals(BlendMode.screen, o[1].blend)
        assertEquals(0.5, o[1].opacity, 1e-9)
        assertEquals(true, o[1].behindSubject)
        assertEquals(anim, o[1].anim)
        // an adjustment layer: no blend, fades only
        assertEquals(BlendMode.normal, o[2].blend)
        assertEquals(0.5, o[2].opacity, 1e-9)
        assertEquals(anim.fadesOnly, o[2].anim)
        assertEquals(other.blend, o[3].blend)
        assertEquals(other.opacity, o[3].opacity, 1e-9)
    }

    @Test fun filterAndAdjustGoToAdjustmentLayers() {
        val src = Overlay(kind = OverlayKind.Image("a.jpg"), effects = cz.krechler.bombocut.model.Effects(grain = 0.4))
        val adj = Overlay(kind = OverlayKind.Adjustment)
        val txt = Overlay(kind = OverlayKind.Text("t"))
        val m = EditorModel(Project(name = "t", clips = listOf(clip), overlays = listOf(src, adj, txt)), null)
        m.selectOverlay(src.id)
        m.applyLayerAll(LayerApply.adjust)
        assertEquals(0.4, m.project.overlays.first { it.id == adj.id }.effects.grain, 1e-9)
        // texts take Adjust too since iOS 1.5, but no filter
        assertEquals(0.4, m.project.overlays.first { it.id == txt.id }.effects.grain, 1e-9)
    }

    @Test fun pickSoundsForFades() {
        val a = AudioItem(file = "a.m4a", name = "a", sourceDuration = 10.0, start = 0.0, duration = 10.0, fadeIn = 1.5, fadeOut = 2.0)
        val b = AudioItem(file = "b.m4a", name = "b", sourceDuration = 10.0, start = 0.0, duration = 10.0)
        val c = AudioItem(file = "c.m4a", name = "c", sourceDuration = 10.0, start = 0.0, duration = 10.0)
        val m = EditorModel(Project(name = "t", clips = listOf(clip), audio = listOf(a, b, c)), null)
        m.selectAudio(a.id)
        m.startSoundPick(SoundApply.fade)
        m.selectAudio(c.id)
        m.tapClip(clip.id)   // clips don't join a sound pick
        m.finishApplyPick()
        assertEquals(listOf(1.5, null, 1.5), m.project.audio.map { it.fadeIn })
        assertEquals(listOf(2.0, null, 2.0), m.project.audio.map { it.fadeOut })
        assertEquals(a.id, m.selectedAudioID)
    }
}
