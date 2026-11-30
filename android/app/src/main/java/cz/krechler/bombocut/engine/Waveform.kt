// Ported from Bombocut/Engine/Waveform.swift (iOS 1.3.2): WaveformCache. The loudness of a sound file, 100 values a
// second (peak per 10 ms, 0...1, shaped louder looking), read once and kept on disk in the cache, so a block in the
// timeline shows its real shape. Two files at a time (iOS: dozens decoding at once overloaded the media services).
package cz.krechler.bombocut.engine

import androidx.compose.runtime.mutableStateMapOf
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.WaveformMath
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.math.abs

object WaveformCache {
    @Volatile var folder: File? = null

    private val store = mutableStateMapOf<String, FloatArray>()
    private val reading = mutableSetOf<String>()
    /** Files with no sound to read (not tried again while the app runs). */
    private val none = mutableSetOf<String>()
    private val gate = Semaphore(2)
    private val scope = MainScope()

    /** The file's peaks, or null while they are being read (Compose shows them once they are there). */
    fun peaks(file: String): FloatArray? {
        store[file]?.let { return it }
        if (file in none || !reading.add(file)) return null
        scope.launch {
            val p = withContext(Dispatchers.IO) { load(file) ?: gate.withPermit { read(file) } }
            reading.remove(file)
            if (p != null) store[file] = p else none.add(file)
        }
        return null
    }

    private fun cache(file: String): File? = folder?.let { File(it, "$file.peaks") }

    private fun load(file: String): FloatArray? =
        cache(file)?.takeIf { it.exists() && it.length() > 0 }?.let { WaveformMath.fromBytes(it.readBytes()) }

    /** Reads the whole file once (mono: the louder side) and keeps the loudest of every 10 ms. */
    private fun read(file: String): FloatArray? = try { readPeaks(file) } catch (e: Exception) { null }

    private fun readPeaks(file: String): FloatArray? {
        var per = 480
        val raw = FloatBuf()
        var cur = 0f; var n = 0
        PcmDecoder.stream(Paths.mediaFile(file), {}, { true }, { per = maxOf(1, (it / WaveformMath.rate).toInt()) }) { l, r ->
            val v = maxOf(abs(l), abs(r))
            if (v > cur) cur = v
            if (++n == per) { raw.add(minOf(1f, cur)); cur = 0f; n = 0 }
        }
        if (n > 0) raw.add(minOf(1f, cur))
        if (raw.size == 0) return null
        val shaped = WaveformMath.shaped(raw.toArray())
        cache(file)?.let { it.parentFile?.mkdirs(); it.writeBytes(WaveformMath.toBytes(shaped)) }
        return shaped
    }
}
