package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.finishApplyPick
import cz.krechler.bombocut.editor.setCutStyle
import cz.krechler.bombocut.editor.setCutTransition
import cz.krechler.bombocut.editor.startCutPick
import cz.krechler.bombocut.engine.FlashMask
import cz.krechler.bombocut.model.AutotuneFX
import cz.krechler.bombocut.model.BomboJson
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CutStyle
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.FlashMaskCut
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SlideInCut
import cz.krechler.bombocut.model.SubjectMask
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

/** iOS 25b and 29b on Android: mask transitions start on Main subject, Flash Mask dims by 0.65, Pick cuts. */
class Ios25bTest {
    @Test fun maskTransitionsStartOnMainSubjectOldOnesStayPeople() {
        assertEquals(SubjectMask.Kind.subject, CutStyle.factory(CutStyleKind.flashMask).flashMaskSettings.subject)
        assertEquals(SubjectMask.Kind.subject, CutStyle.factory(CutStyleKind.subjectSlide).slideInSettings.subject)
        assertEquals(SubjectMask.Kind.person, BomboJson.decodeFromString(FlashMaskCut.serializer(), """{"hold":0.5}""").subject)
        assertEquals(SubjectMask.Kind.person, BomboJson.decodeFromString(SlideInCut.serializer(), """{"from":"top"}""").subject)
        assertEquals(SubjectMask.Kind.subject, BomboJson.decodeFromString(FlashMaskCut.serializer(), """{"subject":"subject"}""").subject)
        val f = FlashMaskCut()
        assertEquals(f, BomboJson.decodeFromJsonElement(FlashMaskCut.serializer(), BomboJson.encodeToJsonElement(FlashMaskCut.serializer(), f)))
    }

    @Test fun flashMaskDimsByAMultiplyNotToBlack() {
        val full = FlashMask.frame(FlashMaskCut(pop = false), 0.3)
        assertEquals(0.65, full.dark, 1e-9)
        assertEquals(1.0, FlashMask.frame(FlashMaskCut(), 0.95).dark, 1e-9)
    }

    @Test fun pickCutsGivesTheCutInFrontOfEachPickedClip() {
        val m = EditorModel(Project(name = "t", clips = (0 until 4).map { Clip(mediaFile = "$it.mp4", sourceDuration = 4.0) }), null)
        m.setCutTransition(0, MotionAnim.slideLeft)
        m.startCutPick(0)
        val pick = m.applyPick!!
        assertEquals("Tap clips: the cut in front of each gets it", pick.hint)
        m.applyPick = pick.tapped(m.project.clips[0].id).tapped(m.project.clips[3].id)
        m.finishApplyPick()
        assertNull(m.project.clips[0].cut)
        assertNull(m.project.clips[2].cut)
        assertEquals(MotionAnim.slideLeft, m.project.clips[3].cut?.kind)
        m.setCutStyle(0, CutStyleKind.flashMask)
    }

    @Test fun retuneSpeedInMs() {
        assertEquals(0.0, AutotuneFX().retuneMs, 0.0)
        assertEquals(400.0, AutotuneFX(speed = 0.0).retuneMs, 0.0)
    }
}
