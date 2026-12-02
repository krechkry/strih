// Ported from Bombocut/Engine/SpeechCleanup.swift AudioReverser (iOS 1.4): a sound played backwards. The whole file
// is decoded (like the speech tools read it), turned round and written as a WAV next to the original in the Media
// folder. Rework: the decoded sound goes to a temporary file first and is read back from its end, so a long song
// never sits in memory.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.Paths
import java.io.File
import java.io.RandomAccessFile
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

object AudioReverser {
    /** The reversed copy's file name and length (seconds), or null when the file has no sound. */
    suspend fun reverse(file: String, progress: (Double) -> Unit = {}): Pair<String, Double>? {
        Paths.ensure()
        val name = UUID.randomUUID().toString().uppercase() + ".wav"
        val out = Paths.mediaFile(name)
        val raw = File(out.path + ".raw")
        try {
            var rate = 0
            var frames = 0L
            RandomAccessFile(raw, "rw").use { f ->
                f.setLength(0)
                SpeechCleanup.decode(Paths.mediaFile(file)) { samples, channels, sampleRate, at, total ->
                    if (rate == 0) {
                        rate = sampleRate
                        // the sound starts later than the file: silence first, so the copy is as long as the file
                        val pad = (at * rate).toLong()
                        if (pad > 0) { f.write(ByteArray((pad * 4).toInt())); frames += pad }
                    }
                    val n = samples.size / channels
                    val b = ByteBuffer.allocate(n * 4).order(ByteOrder.LITTLE_ENDIAN)
                    for (i in 0 until n) {
                        val l = samples[i * channels]
                        val r = if (channels > 1) samples[i * channels + 1] else l
                        b.putShort((l.coerceIn(-1f, 1f) * 32767).toInt().toShort())
                        b.putShort((r.coerceIn(-1f, 1f) * 32767).toInt().toShort())
                    }
                    f.write(b.array()); frames += n
                    if (total > 0) progress(minOf(0.5, at / total / 2))
                }
            }
            if (rate == 0 || frames == 0L) return null
            writeReversed(raw, out, rate, frames) { progress(0.5 + it / 2) }
            return name to frames.toDouble() / rate
        } catch (e: Throwable) {
            out.delete(); throw e
        } finally {
            raw.delete()
        }
    }

    /** `raw` (16-bit stereo frames) from its last frame to its first, as a WAV. */
    fun writeReversed(raw: File, out: File, rate: Int, frames: Long, progress: (Double) -> Unit = {}) {
        RandomAccessFile(raw, "r").use { src ->
            RandomAccessFile(out, "rw").use { dst ->
                dst.setLength(0)
                dst.write(SpeechCleanup.WavWriter.header(rate, frames))
                val block = 65_536
                val buf = ByteArray(block * 4)
                val rev = ByteArray(block * 4)
                var end = frames
                while (end > 0) {
                    val n = minOf(block.toLong(), end).toInt()
                    src.seek((end - n) * 4)
                    src.readFully(buf, 0, n * 4)
                    for (i in 0 until n) System.arraycopy(buf, (n - 1 - i) * 4, rev, i * 4, 4)
                    dst.write(rev, 0, n * 4)
                    end -= n
                    progress(1 - end.toDouble() / frames)
                }
            }
        }
    }
}
