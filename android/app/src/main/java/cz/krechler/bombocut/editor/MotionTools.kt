// Ported from Bombocut/Editor/EditorModel.swift (setAutoZoom, editAutoZoom, analyzeStabilization,
// removeStabilization, startTrackPick, runTracking, setFollow, setNoBorders, setRetainSize, onRetainFrame,
// removeTracking, sourceToCanvas) and StackEdits.swift (editStabilization, editTracking): AutoZoom, Stabilize and
// Track for the selected main-track clip. Each edit is one undo step. Stacks: later (they come with the Stacks).
// Android: the subject is followed as a textured patch (engine/Analyzer.kt), not by Apple Vision, and tracking
// runs in one go (no stop where the subject is lost to fix the box).
package cz.krechler.bombocut.editor

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.Analyzer
import cz.krechler.bombocut.model.Affine
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipPlacement
import cz.krechler.bombocut.model.FollowMode
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Pt
import cz.krechler.bombocut.model.Stabilization
import cz.krechler.bombocut.model.Tracking
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import java.util.UUID
import kotlin.math.abs

/** What the motion tools remember while the editor is open. */
class MotionUi {
    /** A running analysis (shake or tracking): its title and how far it got, 0...1. */
    data class Analysis(val title: String, val progress: Double)
    var analysis by mutableStateOf<Analysis?>(null)
    var note by mutableStateOf<String?>(null)
    internal var job: Job? = null
    internal val scope = MainScope()
    /** AutoZoom panel: setting the last frame's framing (else the first's). */
    var autoZoomEditsEnd by mutableStateOf(false)
    /** Picking the subject to track on the preview. */
    var picking by mutableStateOf(false)
    /** The box drawn while picking, as fractions of the preview canvas (x, y, w, h), or null. */
    var pickRect by mutableStateOf<List<Double>?>(null)
}

private val motionUis = java.util.WeakHashMap<EditorModel, MotionUi>()
val EditorModel.motionUi: MotionUi get() = synchronized(motionUis) { motionUis.getOrPut(this) { MotionUi() } }

/** One undo step on clip i. */
private fun EditorModel.changeClip(i: Int, change: (Clip) -> Clip) {
    if (i !in project.clips.indices) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = change(it[i]) }) }
}

private fun EditorModel.changeClip(id: UUID, change: (Clip) -> Clip) {
    val i = project.clips.indexOfFirst { it.id == id }
    if (i >= 0) changeClip(i, change)
}

// MARK: AutoZoom

fun EditorModel.setAutoZoom(z: AutoZoom?) {
    val i = selectedIndex ?: return
    if (project.clips[i].autoZoom == z) return
    changeClip(i) { it.copy(autoZoom = z) }
}

/** Changes the framing being set (the first frame's or the last's). */
fun EditorModel.editAutoZoomFraming(change: (AutoZoom.Framing) -> AutoZoom.Framing) {
    val i = selectedIndex ?: return
    val z = project.clips[i].autoZoom ?: return
    setAutoZoom(if (motionUi.autoZoomEditsEnd) z.copy(end = change(z.end)) else z.copy(start = change(z.start)))
}

/** Start or End: the playhead goes to that frame of the clip, so the preview shows that framing. */
fun EditorModel.selectAutoZoomFraming(end: Boolean, scrub: (Double) -> Unit) {
    motionUi.autoZoomEditsEnd = end
    val i = selectedIndex ?: return
    val start = project.clipStarts[i]
    val d = project.clips[i].duration
    scrub(if (end) maxOf(start, start + d - 1.0 / 30) else start + minOf(0.01, d / 2))
}

/** Zoom in: the last frame is the closer one. The other way swaps the two framings (iOS setDirection). */
fun EditorModel.setAutoZoomDirection(zoomIn: Boolean) {
    val i = selectedIndex ?: return
    val z = project.clips[i].autoZoom ?: return
    if ((z.end.zoom >= z.start.zoom) == zoomIn) return
    var n = z.copy(start = z.end, end = z.start)
    if (abs(n.end.zoom - n.start.zoom) < 0.01) {
        n = if (zoomIn) n.copy(end = n.end.copy(zoom = minOf(4.0, n.start.zoom * 1.2)))
        else n.copy(start = n.start.copy(zoom = minOf(4.0, n.end.zoom * 1.2)))
    }
    setAutoZoom(n)
}

// MARK: Stabilize

val EditorModel.editedStabilization: Stabilization? get() = selectedIndex?.let { project.clips[it].stabilization }

fun EditorModel.editStabilization(change: (Stabilization) -> Stabilization) {
    val i = selectedIndex ?: return
    val st = project.clips[i].stabilization ?: return
    val n = change(st)
    if (n != st) changeClip(i) { it.copy(stabilization = n) }
}

fun EditorModel.removeStabilization() {
    val i = selectedIndex ?: return
    changeClip(i) { it.copy(stabilization = null) }
}

fun EditorModel.cancelAnalysis() {
    motionUi.job?.cancel()
    motionUi.job = null
    motionUi.analysis = null
}

/** Measures how the camera shakes in the clip (its used part), then smooths it (iOS analyzeStabilization). */
fun EditorModel.analyzeStabilization() {
    val i = selectedIndex ?: return
    val ui = motionUi
    if (ui.analysis != null || locked) return
    val c = project.clips[i]
    val strength = c.stabilization?.strength ?: 0.6
    ui.note = null
    ui.analysis = MotionUi.Analysis(loc("Analyzing shake"), 0.0)
    android.util.Log.i("Bombocut", "stabilize: analyzing ${c.mediaFile} ${c.inPoint}...${c.outPoint}")
    ui.job = ui.scope.launch {
        try {
            val path = Analyzer.cameraPath(Paths.mediaFile(c.mediaFile), c.inPoint, c.outPoint) { f ->
                ui.scope.launch { ui.analysis = ui.analysis?.copy(progress = f) }
            }
            android.util.Log.i("Bombocut", "stabilize: ${path.size} samples, last ${path.lastOrNull()}")
            if (path.size > 2) changeClip(c.id) { it.copy(stabilization = Stabilization(strength = strength, path = path)) }
            else ui.note = loc("Could not follow that point.")
        } catch (e: kotlinx.coroutines.CancellationException) {
            // cancelled
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "stabilization failed", e)
            ui.note = e.message ?: e.toString()
        } finally {
            ui.analysis = null
            ui.job = null
        }
    }
}

// MARK: Track

val EditorModel.editedTracking: Tracking? get() = selectedIndex?.let { project.clips[it].tracking }

fun EditorModel.editTracking(change: (Tracking) -> Tracking) {
    val i = selectedIndex ?: return
    val tr = project.clips[i].tracking ?: return
    val n = change(tr)
    if (n != tr) changeClip(i) { it.copy(tracking = n) }
}

fun EditorModel.setFollow(m: FollowMode) = editTracking { it.copy(mode = m) }

fun EditorModel.setNoBorders(on: Boolean) = editTracking { it.copy(noBorders = on, retain = null) }

/** Retain size: the subject keeps the size it has on the frame under the playhead. */
fun EditorModel.setRetainSize() {
    val i = selectedIndex ?: return
    val s = sourceTime(i)
    editTracking { it.copy(retain = s) }
}

/** The playhead is on the frame whose subject size Retain size keeps. */
val EditorModel.onRetainFrame: Boolean
    get() {
        val i = selectedIndex ?: return false
        val r = project.clips[i].tracking?.retain ?: return false
        if (!playheadInSelected) return false
        val local = project.clips[i].retime.local(r)
        return abs(currentTime - project.clipStarts[i] - local) < 0.5 / 30 + 1e-3
    }

fun EditorModel.removeTracking() {
    val i = selectedIndex ?: return
    changeClip(i) { it.copy(tracking = null) }
}

/** Enter "mark the subject" on the preview (the playhead in the clip). */
fun EditorModel.startTrackPick(scrub: (Double) -> Unit) {
    if (selectedIndex == null) return
    playheadIntoSelected(scrub)
    motionUi.pickRect = null
    motionUi.picking = true
}

fun EditorModel.cancelTrackPick() {
    motionUi.picking = false
    motionUi.pickRect = null
}

/**
 * Normalized source coordinates (top-left origin) of clip i -> canvas pixels `cw` x `ch` at the playhead, exactly
 * as the compositor draws the frame (placement, AutoZoom, stabilization, tracking). iOS sourceToCanvas.
 */
fun EditorModel.sourceToCanvas(i: Int, cw: Double, ch: Double): Affine {
    val c = project.clips[i]
    val local = clipLocal(i)
    val pose = ClipPlacement.at(c, local)
    val a = c.aspect ?: project.canvas.aspect
    val w = 1000 * a; val h = 1000.0
    val crop = c.crop
    val placed = ClipPlacement.sourceToCanvas(w, h, c.fill, ClipPlacement.zoomed(c, pose.transform, local),
                                              crop?.flipX == true, crop?.flipY == true, c.desqueeze ?: 1.0, cw, ch)
    val (stab, m) = ClipPlacement.motion(ClipPlacement.curves(c), pose.source, w, h, placed, cw, ch)
    return Affine.scale(w, h).then(stab ?: Affine.identity).then(m)
}

/** A canvas box (fractions x, y, w, h) as a normalized source box, clamped to the frame, or null when it misses. */
fun EditorModel.canvasToSource(r: List<Double>, i: Int): DoubleArray? {
    val (cw, ch) = project.canvas.size(1000).let { it.first.toDouble() to it.second.toDouble() }
    val inv = sourceToCanvas(i, cw, ch).inverted()
    val pts = listOf(Pt(r[0], r[1]), Pt(r[0] + r[2], r[1]), Pt(r[0], r[1] + r[3]), Pt(r[0] + r[2], r[1] + r[3]))
        .map { inv.apply(Pt(it.x * cw, it.y * ch)) }
    val x0 = pts.minOf { it.x }.coerceIn(0.0, 1.0); val x1 = pts.maxOf { it.x }.coerceIn(0.0, 1.0)
    val y0 = pts.minOf { it.y }.coerceIn(0.0, 1.0); val y1 = pts.maxOf { it.y }.coerceIn(0.0, 1.0)
    if (x1 - x0 < 0.01 || y1 - y0 < 0.01) return null
    return doubleArrayOf(x0, y0, x1 - x0, y1 - y0)
}

/** Track with the box as it is now: forward and backward from the playhead (iOS runTracking). */
fun EditorModel.trackPicked() {
    val ui = motionUi
    val i = selectedIndex ?: return
    val r = ui.pickRect ?: return
    val box = canvasToSource(r, i) ?: return
    if (ui.analysis != null || locked) return
    ui.picking = false
    ui.pickRect = null
    val c = project.clips[i]
    val anchor = sourceTime(i)
    val old = c.tracking
    ui.note = null
    ui.analysis = MotionUi.Analysis(loc("Tracking"), 0.0)
    ui.job = ui.scope.launch {
        try {
            val samples = Analyzer.track(Paths.mediaFile(c.mediaFile), c.inPoint, c.outPoint, anchor, box) { f ->
                ui.scope.launch { ui.analysis = ui.analysis?.copy(progress = f) }
            }
            android.util.Log.i("Bombocut", "tracking: ${samples.size} samples, first ${samples.firstOrNull()}, last ${samples.lastOrNull()}")
            if (samples.size > 1) changeClip(c.id) {
                it.copy(tracking = Tracking(samples, mode = old?.mode?.takeIf { m -> m != FollowMode.off } ?: FollowMode.center,
                                            smooth = old?.smooth ?: 0.5, anchor = anchor))
            } else ui.note = loc("Could not follow that point.")
        } catch (e: kotlinx.coroutines.CancellationException) {
            // cancelled
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "tracking failed", e)
            ui.note = loc("Could not follow that point.")
        } finally {
            ui.analysis = null
            ui.job = null
        }
    }
}
