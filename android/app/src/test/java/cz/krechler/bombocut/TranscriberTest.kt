package cz.krechler.bombocut

import cz.krechler.bombocut.engine.Transcriber
import cz.krechler.bombocut.engine.Transcriber.TokenTiming
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import kotlin.math.PI
import kotlin.math.sin

/** Captions on Android: word pieces into words (Swift Transcriber.words) and long audio cut at quiet spots. */
class TranscriberTest {
    @Test fun piecesBecomeWords() {
        val t = listOf(
            TokenTiming("▁Ah", 0.10, 0.20), TokenTiming("oj", 0.20, 0.32),
            TokenTiming("▁li", 0.40, 0.50), TokenTiming("di", 0.50, 0.62), TokenTiming(",", 0.62, 0.66),
            TokenTiming("▁jak", 0.80, 0.95), TokenTiming("▁se", 0.90, 1.10), TokenTiming("▁máte", 1.10, 1.50), TokenTiming("?", 1.50, 1.52),
        )
        val w = Transcriber.words(t, duration = 1.45)
        assertEquals(listOf("Ahoj", "lidi,", "jak", "se", "máte?"), w.map { it.text })
        assertEquals(0.10, w[0].start, 1e-9); assertEquals(0.32, w[0].end, 1e-9)
        // punctuation doesn't stretch the word
        assertEquals(0.62, w[1].end, 1e-9)
        // overlapping words end where the next starts; nothing runs past the end
        assertEquals(0.90, w[2].end, 1e-9)
        assertTrue(w.last().end <= 1.45 + 1e-9)
    }

    @Test fun aLoneSpacePieceStartsTheNextWord() {
        // the model gives "," then a lone "▁" then "ře": two words, not "videa,ře..." (iOS 5f83783d)
        val t = listOf(TokenTiming("▁videa", 0.0, 0.4), TokenTiming(",", 0.4, 0.45), TokenTiming("▁", 0.5, 0.5),
            TokenTiming("ře", 0.5, 0.6), TokenTiming("řicha", 0.6, 0.9))
        assertEquals(listOf("videa,", "řeřicha"), Transcriber.words(t, 2.0).map { it.text })
    }

    @Test fun aNumberAfterAWordIsItsOwnWord() {
        val t = listOf(TokenTiming("▁necelých", 0.0, 0.4), TokenTiming("10", 0.4, 0.6), TokenTiming("▁MP", 0.7, 0.8), TokenTiming("3", 0.8, 0.9))
        assertEquals(listOf("necelých", "10", "MP3"), Transcriber.words(t, 2.0).map { it.text })
    }

    @Test fun wrongAlphabetPiecesAreLeftOut() {
        val t = listOf(TokenTiming("▁Ahoj", 0.0, 0.3), TokenTiming("▁при", 0.3, 0.5), TokenTiming("vet", 0.5, 0.6), TokenTiming("▁lidi", 0.7, 0.9))
        assertEquals(listOf("Ahoj", "vet", "lidi"), Transcriber.words(Transcriber.inScript(t, "cs"), 2.0).map { it.text })
        val u = listOf(TokenTiming("▁Привіт", 0.0, 0.3), TokenTiming("▁hello", 0.3, 0.5), TokenTiming(",", 0.5, 0.55))
        assertEquals(listOf("Привіт,"), Transcriber.words(Transcriber.inScript(u, "uk"), 2.0).map { it.text })
        // no language: nothing filtered
        assertEquals(4, Transcriber.inScript(t, "").size)
        assertTrue(Transcriber.matches("▁žluťoučký", Transcriber.Script.LATIN))
        assertTrue(!Transcriber.matches("ж", Transcriber.Script.LATIN))
    }

    @Test fun speechWithoutWordsIsFound() {
        val rate = Transcriber.RATE
        // 0.5 s quiet noise, 3 s "speech", 1 s quiet, 3 s "speech", 0.5 s quiet
        val x = FloatArray(8 * rate) { i ->
            val s = i.toDouble() / rate
            val loud = s in 0.5..3.5 || s in 4.5..7.5
            ((if (loud) 0.3 * sin(2 * PI * 220 * s) else 0.0) + 0.002 * sin(2 * PI * 3000 * s)).toFloat()
        }
        val r = Transcriber.speechRegions(x, 0, x.size)
        assertEquals(2, r.size)
        assertEquals(0.5, r[0].first.toDouble() / rate, 0.03)
        // the first stretch has words, the second none: only the second is listened to again
        val m = Transcriber.missed(x, 0, x.size, listOf(0.6, 1.2, 2.8))
        assertEquals(1, m.size)
        assertEquals(4.5, m[0].first.toDouble() / rate, 0.03)
        // steady noise alone is no speech
        val rnd = java.util.Random(7)
        val noise = FloatArray(5 * rate) { (rnd.nextFloat() * 2 - 1) * 0.06f }
        assertTrue(Transcriber.missed(noise, 0, noise.size, emptyList()).isEmpty())
        assertTrue(Transcriber.missed(FloatArray(5 * rate), 0, 5 * rate, emptyList()).isEmpty())
    }

    @Test fun downsamplerKeepsSpeechAndDropsWhatWouldFold() {
        fun rms(x: FloatArray, from: Int = 200) = kotlin.math.sqrt(x.drop(from).dropLast(from).map { it * it }.average())
        fun run(freq: Double, chunk: Int): FloatArray {
            val d = Transcriber.Downsampler(48_000, 16_000)
            val x = FloatArray(48_000) { (0.5 * sin(2 * PI * freq * it / 48_000.0)).toFloat() }
            var i = 0
            while (i < x.size) { val n = minOf(chunk, x.size - i); d.push(x.copyOfRange(i, i + n), n); i += n }
            return d.finish()
        }
        val speech = run(1000.0, 1000)
        assertEquals(16_000.0, speech.size.toDouble(), 3.0)
        assertEquals(0.5 / kotlin.math.sqrt(2.0), rms(speech), 0.02)
        // 12 kHz would land on 4 kHz without a filter: almost gone
        assertTrue(rms(run(12_000.0, 777)) < 0.02)
        // the same however the sound comes in
        val a = run(1000.0, 1000); val b = run(1000.0, 333)
        assertEquals(a.size, b.size)
        for (k in a.indices) assertEquals(a[k], b[k], 1e-5f)
    }

    @Test fun leadingPunctuationStartsAWord() {
        val w = Transcriber.words(listOf(TokenTiming("„", 0.0, 0.05), TokenTiming("Ano", 0.05, 0.3)), 1.0)
        assertEquals(listOf("„Ano"), w.map { it.text })
    }

    @Test fun longAudioIsCutInQuietSpots() {
        val rate = Transcriber.RATE
        // 70 s of "speech" (a tone) with short pauses every 5 s and one long pause around 37 s
        val x = FloatArray(70 * rate) { i ->
            val s = i.toDouble() / rate
            val pause = (s % 5.0) > 4.85 || s in 36.6..37.4
            if (pause) 0f else (0.3 * sin(2 * PI * 220 * s)).toFloat()
        }
        val p = Transcriber.pieces(x, 0, x.size, target = 20.0, minS = 14.0, maxS = 28.0)
        assertEquals(0, p.first().first); assertEquals(x.size, p.last().second)
        for (i in 1 until p.size) assertEquals(p[i - 1].second, p[i].first)
        for ((a, b) in p) assertTrue("piece ${a.toDouble() / rate}..${b.toDouble() / rate}", b - a <= 28 * rate)
        // every cut lands in a pause
        for ((_, b) in p.dropLast(1)) {
            val s = b.toDouble() / rate
            assertTrue("cut at $s", (s % 5.0) > 4.8 || s in 36.5..37.5)
        }
        assertTrue(Transcriber.pieces(FloatArray(10 * rate), 0, 10 * rate).size == 1)
        // the app's own sizes: a 70 s clip is one piece, a 4 minute one is cut into pieces of at most 90 s
        assertEquals(1, Transcriber.pieces(x, 0, x.size).size)
        val long = FloatArray(240 * rate) { i -> (0.3 * sin(2 * PI * 220 * i / rate.toDouble())).toFloat() }
        val q = Transcriber.pieces(long, 0, long.size)
        assertTrue(q.size in 3..6)
        for ((a, b) in q) assertTrue(b - a <= 90 * rate)
    }

    @Test fun resampling() {
        val x = FloatArray(48_000) { 1f }
        assertEquals(16_000, Transcriber.resample(x, 48_000, 16_000).size)
    }
}
