// Ported from Bombocut/Editor/StackEdits.swift (iOS 1.4) analyzeStackStabilization / runStackTracking: Stabilize and
// Track on a whole Stack. Stored exactly like iOS (on the Stack, in its own time, in fractions of its picture, which
// is the canvas), so a Stack done on the iPhone moves the same here. iOS reads the Stack's composed picture; Android
// reads each shot's footage and carries it onto the canvas through the clip's fit and placement (each shot on its
// own: nothing is measured across a cut, the path goes on from where the shot before ended).
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.Analyzer
import cz.krechler.bombocut.engine.ClipPlacement
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipFollow
import cz.krechler.bombocut.model.ClipMap
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.FollowMode
import cz.krechler.bombocut.model.PathSample
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.StabMode
import cz.krechler.bombocut.model.Stabilization
import cz.krechler.bombocut.model.TrackSample
import cz.krechler.bombocut.model.Tracking
import kotlinx.coroutines.launch
import java.util.UUID

object StackMath {
    /** The Stack's clips with their timeline starts. */
    fun shots(p: Project, st: ClipStack): List<Pair<Clip, Double>> {
        val r = p.stackRange(st) ?: return emptyList()
        val starts = p.clipStarts
        return r.map { p.clips[it] to starts[it] }
    }

    /**
     * One shot's camera path (source time, source frame fractions) on the Stack's picture: Stack time, canvas
     * fractions (the fit and the clip's zoom scale the shift; turn and zoom stay), going on from `from`.
     */
    fun pathOnCanvas(c: Clip, start: Double, stackStart: Double, path: List<PathSample>, canvasAspect: Double, from: PathSample?): List<PathSample> {
        if (path.isEmpty()) return emptyList()
        val fit = ClipFollow.fit(c.aspect ?: (16.0 / 9), canvasAspect, c.fill)
        val k = c.look(c.inPoint).transform.scale
        val first = path.first()
        val ox = from?.x ?: 0.0; val oy = from?.y ?: 0.0; val oa = from?.a ?: 0.0; val oz = from?.z ?: 0.0
        return path.map { s ->
            PathSample(t = start - stackStart + c.retime.local(s.t),
                       x = ox + (s.x - first.x) * fit[0] * k, y = oy + (s.y - first.y) * fit[4] * k,
                       a = oa + s.a - first.a, z = oz + s.z - first.z)
        }
    }

    /** A spot of the canvas (0..1 from the top left) on the Stack's own picture, its placement at Stack time `local` undone. */
    fun canvasToStack(st: ClipStack, local: Double, fx: Double, fy: Double, w: Int, h: Int): Pair<Double, Double>? {
        val v = ClipPlacement.values(st.look(local).transform, w, h).map { it.toDouble() }.toDoubleArray()
        val inv = ClipMap.inverse(doubleArrayOf(v[0], v[1], v[2], v[3], v[4], v[5])) ?: return null
        val (x, y) = ClipMap.apply(inv, 2 * fx - 1, 1 - 2 * fy)
        return (x + 1) / 2 to (1 - y) / 2
    }

    /** A spot of the Stack's picture (0..1) at source time `s` of clip `c`: a box about 15 % of the canvas high on its upright source. */
    fun sourceBox(c: Clip, s: Double, fx: Double, fy: Double, canvasAspect: Double, side: Double = 0.075): List<Double>? {
        val inv = ClipMap.inverse(ClipMap.map(c, s, canvasAspect)) ?: return null
        val pts = listOf(-1.0 to -1.0, 1.0 to -1.0, 1.0 to 1.0, -1.0 to 1.0).map { (sx, sy) ->
            ClipMap.apply(inv, fx - 0.5 + sx * side / canvasAspect, fy - 0.5 + sy * side)
        }
        val x0 = pts.minOf { it.first }.coerceIn(0.0, 1.0); val x1 = pts.maxOf { it.first }.coerceIn(0.0, 1.0)
        val y0 = pts.minOf { it.second }.coerceIn(0.0, 1.0); val y1 = pts.maxOf { it.second }.coerceIn(0.0, 1.0)
        if (x1 - x0 < 0.005 || y1 - y0 < 0.005) return null
        return listOf(x0, y0, x1 - x0, y1 - y0)
    }

    /** Followed source boxes (source time, source fractions) as subject boxes on the Stack's picture in Stack time. */
    fun samplesOnCanvas(c: Clip, start: Double, stackStart: Double, samples: List<TrackSample>, canvasAspect: Double): List<TrackSample> =
        samples.map { s ->
            val m = ClipMap.map(c, s.t, canvasAspect)
            val (x, y) = ClipMap.apply(m, s.x, s.y)
            val (x1, y1) = ClipMap.apply(m, s.x - s.w / 2, s.y - s.h / 2)
            val (x2, y2) = ClipMap.apply(m, s.x + s.w / 2, s.y + s.h / 2)
            TrackSample(t = start - stackStart + c.retime.local(s.t), x = x + 0.5, y = y + 0.5,
                        w = kotlin.math.abs(x2 - x1), h = kotlin.math.abs(y2 - y1))
        }
}

/** Measures how the Stack's picture shakes, shot by shot (iOS analyzeStackStabilization). */
fun EditorModel.analyzeStackStabilization() {
    val st = selectedStack ?: return
    if (analysis != null || locked) return
    val (a, _) = project.stackTime(st) ?: return
    val id = st.id
    val shots = StackMath.shots(project, st).filter { !it.first.still }
    if (shots.isEmpty()) return
    val A = project.canvas.aspect
    analysis = EditorModel.Analysis("Analyzing shake", 0.0)
    analysisJob = editorScope.launch {
        try {
            val all = mutableListOf<PathSample>()
            for ((n, shot) in shots.withIndex()) {
                val (c, start) = shot
                val path = Analyzer.cameraPath(Paths.mediaFile(c.mediaFile), c.inPoint, c.outPoint) { f ->
                    editorScope.launch { analysis = analysis?.copy(progress = (n + f) / shots.size) }
                }
                all += StackMath.pathOnCanvas(c, start, a, path, A, all.lastOrNull())
            }
            val k = project.stacks.indexOfFirst { it.id == id }
            if (k < 0) return@launch
            val old = project.stacks[k].stabilization
            val s = Stabilization(strength = old?.strength ?: 0.6, path = all.sortedBy { it.t }, mode = old?.mode ?: StabMode.smooth, maxZoom = old?.maxZoom ?: 0.15)
            mutate { p -> p.copy(stacks = p.stacks.map { if (it.id == id) it.copy(stabilization = s) else it }) }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "stack stabilization failed", e)
            note = e.message ?: loc("Could not read the clip.")
        } finally {
            analysis = null
            analysisJob = null
        }
    }
}

/** Track on the picked Stack: the next tap on the preview picks the subject (iOS openTrack for a Stack). */
fun EditorModel.startStackTrackPick(): Boolean {
    val st = selectedStack ?: return false
    if (stackLocal == null) project.stackTime(st)?.let { currentTime = it.first + 0.001 }
    stackTrackPick = st.id
    return true
}

/**
 * The tap while picking: the subject is followed through the shot under the playhead, then into the shots after and
 * before it, picked up again at each cut where it was last seen (iOS looks for it again after each cut).
 */
fun EditorModel.runStackTracking(fx: Double, fy: Double, rect: List<Double>? = null) {
    val id = stackTrackPick ?: return
    stackTrackPick = null
    if (analysis != null || locked) return
    val st = project.stacks.firstOrNull { it.id == id } ?: return
    val (a, _) = project.stackTime(st) ?: return
    val A = project.canvas.aspect
    val (w, h) = project.canvas.size(720)
    val local = (currentTime - a).coerceAtLeast(0.0)
    val (sx, sy) = StackMath.canvasToStack(st, local, fx, fy, w, h) ?: return
    // a dragged box: its size on the Stack's picture (half its height, the box StackMath.sourceBox draws around the spot)
    val side = rect?.takeIf { it[2] - it[0] > 0.02 && it[3] - it[1] > 0.02 }?.let { r ->
        val a0 = StackMath.canvasToStack(st, local, r[0], r[1], w, h); val a1 = StackMath.canvasToStack(st, local, r[2], r[3], w, h)
        if (a0 != null && a1 != null) maxOf(kotlin.math.abs(a1.first - a0.first) * A, kotlin.math.abs(a1.second - a0.second)) / 2 else null
    } ?: 0.075
    val shots = StackMath.shots(project, st)
    val here = shots.indexOfLast { it.second <= currentTime + 1e-6 }.coerceAtLeast(0)
    val old = st.tracking
    analysis = EditorModel.Analysis("Tracking", 0.0)
    analysisJob = editorScope.launch {
        try {
            val out = mutableListOf<TrackSample>()
            // forward from the picked moment, then backward; each shot starts where the subject was last
            val order = (here until shots.size).map { it to true } + (here - 1 downTo 0).map { it to false }
            var fwdAt = sx to sy
            var backAt = sx to sy
            for ((n, step) in order.withIndex()) {
                val (k, forward) = step
                val (c, start) = shots[k]
                if (c.still) continue
                val anchor = when {
                    k == here -> c.retime.source((currentTime - start).coerceIn(0.0, c.duration))
                    forward -> c.inPoint
                    else -> maxOf(c.inPoint, c.outPoint - 1.0 / 30)
                }
                val at = if (forward) fwdAt else backAt
                val box = StackMath.sourceBox(c, anchor, at.first, at.second, A, side) ?: continue
                // a shot the subject can't be followed in is left out (the follow holds there)
                val pins = try {
                    Analyzer.pin(Paths.mediaFile(c.mediaFile), c.inPoint, c.outPoint, anchor, box) { f ->
                        editorScope.launch { analysis = analysis?.copy(progress = (n + f) / order.size) }
                    }
                } catch (e: kotlinx.coroutines.CancellationException) { throw e } catch (e: Exception) { null } ?: continue
                val s = StackMath.samplesOnCanvas(c, start, a, ClipFollow.samples(pins, box[2], box[3]).sortedBy { it.t }, A)
                if (s.isEmpty()) continue
                out += s
                if (k == here) { fwdAt = s.last().x to s.last().y; backAt = s.first().x to s.first().y }
                else if (forward) fwdAt = s.last().x to s.last().y else backAt = s.first().x to s.first().y
            }
            if (out.size < 2) { note = loc("Could not follow the subject."); return@launch }
            val tr = Tracking(out.sortedBy { it.t }, mode = old?.mode?.takeIf { it != FollowMode.off } ?: FollowMode.center,
                              smooth = old?.smooth ?: 0.5, anchor = local, noBorders = old?.noBorders)
            mutate { p -> p.copy(stacks = p.stacks.map { if (it.id == id) it.copy(tracking = tr) else it }) }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "stack tracking failed", e)
            note = loc("Could not follow the subject.")
        } finally {
            analysis = null
            analysisJob = null
        }
    }
}

/** The picked Stack, by id (for changes after an analysis). */
internal fun EditorModel.stackById(id: UUID): ClipStack? = project.stacks.firstOrNull { it.id == id }
