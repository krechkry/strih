package cz.krechler.bombocut

import cz.krechler.bombocut.engine.Transcriber
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertSame
import org.junit.Assert.assertTrue
import org.junit.Test

/**
 * Captions for picked clips (iOS CaptionSoundTests): a muted clip whose sound was taken out onto the sound lane
 * (Sound from video) is still heard; music under a clip with its own sound stays out.
 */
class CaptionSoundTest {
    private fun clip(volume: Double = 1.0) = Clip(mediaFile = "a.mp4", sourceDuration = 5.0, volume = volume)
    private fun sound(start: Double, duration: Double = 5.0) =
        AudioItem(file = "s.m4a", name = "s", sourceDuration = 20.0, start = start, duration = duration)

    @Test fun mutedPickedClipKeepsItsSoundFromVideo() {
        val c = clip(volume = 0.0)
        val p = Project(name = "t", clips = listOf(c), audio = listOf(sound(0.0)))
        val heard = Transcriber.heard(p, setOf(c.id))
        assertEquals("the clip's own voice on the sound lane is heard", 1, heard.audio.size)
        assertTrue(Transcriber.audible(heard))
    }

    @Test fun pickedClipWithItsOwnSoundDropsTheMusic() {
        val c = clip()
        val p = Project(name = "t", clips = listOf(c), audio = listOf(sound(0.0)))
        assertTrue("music under a clip with sound stays out", Transcriber.heard(p, setOf(c.id)).audio.isEmpty())
    }

    @Test fun onlySoundsUnderTheMutedPickedClip() {
        val a = clip(); val b = clip(volume = 0.0); val d = clip()
        val p = Project(name = "t", clips = listOf(a, b, d), audio = listOf(sound(0.0, 4.0), sound(5.0), sound(10.0, 5.0).copy(disabled = true)))
        val heard = Transcriber.heard(p, setOf(b.id))
        assertEquals(listOf(5.0), heard.audio.map { it.start })
        assertEquals("a clip not picked is silent", 0.0, heard.clips[0].volume, 0.0)
        assertEquals(0.0, heard.clips[1].volume, 0.0)
    }

    @Test fun wholeTimelineIsHeardAsItIs() {
        val p = Project(name = "t", clips = listOf(clip()), audio = listOf(sound(0.0)))
        assertSame(p, Transcriber.heard(p))
    }

    @Test fun mutedClipWithNothingUnderItHasNothingToHear() {
        val c = clip(volume = 0.0)
        val p = Project(name = "t", clips = listOf(c, clip()))
        assertFalse("the panel says the clips are muted instead of listening to silence", Transcriber.audible(Transcriber.heard(p, setOf(c.id))))
    }
}

/** Clips whose file has no sound track count as muted for captions (iOS: nothing to listen to). */
class CaptionNoSoundTrackTest {
    @org.junit.Test fun aClipWithoutASoundTrackIsNotHeard() {
        val clips = listOf(cz.krechler.bombocut.model.Clip(mediaFile = "silent.mp4", sourceDuration = 3.0),
                           cz.krechler.bombocut.model.Clip(mediaFile = "pic.mp4", sourceDuration = 2.0, still = true))
        val p = cz.krechler.bombocut.model.Project(name = "t", clips = clips)
        org.junit.Assert.assertFalse(cz.krechler.bombocut.engine.Transcriber.audible(p) { it != "silent.mp4" })
        org.junit.Assert.assertTrue(cz.krechler.bombocut.engine.Transcriber.audible(p) { true })
    }
}
