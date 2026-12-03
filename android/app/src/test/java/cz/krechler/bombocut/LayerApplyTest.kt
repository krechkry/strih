package cz.krechler.bombocut

import cz.krechler.bombocut.editor.ApplyKind
import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.LayerApply
import cz.krechler.bombocut.editor.applyLayerAll
import cz.krechler.bombocut.editor.applySoundSpeechAll
import cz.krechler.bombocut.editor.applyToAll
import cz.krechler.bombocut.editor.setOverlaySpeed
import cz.krechler.bombocut.editor.copier
import cz.krechler.bombocut.editor.finishApplyPick
import cz.krechler.bombocut.editor.startApplyPick
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKey
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SpeechFX
import cz.krechler.bombocut.model.SubjectMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** Apply to in more panels (iOS ApplyRow): Pick clips for Mask / Motion blur / AutoZoom / Speech, layers and sounds. */
class LayerApplyTest {
    @Test fun pickClipsForMaskAndMotionBlur() {
        val clips = (1..3).map { Clip(mediaFile = "$it.mp4", sourceDuration = 2.0) }
        val src = clips[0].copy(mask = SubjectMask(blur = 0.5), motionBlurOn = true, motionBlur = 0.7)
        val m = EditorModel(Project(name = "t", clips = listOf(src) + clips.drop(1)), null)
        m.selectedClipID = src.id
        m.startApplyPick(m.copier(ApplyKind.mask)!!)
        m.tapClip(clips[2].id)
        m.finishApplyPick()
        assertEquals(listOf(0.5, null, 0.5), m.project.clips.map { it.mask?.blur })
        m.applyToAll(ApplyKind.motionBlur)
        assertEquals(listOf(true, true, true), m.project.clips.map { it.motionBlurOn })
        assertEquals(0.7, m.project.clips[1].motionBlur, 1e-9)
    }

    @Test fun speechSkipsPictures() {
        val fx = SpeechFX(denoise = 0.8)
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 2.0, speech = fx)
        val pic = Clip(mediaFile = "b.jpg", sourceDuration = 2.0, still = true)
        val m = EditorModel(Project(name = "t", clips = listOf(a, pic, Clip(mediaFile = "c.mp4", sourceDuration = 2.0))), null)
        m.selectedClipID = a.id
        m.applyToAll(ApplyKind.speech)
        assertEquals(listOf(fx, null, fx), m.project.clips.map { it.speech })
    }

    @Test fun layerMaskSpeedAndFont() {
        val v1 = Overlay(kind = OverlayKind.Video("1.mp4", 10.0, 0.0), duration = 4.0, mask = SubjectMask(dim = 0.4))
        val v2 = Overlay(kind = OverlayKind.Video("2.mp4", 10.0, 0.0), duration = 4.0)
        val pic = Overlay(kind = OverlayKind.Image("p.jpg"))
        val t0 = Overlay(kind = OverlayKind.Text("a"))
        val t1 = t0.copy(style = t0.style.copy(fontName = "Anton", size = 0.12, text = t0.style.text.copy(r = 0.1)))
        val t2 = Overlay(kind = OverlayKind.Text("b"))
        val clip = Clip(mediaFile = "c.mp4", sourceDuration = 20.0)
        val m = EditorModel(Project(name = "t", clips = listOf(clip), overlays = listOf(v1, v2, pic, t1, t2)), null)
        m.selectedOverlayID = v1.id
        m.applyLayerAll(LayerApply.mask)
        fun of(o: Overlay) = m.project.overlays.first { it.id == o.id }
        assertEquals(listOf(0.4, 0.4, 0.4, null, null), listOf(v1, v2, pic, t1, t2).map { of(it).mask?.dim })
        // a faster first video: the second plays at its speed and gets shorter, pictures stay
        m.setOverlaySpeed(2.0)
        m.applyLayerAll(LayerApply.speed)
        assertEquals(2.0, of(v2).speed, 1e-9)
        assertEquals(2.0, of(v2).duration, 1e-9)
        assertEquals(1.0, of(pic).speed, 1e-9)
        // a text's font and size, not its colors
        m.selectedOverlayID = t1.id
        m.applyLayerAll(LayerApply.font)
        val b = m.project.overlays.first { it.id == t2.id }
        assertEquals("Anton", b.style.fontName)
        assertEquals(0.12, b.style.size, 1e-9)
        assertEquals(t2.style.text, b.style.text)
    }

    @Test fun layerPlacementWithKeys() {
        val keyed = Overlay(kind = OverlayKind.Image("1.jpg"), start = 0.0, duration = 4.0, opacity = 1.0, keys = listOf(
            OverlayKey(t = 0.0, transform = ClipTransform(x = -0.5), opacity = 1.0),
            OverlayKey(t = 2.0, transform = ClipTransform(x = 0.5), opacity = 1.0)))
        val other = Overlay(kind = OverlayKind.Image("2.jpg"), start = 1.0, duration = 4.0, opacity = 0.3)
        val adj = Overlay(kind = OverlayKind.Adjustment)
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "c.mp4", sourceDuration = 20.0)), overlays = listOf(keyed, other, adj)), null)
        m.selectedOverlayID = keyed.id
        m.currentTime = 1.0
        m.applyLayerAll(LayerApply.transform)
        val o = m.project.overlays.first { it.id == other.id }
        assertEquals(listOf(-0.5, 0.5), o.keys.map { it.transform.x })
        assertEquals("the target keeps its own opacity", listOf(0.3, 0.3), o.keys.map { it.opacity })
        assertEquals(0.0, o.transform.x, 1e-9)
        assertEquals("an adjustment layer has no place", adj.transform, m.project.overlays.first { it.id == adj.id }.transform)
    }

    @Test fun soundSpeechOnEverySound() {
        val fx = SpeechFX(denoise = 0.6)
        val s1 = AudioItem(file = "1.m4a", name = "1", sourceDuration = 5.0, start = 0.0, duration = 5.0, speech = fx)
        val s2 = AudioItem(file = "2.m4a", name = "2", sourceDuration = 5.0, start = 0.0, duration = 5.0)
        val m = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "c.mp4", sourceDuration = 5.0)), audio = listOf(s1, s2)), null)
        m.selectedAudioID = s1.id
        m.applySoundSpeechAll()
        assertEquals(fx, m.project.audio[1].speech)
        m.undo()
        assertNull(m.project.audio[1].speech)
    }
}
