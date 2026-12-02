package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.setAudioReversed
import cz.krechler.bombocut.editor.setAudioSpeed
import cz.krechler.bombocut.editor.unreverseAudio
import cz.krechler.bombocut.engine.AudioReverser
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.io.File
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** A sound's speed and Reverse (iOS setAudioSpeed, reverseAudio, AudioReverser). */
class SoundEditsTest {
    private val song = AudioItem(file = "song.m4a", name = "Song", sourceDuration = 60.0, inPoint = 10.0, start = 0.0, duration = 8.0)
    private fun model() = EditorModel(Project(name = "t", clips = listOf(Clip(mediaFile = "a.mp4", sourceDuration = 30.0)), audio = listOf(song)), null)

    @Test fun speedKeepsTheStretchWithinTheVideo() {
        val m = model()
        m.setAudioSpeed(song.id, 2.0)
        assertEquals(4.0, m.project.audio[0].duration, 1e-9)
        m.setAudioSpeed(song.id, 0.5)
        // 8 s of the file at half speed would be 16 s, the video is 30 s long
        assertEquals(16.0, m.project.audio[0].duration, 1e-9)
    }

    @Test fun reverseAndBackMirrorTheStretch() {
        val m = model()
        m.setAudioReversed(song.id, "rev.wav", 60.0)
        val r = m.project.audio[0]
        assertEquals("rev.wav", r.file)
        // seconds 10...18 forwards are seconds 42...50 of the reversed copy
        assertEquals(42.0, r.inPoint, 1e-9)
        m.unreverseAudio(song.id)
        val f = m.project.audio[0]
        assertEquals("song.m4a", f.file); assertEquals(10.0, f.inPoint, 1e-9); assertNull(f.reverse)
    }

    @Test fun framesComeOutLastFirst() {
        val dir = createTempDirectory()
        val raw = File(dir, "a.raw"); val out = File(dir, "a.wav")
        val b = ByteBuffer.allocate(3 * 4).order(ByteOrder.LITTLE_ENDIAN)
        for (i in 1..3) { b.putShort(i.toShort()); b.putShort((-i).toShort()) }
        raw.writeBytes(b.array())
        AudioReverser.writeReversed(raw, out, 48_000, 3)
        val w = ByteBuffer.wrap(out.readBytes()).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(44 + 12, out.length().toInt())
        assertEquals(3, w.getShort(44).toInt()); assertEquals(-3, w.getShort(46).toInt())
        assertEquals(1, w.getShort(52).toInt())
        dir.deleteRecursively()
    }

    private fun createTempDirectory(): File = kotlin.io.path.createTempDirectory("rev").toFile()
}
