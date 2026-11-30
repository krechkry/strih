// Ported from Bombocut/Engine/Analyzer.swift (iOS 1.3.2): cameraPath (Stabilize) and the subject tracking run.
// Shake: the same Lucas-Kanade + robust fit as iOS (model/CameraMotion.kt), on frames 480 px long, 30 a second.
// Tracking: iOS follows the subject with Apple Vision's object tracker; Android has no offline twin of it, so the
// picked box is followed as a textured patch (PatchFollower, the same follower iOS uses to pin overlays): its
// points are followed frame to frame and one shift + zoom moves the box. Forward from the picked frame to the
// clip's end, then backward to its start. All on the phone, nothing is sent anywhere.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.CameraPath
import cz.krechler.bombocut.model.GrayImage
import cz.krechler.bombocut.model.PatchFollower
import cz.krechler.bombocut.model.PathSample
import cz.krechler.bombocut.model.TrackSample
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.coroutineContext

object Analyzer {
    /** Cumulative camera path between source seconds t0 and t1 (Analyzer.cameraPath). `progress` 0...1. */
    suspend fun cameraPath(file: File, t0: Double, t1: Double, progress: (Double) -> Unit): List<PathSample> =
        withContext(Dispatchers.Default) {
            val path = CameraPath()
            FrameReader.read(file, t0, t1, maxSide = 480, rate = 30.0) { t, g ->
                path.add(t, g)
                progress(((t - t0) / maxOf(t1 - t0, 0.01)).coerceIn(0.0, 1.0))
            }
            path.samples.toList()
        }

    /**
     * Follows the subject in `box` (normalized x, y, w, h, top-left origin, picked at source time `anchor`) forward
     * to t1 and backward to t0. Samples: the box's middle and size at each frame.
     */
    suspend fun track(file: File, t0: Double, t1: Double, anchor: Double, box: DoubleArray,
                      progress: (Double) -> Unit): List<TrackSample> = withContext(Dispatchers.Default) {
        val total = maxOf(t1 - t0, 0.01)
        val maxSide = 640
        val forward = mutableListOf<TrackSample>()
        var f: PatchFollower? = null
        FrameReader.read(file, anchor, maxOf(t1, anchor + 0.05), maxSide, 30.0) { t, g ->
            val fl = f ?: PatchFollower(box, g.w, g.h).also { f = it }
            if (forward.isNotEmpty() && t > t1 + 1e-3) return@read
            fl.step(boosted(g))
            forward += fl.box(t)
            progress(((t - anchor) / total).coerceIn(0.0, 1.0))
        }
        // backward, one short stretch at a time (frames are read forward, followed in reverse), from the picked frame
        val backward = mutableListOf<TrackSample>()
        if (anchor - t0 > 0.02) {
            var back: PatchFollower? = null
            var chunkEnd = anchor
            var first = true
            while (chunkEnd - t0 > 0.01) {
                coroutineContext.ensureActive()
                val chunkStart = maxOf(t0, chunkEnd - 1.0)
                val frames = mutableListOf<Pair<Double, GrayImage>>()
                var seed: GrayImage? = null
                FrameReader.read(file, chunkStart, chunkEnd + if (first) 0.05 else 0.0, maxSide, 30.0) { t, g ->
                    if (t < chunkEnd - 1e-3) frames += t to g else if (first && seed == null) seed = g
                }
                if (first) {
                    first = false
                    val s = seed ?: frames.lastOrNull()?.second ?: break
                    back = PatchFollower(box, s.w, s.h).also { it.step(boosted(s)) }
                }
                val b = back ?: break
                for ((t, g) in frames.asReversed()) {
                    coroutineContext.ensureActive()
                    b.step(boosted(g))
                    backward += b.box(t)
                }
                progress(((maxOf(t1 - anchor, 0.0) + anchor - chunkStart) / total).coerceIn(0.0, 1.0))
                chunkEnd = chunkStart
            }
        }
        progress(1.0)
        (backward + forward).sortedBy { it.t }
    }

    /**
     * Frames for the tracker: a little more local contrast (iOS trackingFrame: a wide unsharp mask and more
     * contrast), so flat or foggy footage still has texture to hold on to. Only the tracker sees these.
     */
    fun boosted(g: GrayImage): GrayImage {
        // a cheap wide blur: the mean over blocks of 1/40 of the width, then unsharp by 0.9
        val r = maxOf(4, g.w / 80)
        val w = g.w; val h = g.h
        val tmp = FloatArray(w * h); val blur = FloatArray(w * h)
        for (y in 0 until h) {
            var s = 0f
            for (x in -r..r) s += g.at(x, y)
            for (x in 0 until w) { tmp[y * w + x] = s / (2 * r + 1); s += g.at(x + r + 1, y) - g.at(x - r, y) }
        }
        for (x in 0 until w) {
            var s = 0f
            for (y in -r..r) s += tmp[y.coerceIn(0, h - 1) * w + x]
            for (y in 0 until h) {
                blur[y * w + x] = s / (2 * r + 1)
                s += tmp[(y + r + 1).coerceIn(0, h - 1) * w + x] - tmp[(y - r).coerceIn(0, h - 1) * w + x]
            }
        }
        val out = FloatArray(w * h)
        for (i in 0 until w * h) {
            val v = g.px[i] + 0.9f * (g.px[i] - blur[i])
            out[i] = ((v - 128f) * 1.15f + 128f).coerceIn(0f, 255f)
        }
        return GrayImage(w, h, out)
    }
}
