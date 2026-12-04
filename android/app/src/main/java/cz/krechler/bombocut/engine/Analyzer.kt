// Ported from Bombocut/Engine/Analyzer.swift (iOS v1.4): cameraPath (stabilization) and pin (Track: an overlay stuck
// to a point of the footage). Frames from FrameReader (480 px, 30 a second for the camera path; 640 px for a pin),
// the math from model/CameraMotion.kt. Runs on a background thread, cancels with its coroutine.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.CameraPathBuilder
import cz.krechler.bombocut.model.GrayImage
import cz.krechler.bombocut.model.PatchFollower
import cz.krechler.bombocut.model.PathSample
import cz.krechler.bombocut.model.PinSample
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.File
import kotlin.coroutines.coroutineContext

object Analyzer {
    /** Cumulative camera path: how each frame must shift, turn and zoom to line up with the first one. */
    suspend fun cameraPath(file: File, t0: Double, t1: Double, progress: (Double) -> Unit): List<PathSample> = withContext(Dispatchers.Default) {
        val b = CameraPathBuilder()
        FrameReader.read(file, t0, t1, 480, 30.0) { t, g ->
            b.add(t, g)
            progress(minOf(1.0, (t - t0) / maxOf(t1 - t0, 0.01)))
        }
        if (b.samples.size < 3) throw IllegalStateException("Could not read the clip.")
        b.samples.toList()
    }

    /** Follows the patch in `box` ([x, y, w, h], normalized, top-left origin, picked at source time `anchor`): where
     *  its middle goes, how it turns and how it grows, forward to t1 and backward to t0. */
    suspend fun pin(file: File, t0: Double, t1: Double, anchor: Double, box: List<Double>,
                    progress: (Double) -> Unit): List<PinSample> = withContext(Dispatchers.Default) {
        val total = maxOf(t1 - t0, 0.01)
        val fwdLen = maxOf(t1 - anchor, 0.0)
        val maxSide = 640
        // forward (its first frame is the picked one)
        val forward = mutableListOf<PinSample>()
        var follower: PatchFollower? = null
        FrameReader.read(file, anchor, maxOf(t1, anchor + 0.05), maxSide, 30.0) { t, g ->
            val f = follower ?: PatchFollower(box, g.w.toDouble(), g.h.toDouble()).also { follower = it }
            if (forward.isNotEmpty() && t > t1 + 1e-3) return@read
            f.step(g)
            forward += f.sample(t)
            progress(minOf(1.0, (t - anchor) / total))
        }
        // backward, one short chunk at a time (frames are read forward, followed in reverse), from the picked frame
        val backward = mutableListOf<PinSample>()
        if (anchor - t0 > 0.02) {
            var back: PatchFollower? = null
            var chunkEnd = anchor
            var first = true
            while (chunkEnd - t0 > 0.01) {
                coroutineContext.ensureActive()
                val chunkStart = maxOf(t0, chunkEnd - 1.0)
                val frames = mutableListOf<Pair<Double, GrayImage>>()
                var seed: GrayImage? = null
                val ce = chunkEnd
                FrameReader.read(file, chunkStart, chunkEnd + (if (first) 0.05 else 0.0), maxSide, 30.0) { t, g ->
                    if (t < ce - 1e-3) frames += t to g else if (first && seed == null) seed = g
                }
                if (first) {
                    first = false
                    val s = seed ?: frames.lastOrNull()?.second ?: break
                    back = PatchFollower(box, s.w.toDouble(), s.h.toDouble()).also { it.step(s) }
                }
                val b = back ?: break
                for ((t, g) in frames.asReversed()) {
                    coroutineContext.ensureActive()
                    b.step(g)
                    backward += b.sample(t)
                }
                progress(minOf(1.0, (fwdLen + anchor - chunkStart) / total))
                chunkEnd = chunkStart
            }
        }
        progress(1.0)
        val all = (backward + forward).sortedBy { it.t }
        if (all.size <= 1) throw IllegalStateException("Could not follow that point.")
        all
    }
}
