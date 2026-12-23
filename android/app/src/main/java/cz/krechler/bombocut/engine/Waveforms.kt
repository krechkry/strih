// Ported from Bombocut/Engine/Waveform.swift: the shape of a sound file, read once and kept on disk (cache/waveforms).
package cz.krechler.bombocut.engine

import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Path
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import java.io.File
import java.util.Collections
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sqrt

object WaveformCache {
    /** Peaks per second. */
    const val rate = 100.0
    @Volatile var folder: File? = null

    private val store = mutableStateMapOf<String, FloatArray>()
    private val reading = Collections.synchronizedSet(HashSet<String>())
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val gate = Semaphore(2)

    /** The file's peaks, or null while they are being read (what asked is drawn again then); empty: no sound. */
    fun peaks(file: String): FloatArray? {
        store[file]?.let { return it }
        val dir = folder ?: return null
        if (!reading.add(file)) return null
        scope.launch {
            val kept = File(dir, "$file.peaks")
            val p = runCatching { if (kept.length() > 0) kept.readBytes().let { b -> FloatArray(b.size) { (b[it].toInt() and 255) / 255f } } else null }.getOrNull()
                ?: gate.withPermit { read(Paths.mediaFile(file)) }?.also { r ->
                    runCatching { dir.mkdirs(); kept.writeBytes(ByteArray(r.size) { Math.round(r[it] * 255).toByte() }) }
                }
            store[file] = p ?: FloatArray(0)
            reading.remove(file)
        }
        return null
    }

    /** The loudest of every 10 ms, louder looking like editors draw it (sqrt of the level over the file's loudest). */
    private suspend fun read(f: File): FloatArray? = try {
        val out = ArrayList<Float>(); var cur = 0f; var n = 0
        SpeechCleanup.decode(f) { x, ch, sr, _, _ ->
            val per = max(1, (sr / rate).toInt())
            for (i in 0 until x.size / ch) {
                var m = 0f
                for (k in 0 until ch) m += x[i * ch + k]
                cur = max(cur, abs(m / ch))
                if (++n == per) { out.add(cur); cur = 0f; n = 0 }
            }
        }
        if (n > 0) out.add(cur)
        val top = max(out.maxOrNull() ?: 1f, 0.05f)
        if (out.isEmpty()) null else FloatArray(out.size) { min(1f, sqrt(out[it] / top)) }
    } catch (e: Exception) { null }

    /** The columns (0...1) of a stretch of the file, scaled to the stretch's loudest (iOS WaveformShape). */
    fun columns(peaks: FloatArray, from: Double, length: Double, n: Int): FloatArray {
        val cols = FloatArray(n)
        if (peaks.isEmpty() || length <= 0) return cols
        var top = 0f
        for (k in 0 until n) {
            val a = max(0, floor((from + k * length / n) * rate).toInt())
            val z = min(peaks.size, max(a + 1, ceil((from + (k + 1) * length / n) * rate).toInt()))
            var m = 0f
            for (i in a until z) m = max(m, peaks[i])
            cols[k] = m * m; top = max(top, cols[k])
        }
        if (top <= 0.0001f) return FloatArray(n)
        return FloatArray(n) { (cols[it] / top).pow(0.7f) }
    }

    /** One solid shape rising from the bottom edge (`step`: pixels per column, `least`: the thinnest line). */
    fun path(peaks: FloatArray, from: Double, length: Double, size: Size, step: Float, least: Float): Path {
        val p = Path()
        if (size.width <= 1) return p
        val n = max(1, (size.width / step).toInt())
        val cols = columns(peaks, from, length, n)
        if (cols.all { it == 0f }) return p
        p.moveTo(0f, size.height)
        for (k in 0 until n) p.lineTo((k + 0.5f) * step, size.height - max(least, size.height * 0.66f * cols[k]))
        p.lineTo(n * step, size.height)
        p.close()
        return p
    }
}
