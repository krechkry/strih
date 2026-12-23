// Ported from Bombocut/Engine/AutoMixAnalyzer.swift (iOS 1.4): Auto Mix's ears. Decodes the used part of every
// sound (MediaCodec instead of AVAssetReader) and measures its loudness (BS.1770). Apple's speech / music classifier
// has no Android twin: clips and voiceovers count as dialogue, sound items as music, short ones as effects, and
// where a dialogue sound talks comes from its own loudness (LoudnessMeter.active). Nothing leaves the phone.
package cz.krechler.bombocut.engine

import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.AutoMixSource
import cz.krechler.bombocut.model.LoudnessMeter
import cz.krechler.bombocut.model.MixCategory
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.TimeSpan
import java.nio.ByteOrder
import java.util.UUID

object AutoMixAnalyzer {
    data class Input(val id: UUID, val isClip: Boolean, val name: String, val file: String, val sourceStart: Double,
                     val sourceEnd: Double, val timelineStart: Double, val timelineEnd: Double, val voiceover: Boolean,
                     val volume: Double, /** The cleaned speech, heard instead of the file (same timing). */ val clean: java.io.File? = null)

    /** Every sound in the project that plays (muted ones and pictures left alone). */
    fun inputs(p: Project): List<Input> {
        val out = mutableListOf<Input>()
        val starts = p.clipStarts
        p.clips.forEachIndexed { i, c ->
            if (c.volume > 0.001 && !c.isOff && !c.still && c.outPoint - c.inPoint > 0.05)
                out.add(Input(c.id, true, locf("Clip %lld", i + 1), c.mediaFile, c.inPoint, c.outPoint, starts[i], starts[i] + c.duration,
                              false, c.volume, SpeechCleanup.ready(c)))
        }
        val end = p.duration
        for (a in p.audio) {
            if (a.volume <= 0.001 || a.isOff || a.start >= end) continue
            val len = minOf(a.duration, end - a.start)
            if (len <= 0.05) continue
            out.add(Input(a.id, false, a.name, a.file, a.inPoint, a.inPoint + len * a.speed, a.start, a.start + len,
                          a.file.startsWith("voice"), a.volume, SpeechCleanup.ready(a)))
        }
        return out
    }

    /** What it is when nothing tells us better (iOS guess without the classifier's shares). */
    fun guess(inp: Input): MixCategory = when {
        inp.voiceover || inp.isClip -> MixCategory.dialogue
        inp.timelineEnd - inp.timelineStart <= 8 -> MixCategory.effects
        else -> MixCategory.music
    }

    fun measure(inp: Input): AutoMixSource? {
        val meter = decode((inp.clean ?: Paths.mediaFile(inp.file)).path, inp.sourceStart, inp.sourceEnd) ?: return null
        val cat = guess(inp)
        // speech on the timeline: where it talks, from the sound's own start, at its speed
        val k = (inp.timelineEnd - inp.timelineStart) / maxOf(inp.sourceEnd - inp.sourceStart, 1e-6)
        val speech = if (cat == MixCategory.dialogue) meter.active().map {
            TimeSpan(inp.timelineStart + it.start * k, minOf(inp.timelineEnd, inp.timelineStart + it.end * k))
        } else emptyList()
        val talks = meter.active()
        val speechLufs = if (cat == MixCategory.dialogue && talks.isNotEmpty())
            meter.integrated { t -> talks.any { t >= it.start && t <= it.end } } else null
        return AutoMixSource(inp.id, inp.isClip, inp.name, cat, cat, meter.integrated(), speechLufs, meter.momentaryMax(),
                             TimeSpan(inp.timelineStart, inp.timelineEnd), speech, inp.volume)
    }

    /** The file's sound from `from` to `to` (seconds) through the meter; null when it has none. */
    fun decode(path: String, from: Double, to: Double): LoudnessMeter? {
        val ex = MediaExtractor()
        try {
            ex.setDataSource(path)
            val track = (0 until ex.trackCount).firstOrNull {
                ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true
            } ?: return null
            ex.selectTrack(track)
            val fmt = ex.getTrackFormat(track)
            val codec = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
            codec.configure(fmt, null, null, 0)
            codec.start()
            ex.seekTo((from * 1e6).toLong(), MediaExtractor.SEEK_TO_PREVIOUS_SYNC)
            val startUs = (from * 1e6).toLong(); val endUs = (to * 1e6).toLong()
            var sr = fmt.getInteger(MediaFormat.KEY_SAMPLE_RATE)
            var ch = fmt.getInteger(MediaFormat.KEY_CHANNEL_COUNT)
            var meter = LoudnessMeter(ch, sr)
            var buf = FloatArray(0)
            val info = MediaCodec.BufferInfo()
            var inputDone = false; var outputDone = false
            while (!outputDone) {
                if (!inputDone) {
                    val i = codec.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val n = ex.readSampleData(codec.getInputBuffer(i)!!, 0)
                        if (n < 0 || ex.sampleTime > endUs) { codec.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); inputDone = true }
                        else { codec.queueInputBuffer(i, 0, n, ex.sampleTime, 0); ex.advance() }
                    }
                }
                val o = codec.dequeueOutputBuffer(info, 10_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) {
                    codec.outputFormat.let { sr = it.getInteger(MediaFormat.KEY_SAMPLE_RATE); ch = it.getInteger(MediaFormat.KEY_CHANNEL_COUNT) }
                    if (meter.steps.isEmpty()) meter = LoudnessMeter(ch, sr)
                } else if (o >= 0) {
                    val sb = codec.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder()).asShortBuffer()
                    val frames = info.size / 2 / ch
                    // only the part from the in point to the out point
                    val t0 = info.presentationTimeUs
                    val skip = if (t0 < startUs) minOf(frames, ((startUs - t0) * sr / 1_000_000).toInt()) else 0
                    val keep = if (t0 + frames * 1_000_000L / sr > endUs) maxOf(0, ((endUs - t0) * sr / 1_000_000).toInt()) else frames
                    val n = maxOf(0, minOf(frames, keep) - skip) * ch
                    if (buf.size < n) buf = FloatArray(n)
                    // one channel plays from both sides (iOS reads everything as stereo): 3 dB more
                    val k = if (ch == 1) 1.4142135f / 32768f else 1 / 32768f
                    for (j in 0 until n) buf[j] = sb.get(skip * ch + j) * k
                    if (n > 0) meter.add(buf, n)
                    codec.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) outputDone = true
                }
            }
            codec.stop(); codec.release()
            return meter
        } catch (e: Exception) {
            return null
        } finally {
            ex.release()
        }
    }
}
