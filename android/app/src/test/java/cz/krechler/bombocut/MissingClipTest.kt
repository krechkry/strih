package cz.krechler.bombocut

import cz.krechler.bombocut.engine.MissingClip
import cz.krechler.bombocut.engine.StillVideo
import cz.krechler.bombocut.engine.missingFiles
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Before
import org.junit.Test
import java.io.File
import java.nio.file.Files

class MissingClipTest {
    @Before fun media() {
        Paths.docs = Files.createTempDirectory("docs").toFile()
        Paths.ensure()
        for (n in listOf("here.mp4", MissingClip.name())) File(Paths.media, n).writeText("x")
    }

    private val here = Clip(mediaFile = "here.mp4", sourceDuration = 5.0)
    private val gone = Clip(mediaFile = "gone.mp4", sourceDuration = 10.0, inPoint = 2.0, outPoint = 8.0, speed = 2.0, opacity = 0.5,
                            cut = CutTransition(kind = MotionAnim.fade, duration = 0.4))

    @Test fun theStandInLastsAsLongAsTheClip() {
        val s = MissingClip.standIn(gone, "m.mp4")
        assertEquals(gone.duration, s.duration, 1e-9)
        assertEquals("m.mp4", s.mediaFile)
        assertEquals(gone.headHandle, s.headHandle, 1e-9)
        assertEquals(gone.tailHandle, s.tailHandle, 1e-9)
        assertEquals(1.0, s.aspect!!, 0.0)
        // its look and transition stay
        assertEquals(gone.cut, s.cut)
        assertEquals(0.5, s.opacity, 0.0)
        // longer than the stand-in video: slowed down to fit
        val long = MissingClip.standIn(Clip(mediaFile = "gone.mp4", sourceDuration = 90.0), "m.mp4")
        assertEquals(90.0, long.duration, 1e-6)
        assertEquals(StillVideo.length, long.outPoint, 1e-6)
        val turned = MissingClip.standIn(gone.reversing("reversed.mp4", 6.0), "m.mp4")
        assertNull(turned.reversed)
        assertEquals(gone.duration, turned.duration, 1e-9)
    }

    @Test fun onlyWhatIsGoneChanges() {
        val fine = Project(name = "x", clips = listOf(here), audio = listOf(AudioItem(file = "here.mp4", name = "a", sourceDuration = 3.0, start = 0.0, duration = 3.0)))
        assertSame(fine, MissingClip.fill(fine))
        assertEquals(0, fine.missingFiles)
        val p = fine.copy(clips = listOf(here, gone, here), audio = fine.audio + AudioItem(file = "lost.m4a", name = "b", sourceDuration = 3.0, start = 0.0, duration = 3.0),
                          overlays = listOf(Overlay(kind = OverlayKind.Video("lost.mp4", 4.0, 0.0), start = 0.0, duration = 2.0),
                                            Overlay(kind = OverlayKind.Text("hi"), start = 0.0, duration = 2.0)))
        assertEquals(3, p.missingFiles)
        val f = MissingClip.fill(p)
        assertEquals(listOf("here.mp4", MissingClip.name(), "here.mp4"), f.clips.map { it.mediaFile })
        assertEquals(p.duration, f.duration, 1e-9)
        assertEquals(p.clipStarts, f.clipStarts)
        assertEquals(listOf("a"), f.audio.map { it.name })
        assertEquals(1, f.overlays.size)
    }

    @Test fun itsNameSaysTheLanguage() {
        assertTrue(MissingClip.name("Clip missing") != MissingClip.name("Klip chybí"))
        assertTrue(MissingClip.isHelper(MissingClip.name()) && !MissingClip.isHelper("still-1.mp4"))
    }
}
