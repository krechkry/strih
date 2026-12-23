// Ported from Bombocut/Editor/CensorEdits.swift, FXSheet.swift censorControls and Preview.swift censorFrame (iOS 1.5 09,
// 11 and 1.5.2 28): Censor Blur (Squares or Blur over the whole picture, a rectangle, an ellipse, faces, people, the
// eyes) and Censor Bar (a bar over the eyes) on a clip, a picture or video layer and an adjustment layer. The analyses
// run in the phone (CensorAnalysis) and are kept with the effect like on iOS; an adjustment layer finds faces and eyes
// in the finished frame as it plays, nothing to analyse ahead.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CenterFocusStrong
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.CensorAnalysis
import cz.krechler.bombocut.model.CensorArea
import cz.krechler.bombocut.model.CensorBox
import cz.krechler.bombocut.model.CensorFX
import cz.krechler.bombocut.model.CensorStyle
import cz.krechler.bombocut.model.CensorTrackState
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.ClipMap
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.NRect
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.launch
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

/** Which censor's settings are open (its areas are drawn on the preview while they are). */
object CensorView { var editing by mutableStateOf<FXKind?>(null) }

/** The footage under the effect and what of it plays. */
data class CensorFootage(val file: String, val t0: Double, val t1: Double)

/** The clip's or video layer's footage; null for a picture, a text, a still, a Stack (its clips take the Censor) and an
 *  adjustment layer: nothing to follow there. */
val EditorModel.censorFootage: CensorFootage?
    get() {
        selectedOverlay?.let { o ->
            val v = o.kind as? OverlayKind.Video ?: return null
            return CensorFootage(v.file, v.inPoint, minOf(v.sourceDuration, if (o.curveRetime != null) o.sourceTime(o.end) else v.inPoint + o.duration * o.speed))
        }
        if (selectedStack != null) return null
        val c = selectedIndex?.let { project.clips[it] } ?: return null
        return if (c.still) null else CensorFootage(c.mediaFile, c.inPoint, c.outPoint)
    }

/** The file whose areas are drawn (also a picture layer's, where nothing is followed). */
val EditorModel.censorFile: String? get() = if (selectedOverlay != null) selectedOverlay?.kind?.mediaFile else selectedIndex?.let { project.clips[it].mediaFile }

/** Source time under the playhead for the effect's clip or layer. */
val EditorModel.censorSourceNow: Double
    get() = selectedOverlay?.sourceTime(currentTime) ?: selectedIndex?.let { i ->
        val c = project.clips[i]
        c.retime.source((currentTime - project.clipStarts[i]).coerceIn(0.0, c.duration))
    } ?: 0.0

private fun EditorModel.censor(kind: FXKind): CensorFX? = editedFXs.firstOrNull { it.kind == kind }?.censorSettings

/** One undo step (or a change under the finger inside `tryLive`), remembered for next time. */
fun EditorModel.setCensor(kind: FXKind, change: (CensorFX) -> CensorFX) {
    val fx = editedFXs.firstOrNull { it.kind == kind } ?: return
    setFX(fx.copy(censor = change(fx.censorSettings)))
}

fun EditorModel.censorAreaState(kind: FXKind) = state(kind) { c, f -> c.areaState(f.file, f.t0, f.t1) }
fun EditorModel.censorFaceState(kind: FXKind) = state(kind) { c, f -> c.faceState(f.file, f.t0, f.t1) }
fun EditorModel.censorEyeState(kind: FXKind) = state(kind) { c, f -> c.eyeState(f.file, f.t0, f.t1) }
private fun EditorModel.state(kind: FXKind, of: (CensorFX, CensorFootage) -> CensorTrackState): CensorTrackState {
    val c = censor(kind) ?: return CensorTrackState.none
    return of(c, censorFootage ?: return CensorTrackState.none)
}

/** Whole picture, a rectangle or an ellipse. Whole picture turns faces, people and eyes off (they would be covered
 *  anyway); the other areas keep them. A fresh area starts where the playhead is (following starts from there). */
fun EditorModel.setCensorArea(a: CensorArea) {
    val now = censorSourceNow
    setCensor(FXKind.censor) { c0 ->
        var c = c0.copy(area = a, anchor = if (a.drawn && !c0.area.drawn) now else c0.anchor)
        if (a == CensorArea.whole) c = c.copy(faces = false, people = false, eyes = false, eyeBlur = false)
        if (a.drawn) c else c.copy(track = false, target = null, boxAt = null)
    }
}

/** Something found is on or off: with the whole picture covered only it stays, with nothing left the whole picture. */
private fun CensorFX.settled(on: Boolean): CensorFX =
    if (on && area == CensorArea.whole) copy(area = CensorArea.none) else if (!on && coversNothing) copy(area = CensorArea.whole) else this

/** On an adjustment layer they are found in the finished frame as it plays; on footage right away when not found yet. */
fun EditorModel.setCensorFaces(on: Boolean) {
    setCensor(FXKind.censor) { it.copy(faces = on).settled(on) }
    if (on && censorFaceState(FXKind.censor) != CensorTrackState.ready) analyzeCensorFaces(FXKind.censor)
}

fun EditorModel.setCensorPeople(on: Boolean) = setCensor(FXKind.censor) { it.copy(people = on).settled(on) }

fun EditorModel.setCensorEyeBlur(on: Boolean) {
    setCensor(FXKind.censor) { it.copy(eyeBlur = on).settled(on) }
    if (on && censorEyeState(FXKind.censor) != CensorTrackState.ready) analyzeCensorEyes(FXKind.censor)
}

/** The bar over the eyes inside Censor Blur (only projects from the first 1.5 builds still have it). */
fun EditorModel.setCensorEyes(on: Boolean) {
    setCensor(FXKind.censor) { it.copy(eyes = on).settled(on) }
    if (on && censorEyeState(FXKind.censor) != CensorTrackState.ready) analyzeCensorEyes(FXKind.censor)
}

/** Following the drawn area on or off (on: follows it right away when it isn't yet). */
fun EditorModel.setCensorTrack(on: Boolean) {
    setCensor(FXKind.censor) { it.copy(track = on) }
    if (on && censorAreaState(FXKind.censor) != CensorTrackState.ready) analyzeCensorArea()
}

/** Pick what to follow (iOS 1.5 11). On: a second box appears where the area is now, to put on the thing to follow.
 *  Off: the area follows what is under it again. */
fun EditorModel.setCensorTarget(on: Boolean) {
    val now = censorSourceNow; val file = censorFile
    setCensor(FXKind.censor) { c ->
        val here = CensorBox.of(c.areaBox(now, file)).tidy
        if (on) c.copy(target = here, box = here, anchor = now, boxAt = now) else c.copy(box = here, target = null, boxAt = null, anchor = now)
    }
}

/** The drawn area moved or sized on the preview. When it follows itself, following starts from here (again); with a
 *  target of its own it is only placed here (the target's path stays). */
fun EditorModel.moveCensorBox(r: NRect) {
    val now = censorSourceNow
    setCensor(FXKind.censor) { c -> c.copy(box = CensorBox.of(r).tidy, anchor = if (c.target == null) now else c.anchor, boxAt = if (c.target == null) c.boxAt else now) }
}

/** The target moved or sized on the preview: following starts from here (again). */
fun EditorModel.moveCensorTarget(r: NRect) {
    val now = censorSourceNow
    setCensor(FXKind.censor) { c -> if (c.target == null) c else c.copy(target = CensorBox.of(r).tidy, anchor = now) }
}

/** Follows the drawn area (or the picked target) through the footage: the area moves, the picture stays. */
fun EditorModel.analyzeCensorArea() {
    val c = censor(FXKind.censor)?.takeIf { it.area.drawn } ?: return
    analyzeCensor(FXKind.censor, "Following the area") { src, progress ->
        val track = CensorAnalysis.area(src.file, src.t0, src.t1, c.anchor, c.followed, progress);
        { it.copy(areaTrack = track) }
    }
}

/** The faces and eyes of the footage, looked for in the background (the panel stays alive, Cancel works). */
private suspend fun facesAndEyes(src: CensorFootage, progress: (Double) -> Unit) =
    kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
        CensorAnalysis.facesAndEyes(checkNotNull(cz.krechler.bombocut.engine.SubjectMasks.appContext), src.file, src.t0, src.t1, progress = progress)
    }

/** Finds every face in the footage and follows each of them (the eyes come along, the face finder knows both). */
fun EditorModel.analyzeCensorFaces(kind: FXKind) = analyzeCensor(kind, "Finding faces") { src, progress ->
    val (faces, eyes) = facesAndEyes(src, progress)
    if (faces.faces.isEmpty()) toast(loc("No faces found in this clip"));
    { it.copy(faceTrack = faces, eyeTrack = eyes) }
}

/** Finds every pair of eyes in the footage. */
fun EditorModel.analyzeCensorEyes(kind: FXKind) = analyzeCensor(kind, "Finding eyes") { src, progress ->
    val (faces, eyes) = facesAndEyes(src, progress)
    if (eyes.eyes.isEmpty()) toast(loc("No eyes found in this clip"));
    { it.copy(faceTrack = faces, eyeTrack = eyes) }
}

/** Runs one analysis of the picked clip's or layer's footage and keeps it on the `kind` effect it was made for (found
 *  again by its id: the timeline may change meanwhile). */
private fun EditorModel.analyzeCensor(kind: FXKind, title: String, run: suspend (CensorFootage, (Double) -> Unit) -> ((CensorFX) -> CensorFX)) {
    val src = censorFootage ?: return
    if (analysis != null || locked || censor(kind) == null) return
    val clip = if (selectedOverlay == null) selectedClipID else null; val layer = selectedOverlayID
    pauseAsk += 1
    analysis = EditorModel.Analysis(title, 0.0)
    analysisJob = editorScope.launch {
        try {
            val change = run(src) { f -> editorScope.launch { analysis = analysis?.copy(progress = f) } }
            val p = project.withCensor(clip, layer, kind, change)
            if (p != project) mutate { p }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "censor analysis failed", e)
            note = e.message ?: loc("Could not read the clip.")
        } finally {
            analysis = null
            analysisJob = null
        }
    }
}

/** The project with `change` on the `kind` censor of the clip or layer with this id (gone meanwhile: the same project). */
fun Project.withCensor(clip: java.util.UUID?, layer: java.util.UUID?, kind: FXKind, change: (CensorFX) -> CensorFX): Project {
    fun on(all: List<ClipFX>) = all.map { if (it.kind == kind) it.copy(censor = change(it.censorSettings)) else it }
    return copy(clips = clips.map { if (it.id == clip) it.withFXs(on(it.fxs)) else it }, overlays = overlays.map { if (it.id == layer) it.withFXs(on(it.fxs)) else it })
}

// MARK: Panel

@Composable
fun CensorSettings(model: EditorModel, fx: ClipFX) {
    val kind = fx.kind
    val c = fx.censorSettings
    val moving = model.censorFootage != null
    DisposableEffect(kind) { CensorView.editing = kind; onDispose { CensorView.editing = null } }
    if (kind == FXKind.censorBar) {
        // the eyes are looked for as soon as its settings open (nothing to draw first)
        LaunchedEffect(Unit) { if (moving && model.censorEyeState(kind) == CensorTrackState.none) model.analyzeCensorEyes(kind) }
        when {
            // an adjustment layer (iOS 1.5.2 28): the eyes are found in the picture under it as it plays
            model.fxOnAdjustment -> {
                FXNote("A bar over the eyes of every person, cat and dog in the picture under the layer, found frame by frame")
                BarSettings(model, kind, c)
            }
            moving -> {
                FXNote("A bar over the eyes of every person, cat and dog, as they move")
                AnalysisRow(model.censorEyeState(kind), "Find eyes again") { model.analyzeCensorEyes(kind) }
                BarSettings(model, kind, c)
            }
            else -> FXNote("The bar needs a video: it finds the eyes as they move.")
        }
        return
    }
    FXChoices("Look", CensorStyle.entries, c.style, { it.title }) { st -> model.setCensor(kind) { it.copy(style = st) } }
    FXSlider(if (c.style == CensorStyle.pixels) "Block size" else "Blur strength", c.blockSize) { v -> model.setCensor(kind) { it.copy(blockSize = v) } }
    FXChoices("Area", listOf(CensorArea.whole, CensorArea.rect, CensorArea.ellipse), c.area, { it.title }) { model.setCensorArea(it) }
    if (c.area.drawn) {
        FXNote("Move and resize the area on the picture.")
        if (moving) {
            OnOffRow("Follow the area", "The area moves with what is under it, the picture stays still", c.track) { model.setCensorTrack(it) }
            if (c.track) {
                OnOffRow("Pick what to follow", "A second box: put it on the thing to follow, the area keeps its own place", c.target != null) { model.setCensorTarget(it) }
                OnOffRow("Grow and shrink with it", "Off: the area keeps its size and only moves", c.scale) { on -> model.setCensor(kind) { it.copy(scale = on) } }
                AnalysisRow(model.censorAreaState(kind), "Follow again") { model.analyzeCensorArea() }
            }
        }
    }
    if (c.area.drawn || c.faces || c.people || c.eyeBlur) FXSlider("Soft edge", c.feather) { v -> model.setCensor(kind) { it.copy(feather = v) } }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FXLabel("Quick")
        val live = model.fxOnAdjustment
        if (live) OnOffRow("Censor faces", "Finds the faces in the picture under the layer, frame by frame", c.faces) { model.setCensorFaces(it) }
        else if (moving) {
            OnOffRow("Censor faces", "Finds every face in the clip and covers each one as it moves", c.faces) { model.setCensorFaces(it) }
            if (c.faces) AnalysisRow(model.censorFaceState(kind), "Find faces again") { model.analyzeCensorFaces(kind) }
        }
        OnOffRow("Censor people", "Covers whole people, frame by frame", c.people) { model.setCensorPeople(it) }
        if (live || moving) OnOffRow("Blur only the eyes", "Squares or blur over the eyes of every person, cat and dog", c.eyeBlur) { model.setCensorEyeBlur(it) }
        if (moving) {
            if (c.eyeBlur) AnalysisRow(model.censorEyeState(kind), "Find eyes again") { model.analyzeCensorEyes(kind) }
            // a project from the first 1.5 test build may still have the bar here: it can be turned off (the bar itself is
            // the Censor Bar effect now)
            if (c.eyes) {
                OnOffRow("Bar over the eyes", "A bar over the eyes of every person, cat and dog, as they move", true) { model.setCensorEyes(it) }
                if (!c.eyeBlur) AnalysisRow(model.censorEyeState(kind), "Find eyes again") { model.analyzeCensorEyes(kind) }
                BarSettings(model, kind, c)
            }
        }
    }
}

@Composable
private fun BarSettings(model: EditorModel, kind: FXKind, c: CensorFX) {
    FXSlider("Bar thickness", c.barThickness) { v -> model.setCensor(kind) { it.copy(barThickness = v) } }
    FXSlider("Bar width", c.barWidth) { v -> model.setCensor(kind) { it.copy(barWidth = v) } }
    FXColor("Bar color", c.barColor) { col -> model.setCensor(kind) { it.copy(barColor = col) } }
}

/** A note and a button while an analysis doesn't cover what plays (not made yet, trimmed longer, other footage, the area
 *  drawn again). */
@Composable
private fun AnalysisRow(state: CensorTrackState, again: String, run: () -> Unit) {
    if (state == CensorTrackState.ready) return
    val none = state == CensorTrackState.none
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        FXNote(if (none) "Not analyzed yet." else "The clip or the area changed since the last analysis.")
        FXButton(if (none) "Analyze" else again, Icons.Filled.CenterFocusStrong, tap = run)
    }
}

// MARK: Preview

/** The upright picture under the effect (0..1 across and down) onto the canvas from its middle: a clip's or a layer's
 *  placement at the playhead, the frame itself for an adjustment layer. null: nothing to draw now. */
private val EditorModel.censorMap: DoubleArray?
    get() = if (fxOnAdjustment) doubleArrayOf(1.0, 0.0, -0.5, 0.0, 1.0, -0.5) else if (selectedStack != null) null else cropMap

/**
 * Censor Blur's areas on the preview while its settings are open (iOS censorFrame): the drawn area where it is at the
 * playhead, drag inside to move it, a corner to size it. With a target of its own the target is a second, dashed white
 * box: put it on what to follow. The faces it covers are outlined, nothing to drag there.
 */
@Composable
fun CensorBoxEditor(model: EditorModel) {
    val map = model.censorMap ?: return
    val shown = (if (model.selectedOverlayID != null) model.shown.overlays.firstOrNull { it.id == model.selectedOverlayID }?.fxs
                 else model.shown.clips.firstOrNull { it.id == model.selectedClipID }?.fxs)?.firstOrNull { it.kind == FXKind.censor }?.censorSettings ?: return
    val s = model.censorSourceNow; val file = model.censorFile
    val area = if (shown.area.drawn) shown.areaBox(s, file) else null
    val target = if (area != null) shown.targetBox(s, file) else null
    val now by rememberUpdatedState(Triple(map, area, target))
    val text = rememberTextMeasurer()
    /** What the finger holds: the target or the area, one of its corners (null: all of it) and the box as it was. */
    class Grab(val target: Boolean, val corner: Int?, val box: NRect)
    fun corners(m: DoubleArray, b: NRect, w: Float, h: Float) = listOf(b.x to b.y, b.x + b.w to b.y, b.x + b.w to b.y + b.h, b.x to b.y + b.h)
        .map { (x, y) -> ClipMap.apply(m, x, y).let { Offset(((it.first + 0.5) * w).toFloat(), ((it.second + 0.5) * h).toFloat()) } }
    Canvas(Modifier.fillMaxSize().pointerInput(Unit) {
        var last: (() -> Unit)? = null
        holdAndDrag(grab = { at ->
            val (m, a, t) = now
            fun hold(b: NRect?, isTarget: Boolean): Grab? {
                val cs = corners(m, b ?: return null, size.width.toFloat(), size.height.toFloat())
                val k = FrameTools.corner(cs, at, 23.dp.toPx())
                return if (k != null || FrameTools.holds(cs, at)) Grab(isTarget, k, b) else null
            }
            // the target lies over the area
            hold(t, true) ?: hold(a, false)
        }, drag = { g, from, to ->
            val inv = ClipMap.inverse(now.first)
            if (inv != null) {
                fun source(o: Offset) = ClipMap.apply(inv, o.x / size.width - 0.5, o.y / size.height - 0.5)
                val a = source(from); val q = source(to)
                val dx = q.first - a.first; val dy = q.second - a.second
                val b = g.box; val k = g.corner
                val n = if (k == null) b.copy(x = b.x + dx, y = b.y + dy) else {
                    val x0 = b.x + if (k == 0 || k == 3) dx else 0.0; val x1 = b.x + b.w + if (k == 1 || k == 2) dx else 0.0
                    val y0 = b.y + if (k == 0 || k == 1) dy else 0.0; val y1 = b.y + b.h + if (k == 2 || k == 3) dy else 0.0
                    NRect(minOf(x0, x1), minOf(y0, y1), maxOf(abs(x1 - x0), 0.02), maxOf(abs(y1 - y0), 0.02))
                }
                val change = { if (g.target) model.moveCensorTarget(n) else model.moveCensorBox(n) }
                last = change
                model.tryLive(change)
            }
        }, done = { model.tryEnded(); last?.invoke(); last = null })
    }) {
        val w = size.width; val h = size.height
        fun ring(b: NRect) = (0 until 64).map { val a = it * PI / 32
            ClipMap.apply(map, b.midX + b.w / 2 * cos(a), b.midY + b.h / 2 * sin(a)).let { p -> Offset(((p.first + 0.5) * w).toFloat(), ((p.second + 0.5) * h).toFloat()) } }
        clipRect {
            for (b in shown.faceBoxes(s, file)) drawPath(FrameTools.ring(ring(b)), Theme.accent.copy(alpha = 0.8f), style = Stroke(1.5f * density, pathEffect = dashes(5f, 4f)))
        }
        if (area != null) toolFrame(corners(map, area, w, h), if (shown.area == CensorArea.ellipse) ring(area) else null, Theme.accent, name = if (target != null) loc("Area") else null, text = text)
        if (target != null) toolFrame(corners(map, target, w, h), null, Color.White, dashed = true, name = loc("Follow"), text = text)
    }
}
