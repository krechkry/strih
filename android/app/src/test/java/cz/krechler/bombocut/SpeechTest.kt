package cz.krechler.bombocut

import cz.krechler.bombocut.editor.EditorModel
import cz.krechler.bombocut.editor.setSpeech
import cz.krechler.bombocut.editor.setSpeechAll
import cz.krechler.bombocut.engine.SpeechCleanup
import cz.krechler.bombocut.engine.speechSource
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SpeechFX
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Test
import java.nio.ByteBuffer
import java.nio.ByteOrder

/** Speech > Remove noise (iOS SpeechSheet / SpeechCleanup): settings, cache key, mixing, the WAV. */
class SpeechTest {
    private val a = Clip(mediaFile = "a.mp4", sourceDuration = 4.0)
    private val b = Clip(mediaFile = "b.mp4", sourceDuration = 4.0)

    @Test fun offIsStoredAsNothingAndUndoes() {
        val m = EditorModel(Project(name = "t", clips = listOf(a, b)), null)
        m.tapClip(a.id)
        m.setSpeech(SpeechFX(denoise = 0.6))
        assertEquals(0.6, m.project.clips[0].speech!!.denoise, 1e-9)
        assertNull(m.project.clips[1].speech)
        m.setSpeech(SpeechFX())
        assertNull(m.project.clips[0].speech)
        m.undo()
        assertEquals(0.6, m.project.clips[0].speech!!.denoise, 1e-9)
        m.setSpeechAll(SpeechFX(denoise = 1.0))
        assertEquals(1.0, m.project.clips[1].speech!!.denoise, 1e-9)
    }

    @Test fun onlyRemoveNoiseRendersOnAndroid() {
        assertNull(a.copy(speech = SpeechFX(restore = 1.0)).speechSource)
        assertNull(a.copy(speech = SpeechFX(denoise = 1.0), still = true).speechSource)
        assertEquals("a.mp4", a.copy(speech = SpeechFX(denoise = 1.0)).speechSource!!.file)
    }

    @Test fun keyFollowsFileAndStrength() {
        val k1 = SpeechCleanup.key(a.copy(speech = SpeechFX(denoise = 1.0)).speechSource)!!
        assertEquals(24, k1.length)
        assertEquals(k1, SpeechCleanup.key(a.copy(speech = SpeechFX(denoise = 1.0, mixIntensity = 0.2)).speechSource))
        assertNotEquals(k1, SpeechCleanup.key(a.copy(speech = SpeechFX(denoise = 0.5)).speechSource))
        assertNotEquals(k1, SpeechCleanup.key(b.copy(speech = SpeechFX(denoise = 1.0)).speechSource))
    }

    @Test fun pieceMixesTheVoiceByStrengthAfterTheRunIn() {
        // a "cleaner" that hears everything as 0.5 at 16 kHz; the source runs at 48 kHz with a 3-sample run-in
        val l = FloatArray(30) { 1f }; val r = FloatArray(30) { -1f }
        var heard = 0
        val (ol, or) = SpeechCleanup.cleanPiece(l, r, FloatArray(3), 48_000, 0.25) { mono, rate ->
            heard = mono.size; assertEquals(48_000, rate)
            FloatArray(mono.size / 3 + 1) { 0.5f } to 16_000
        }
        assertEquals(33, heard)
        assertEquals(30, ol.size)
        assertEquals(0.25f * 0.5f + 0.75f * 1f, ol[10], 1e-6f)
        assertEquals(0.25f * 0.5f + 0.75f * -1f, or[10], 1e-6f)
    }

    @Test fun resamplesLinearly() {
        val x = floatArrayOf(0f, 1f, 2f)
        assertEquals(0.5f, SpeechCleanup.resampled(x, 16_000, 32_000, 1), 1e-6f)
        assertEquals(2f, SpeechCleanup.resampled(x, 16_000, 32_000, 4), 1e-6f)
        assertEquals(0f, SpeechCleanup.resampled(x, 16_000, 32_000, 9), 1e-6f)
    }

    @Test fun wavHeaderSizes() {
        val h = ByteBuffer.wrap(SpeechCleanup.WavWriter.header(48_000, 100)).order(ByteOrder.LITTLE_ENDIAN)
        assertEquals(36 + 400, h.getInt(4))
        assertEquals(2, h.getShort(22).toInt())
        assertEquals(48_000, h.getInt(24))
        assertEquals(400, h.getInt(40))
    }
}
