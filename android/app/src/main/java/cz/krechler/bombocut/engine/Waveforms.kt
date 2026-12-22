// Ported from Bombocut/Engine/Waveform.swift: the loudness of a file, 100 values a second (the peak of every 10 ms),
// read once off the main thread and kept on disk in the cache folder, so clips, sounds and video layers show the real
// shape of what they play.
package cz.krechler.bombocut.engine

import android.media.AudioFormat
import android.media.MediaCodec
import android.media.MediaExtractor
import android.media.MediaFormat
import androidx.compose.runtime.mutableStateMapOf
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Retime
import java.io.File
import java.nio.ByteOrder
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sqrt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext

object Waveforms {
    const val rate = 100.0
    @Volatile var folder: File? = null

    /** What is read already (seen by the timeline: it draws again when a file's shape arrives). Empty: no sound. */
    private val store = mutableStateMapOf<String, ByteArray>()
    private val reading = HashSet<String>()
    /** Files whose sound could not be read: how many times, and when last. */
    private val failures = HashMap<String, Pair<Int, Long>>()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    /** Two files at a time: every decoder more is one less for the preview. */
    private val gate = Semaphore(2)

    /** The file's peaks (0...255), or null while they are being read. Main thread. */
    fun peaks(file: String): ByteArray? {
        store[file]?.let { return it }
        if (file in reading) return null
        // a file that couldn't be read waits a little (longer each time) and gives up after a few tries
        failures[file]?.let { (n, at) -> if (n >= 4 || System.currentTimeMillis() - at < n * 5000L) return null }
        reading += file
        scope.launch {
            val got = withContext(Dispatchers.IO) { load(file) ?: gate.withPermit { read(file) } }
            reading -= file
            if (got != null) { failures -= file; store[file] = got }
            else failures[file] = (failures[file]?.first ?: 0) + 1 to System.currentTimeMillis()
        }
        return null
    }

    private fun cached(file: String): File? = folder?.let { File(it, "$file.peaks") }

    private fun load(file: String): ByteArray? = runCatching { cached(file)?.takeIf { it.exists() && it.length() > 0 }?.readBytes() }.getOrNull()

    /** The whole file once: the loudest of every 10 ms, drawn louder than it is (quiet parts still show). Empty when it has
     *  no sound at all (a photo, a silent video), null when it could not be read. */
    private fun read(file: String): ByteArray? {
        val f = Paths.mediaFile(file)
        if (!f.exists()) return null
        val ex = MediaExtractor()
        var codec: MediaCodec? = null
        try {
            try { ex.setDataSource(f.path) } catch (e: Exception) { return ByteArray(0) }   // a picture: nothing to hear
            val track = (0 until ex.trackCount).firstOrNull { ex.getTrackFormat(it).getString(MediaFormat.KEY_MIME)?.startsWith("audio/") == true }
                ?: return ByteArray(0)
            ex.selectTrack(track)
            val fmt = ex.getTrackFormat(track)
            val c = MediaCodec.createDecoderByType(fmt.getString(MediaFormat.KEY_MIME)!!)
            codec = c
            c.configure(fmt, null, null, 0)
            c.start()
            val out = PeakMaker()
            out.format(fmt)
            val info = MediaCodec.BufferInfo()
            var fed = false
            while (true) {
                if (!fed) {
                    val i = c.dequeueInputBuffer(10_000)
                    if (i >= 0) {
                        val n = ex.readSampleData(c.getInputBuffer(i)!!, 0)
                        if (n < 0) { c.queueInputBuffer(i, 0, 0, 0, MediaCodec.BUFFER_FLAG_END_OF_STREAM); fed = true }
                        else { c.queueInputBuffer(i, 0, n, ex.sampleTime, 0); ex.advance() }
                    }
                }
                val o = c.dequeueOutputBuffer(info, 10_000)
                if (o == MediaCodec.INFO_OUTPUT_FORMAT_CHANGED) out.format(c.outputFormat)
                else if (o >= 0) {
                    if (info.size > 0) out.add(c.getOutputBuffer(o)!!.order(ByteOrder.nativeOrder()), info.size)
                    c.releaseOutputBuffer(o, false)
                    if (info.flags and MediaCodec.BUFFER_FLAG_END_OF_STREAM != 0) break
                }
            }
            val shaped = shaped(out.done())
            if (shaped.isEmpty()) return null
            cached(file)?.let { runCatching { it.parentFile?.mkdirs(); it.writeBytes(shaped) } }
            return shaped
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "waveform failed", e)
            return null
        } finally {
            runCatching { codec?.stop() }
            runCatching { codec?.release() }
            ex.release()
        }
    }

    /** Peaks (0...1) as they are kept: the square root of their part of the file's loudest one. */
    fun shaped(peaks: List<Float>): ByteArray {
        val top = maxOf(peaks.maxOrNull() ?: return ByteArray(0), 0.05f)
        return ByteArray(peaks.size) { (minOf(1f, sqrt(peaks[it] / top)) * 255).roundToInt().toByte() }
    }

    /** The loudest of every 10 ms, whatever the decoder's format is. */
    private class PeakMaker {
        private val peaks = ArrayList<Float>()
        private var channels = 1
        private var sampleRate = 44100
        private var float = false
        private var cur = 0f
        private var frames = 0L

        fun format(f: MediaFormat) {
            if (f.containsKey(MediaFormat.KEY_SAMPLE_RATE)) sampleRate = maxOf(1, f.getInteger(MediaFormat.KEY_SAMPLE_RATE))
            if (f.containsKey(MediaFormat.KEY_CHANNEL_COUNT)) channels = maxOf(1, f.getInteger(MediaFormat.KEY_CHANNEL_COUNT))
            float = f.containsKey(MediaFormat.KEY_PCM_ENCODING) && f.getInteger(MediaFormat.KEY_PCM_ENCODING) == AudioFormat.ENCODING_PCM_FLOAT
        }

        fun add(b: java.nio.ByteBuffer, size: Int) {
            val floats = if (float) b.asFloatBuffer() else null
            val shorts = if (float) null else b.asShortBuffer()
            val n = size / (if (float) 4 else 2) / channels
            for (i in 0 until n) {
                var m = 0f
                for (k in 0 until channels) m += floats?.get(i * channels + k) ?: (shorts!!.get(i * channels + k) / 32768f)
                m = abs(m / channels)
                if (m > cur) cur = m
                frames++
                // by the clock of the whole file, so a rate that doesn't divide by 100 doesn't drift
                if (frames * rate >= (peaks.size + 1) * sampleRate.toDouble()) { peaks += cur; cur = 0f }
            }
        }

        fun done(): List<Float> { if (cur > 0) peaks += cur; return peaks }
    }

    /** Points per column (dp): dense, like an editor draws it. */
    const val step = 1.5f

    /**
     * The heights (0...1 of the band) of the columns of a stretch of a file, one every `step` dp of `width`: the loudest
     * point of the whole stretch reaches the top. `at` gives the file second at a part (0...1) of the block's width, so
     * speed curves come out right. Only the columns from `a` to `b` (parts of the width) are made. Fades (parts of the
     * width) bend it down to nothing at the ends, as they sound.
     */
    fun columns(peaks: ByteArray, count: Int, a: Double, b: Double, fadeIn: Double, fadeOut: Double, top: Double, at: (Double) -> Double): FloatArray {
        val first = floor(a * count).toInt().coerceIn(0, count)
        val last = ceil(b * count).toInt().coerceIn(first, count)
        return FloatArray(last - first) { j ->
            val k = first + j
            val level = loudest(peaks, at(k.toDouble() / count), at((k + 1.0) / count))
            val u = (k + 0.5) / count
            var g = 1.0
            if (fadeIn > 1e-4 && u < fadeIn) g = minOf(g, u / fadeIn)
            if (fadeOut > 1e-4 && u > 1 - fadeOut) g = minOf(g, (1 - u) / fadeOut)
            ((level / top).pow(0.7) * maxOf(0.0, g)).toFloat()
        }
    }

    /** The level (0...1) of the loudest peak between two file seconds: the square of what is kept. */
    fun loudest(peaks: ByteArray, s0: Double, s1: Double): Double {
        val a = maxOf(0, floor(s0 * rate).toInt())
        val z = minOf(peaks.size, maxOf(a + 1, ceil(s1 * rate).toInt()))
        var m = 0
        for (i in a until z) { val v = peaks[i].toInt() and 0xff; if (v > m) m = v }
        return (m / 255.0) * (m / 255.0)
    }
}

/** What a block on the timeline plays: the file seconds under its width. */
class WavePart(val file: String, val length: Double, val fadeIn: Double, val fadeOut: Double, val from: Double, val speed: Double, val retime: Retime? = null,
               private val retimeFrom: Double = 0.0) {
    /** File second at `t` seconds from the block's start. */
    fun source(t: Double): Double = retime?.source(retimeFrom + t) ?: (from + t * speed)
}
