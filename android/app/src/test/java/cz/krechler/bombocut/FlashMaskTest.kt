package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.setCutStyle
import cz.krechler.bombocut.engine.CutMasks
import cz.krechler.bombocut.engine.FlashMask
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CutStyle
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.FlashMaskCut
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SubjectMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

/** TRANS-05 Flash Mask (iOS a5f08b91): reading it, the hard cut, the timing and the silhouette source. */
class FlashMaskTest {
    @Test fun readsIosTransition() {
        // a cut as iOS writes it (CutStyle with kind flashMask and its settings; a missing key keeps the default)
        val json = """{"kind":"fade","duration":0.8,"handles":true,"style":{"kind":"flashMask",
            "flashMask":{"color":{"r":1,"g":0.2,"b":0.1,"a":1},"glow":0.3,"hold":0.5,"pop":false,"flash":0.4,"subject":"subject"}}}"""
        val cut = BomboJson.decodeFromString(CutTransition.serializer(), json)
        assertEquals(CutStyleKind.flashMask, cut.style!!.kind)
        val f = cut.style!!.flashMaskSettings
        assertEquals(0.3, f.glow, 1e-9); assertEquals(0.5, f.hold, 1e-9); assertEquals(false, f.pop)
        assertEquals(0.4, f.flash, 1e-9); assertEquals(0.6, f.flashLength, 1e-9)   // the default
        assertEquals(SubjectMask.Kind.subject, f.subject)
        assertEquals(0.2, f.color.g, 1e-9)
        // and back the same
        val again = BomboJson.decodeFromString(CutTransition.serializer(), BomboJson.encodeToString(CutTransition.serializer(), cut))
        assertEquals(cut, again)
    }

    @Test fun hardCutAtHold() {
        val cut = CutTransition(duration = 1.0, style = CutStyle(CutStyleKind.flashMask, flashMask = FlashMaskCut(hold = 0.6)))
        // before the hold point only the clip going out, after it only the one coming in
        assertEquals(0.0, cut.poses(0.59, 1.0).second.opacity, 0.0)
        assertEquals(1.0, cut.poses(0.59, 1.0).first.opacity, 0.0)
        assertEquals(1.0, cut.poses(0.61, 1.0).second.opacity, 0.0)
        // hold is kept to 0.2...0.85 like iOS
        assertEquals(0.85, FlashMaskCut(hold = 2.0).cut, 1e-9)
        assertEquals(0.2, FlashMaskCut(hold = 0.0).cut, 1e-9)
    }

    @Test fun timingLikeIos() {
        val f = FlashMaskCut(fadeIn = 0.5)
        // lights up slowly at first over its fade in, the clip under it dims to 65 %
        val start = FlashMask.frame(f, 0.0)
        assertTrue(start.beforeCut); assertEquals(0.0, start.lit, 1e-6); assertEquals(1.0, start.dark, 1e-6)
        val half = FlashMask.frame(f, f.cut * 0.25)
        assertEquals(0.25, half.lit, 1e-6)
        val full = FlashMask.frame(f, f.cut * 0.9)
        assertEquals(1.0, full.lit, 1e-6); assertEquals(0.65, full.dark, 1e-6)
        // right after the cut: the silhouette fully on the new clip and the strongest flash, gone after flashLength
        val cut = FlashMask.frame(f, f.cut)
        assertTrue(!cut.beforeCut); assertEquals(1.0, cut.lit, 1e-6); assertEquals(f.flash, cut.flash, 1e-6)
        val gone = FlashMask.frame(f, f.cut + (1 - f.cut) * f.flashLength)
        assertEquals(0.0, gone.lit, 1e-6); assertEquals(0.0, gone.flash, 1e-6)
        // without a fade in it is just there
        assertEquals(1.0, FlashMask.frame(f.copy(fadeIn = 0.0), 0.01).lit, 1e-9)
        // nobody in the picture: only the flash, building up over the clip going out
        val nobody = FlashMask.frame(f, f.cut * 0.99, somebody = false)
        assertEquals(0.0, nobody.lit, 1e-9); assertTrue(nobody.flash > 0.1)
    }

    @Test fun silhouetteSource() {
        val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
        val b = Clip(mediaFile = "b.mp4", sourceDuration = 4.0, inPoint = 1.0, outPoint = 3.0)
        val m = EditorModel(Project(name = "t", clips = listOf(a, b)), null)
        m.setCutStyle(0, CutStyleKind.flashMask)
        val p = m.project
        assertEquals(CutStyleKind.flashMask, p.clips[1].cut!!.style!!.kind)
        // the clip coming in over the frames it shows, with the Main subject model (new transitions, iOS 25b)
        val src = CutMasks.source(p, 1)
        assertNotNull(src)
        assertEquals("b.mp4", src!!.file)
        assertEquals(SubjectMask.Kind.subject, src.kind)
        val s = p.cutShape(1); val window = s.shrink + s.tail + s.head
        assertEquals(1.0 - s.head + window * p.clips[1].cut!!.style!!.flashMaskSettings.cut - 0.04, src.t0, 1e-6)
        assertNull(CutMasks.source(p, 0))
        // the subject masks the project needs include it
        assertTrue(cz.krechler.bombocut.engine.SubjectMasks.missing(p).contains(src))
        // Custom has nothing painted on a transition: the main subject
        val custom = p.copy(clips = listOf(p.clips[0], p.clips[1].copy(cut = CutTransition(duration = 0.8, style = CutStyle(CutStyleKind.flashMask, flashMask = FlashMaskCut(subject = SubjectMask.Kind.custom))))))
        assertEquals(SubjectMask.Kind.subject, CutMasks.source(custom, 1)!!.kind)
    }
}
