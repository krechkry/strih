// Ported from Bombocut/Editor/FXSheet.swift censor settings and EditorModel+Censor (iOS 1.5 09 and 11): Censor Blur
// (Squares or Blur, strength, Whole picture / Rectangle / Ellipse / None, soft edge, Follow the area, Grow and shrink
// with it, Censor faces, Censor people, Eyes only) and Censor Bar (the bar over the eyes: height, length, color). The
// analyses run in the phone (CensorAnalysis) and are stored with the effect like iOS's; a trim longer than what was
// analysed, another clip or a moved area shows Analyze again. Android-obdoba: the area is placed with sliders (iOS draws
// it on the preview), and the analyses work on clips in the main row (a video layer gets the area without following).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.horizontalScroll
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.CensorArea
import cz.krechler.bombocut.model.CensorBox
import cz.krechler.bombocut.model.CensorFX
import cz.krechler.bombocut.model.CensorStyle
import cz.krechler.bombocut.model.CensorTrackState
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.Overlay
import kotlinx.coroutines.launch

/** The picked clip's footage and the source time under the playhead (null: a layer, or nothing picked). */
private fun EditorModel.censorClip(): Triple<cz.krechler.bombocut.model.Clip, Int, Double>? {
    if (selectedOverlay != null) return null
    val i = selectedIndex ?: return null
    val c = project.clips[i]
    if (c.still) return null
    val s = c.retime.source((currentTime - project.clipStarts[i]).coerceIn(0.0, c.duration))
    return Triple(c, i, s)
}

private fun EditorModel.setCensor(fx: ClipFX, c: CensorFX) = setFX(fx.copy(censor = c))

/** Runs the analyses the settings need (the drawn area followed, the faces, the eyes) on the picked clip. */
fun EditorModel.analyzeCensor(kind: FXKind) {
    val (clip, _, _) = censorClip() ?: return
    if (analysis != null || locked) return
    val id = clip.id
    val start = editedFXs.firstOrNull { it.kind == kind }?.censorRendered ?: return
    val base = editedFXs.firstOrNull { it.kind == kind }?.censorSettings ?: return
    analysis = EditorModel.Analysis(if (kind == FXKind.censorBar) "Finding eyes" else "Analyzing", 0.0)
    analysisJob = editorScope.launch {
        try {
            var c = base
            val needArea = start.track && start.area.drawn
            val needFaces = start.faces || start.eyes || start.eyeBlur
            val parts = (if (needArea) 1 else 0) + (if (needFaces) 1 else 0)
            var done = 0
            fun report(f: Double) { val p = (done + f) / maxOf(parts, 1); editorScope.launch { analysis = analysis?.copy(progress = p) } }
            if (needArea) {
                c = c.copy(areaTrack = cz.krechler.bombocut.engine.CensorAnalysis.area(clip.mediaFile, clip.inPoint, clip.outPoint, c.anchor, c.followed, ::report))
                done++
            }
            if (needFaces) {
                val (faces, eyes) = cz.krechler.bombocut.engine.CensorAnalysis.facesAndEyes(clip.mediaFile, clip.inPoint, clip.outPoint, progress = ::report)
                c = c.copy(faceTrack = faces, eyeTrack = eyes)
                if (faces.faces.isEmpty() && (start.faces || start.eyes || start.eyeBlur)) note = loc(if (kind == FXKind.censorBar) "No eyes found in this clip." else "No faces found in this clip.")
            }
            val j = project.clips.indexOfFirst { it.id == id }
            if (j < 0) return@launch
            val all = project.clips[j].fxs.map { if (it.kind == kind) it.copy(censor = c) else it }
            mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[j] = it[j].withFXs(all) }) }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "censor analysis failed", e)
            note = loc("Could not analyze the clip.")
        } finally {
            analysis = null
            analysisJob = null
        }
    }
}

/** Whether the picked clip's analyses fit what plays now (none needed: ready). */
private fun EditorModel.censorState(c: CensorFX): CensorTrackState {
    val (clip, _, _) = censorClip() ?: return CensorTrackState.ready
    val states = ArrayList<CensorTrackState>()
    if (c.track && c.area.drawn) states += c.areaState(clip.mediaFile, clip.inPoint, clip.outPoint)
    if (c.faces || c.eyes || c.eyeBlur) {
        states += c.faceState(clip.mediaFile, clip.inPoint, clip.outPoint)
        if (c.eyes || c.eyeBlur) states += c.eyeState(clip.mediaFile, clip.inPoint, clip.outPoint)
    }
    return when {
        states.isEmpty() -> CensorTrackState.ready
        CensorTrackState.stale in states -> CensorTrackState.stale
        CensorTrackState.none in states -> CensorTrackState.none
        else -> CensorTrackState.ready
    }
}

@Composable
fun CensorSettings(model: EditorModel, fx: ClipFX, layer: Overlay?) {
    androidx.compose.runtime.DisposableEffect(fx.kind) { CensorView.editing = fx.kind; onDispose { CensorView.editing = null } }
    val gap = Arrangement.spacedBy(8.dp)
    val c = fx.censorSettings
    @Composable fun label(t: String) = Text(loc(t), color = Theme.muted, fontWeight = FontWeight.Bold)
    @Composable fun hint(t: String) = Text(loc(t), color = Theme.muted, fontSize = 12.sp)
    val onClip = model.selectedOverlay == null
    if (fx.kind == FXKind.censorBar) {
        hint("A bar over the eyes of every person, cat and dog, as they move")
        FXSlider("Bar thickness", c.barThickness) { model.setCensor(fx, c.copy(barThickness = it)) }
        FXSlider("Bar width", c.barWidth) { model.setCensor(fx, c.copy(barWidth = it)) }
        label("Bar color")
        Swatches(c.barColor) { col -> model.setCensor(fx, c.copy(barColor = col)) }
        if (onClip) AnalyzeRow(model, fx.kind, model.censorState(c.asBar), "Find eyes again")
        else hint("Eyes are found on clips in the main row.")
        return
    }
    Row(horizontalArrangement = gap) {
        for (st in CensorStyle.entries) FXPill(st.title, c.style == st) { model.setCensor(fx, c.copy(style = st)) }
    }
    FXSlider("Strength", c.blockSize) { model.setCensor(fx, c.copy(blockSize = it)) }
    label("Area")
    Row(androidx.compose.ui.Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (a in CensorArea.entries) FXPill(a.title, c.area == a) {
            // a new drawn area is placed at the playhead (its anchor)
            val s = model.censorClip()?.third ?: c.anchor
            model.setCensor(fx, c.copy(area = a, anchor = if (a.drawn && !c.area.drawn) s else c.anchor))
        }
    }
    if (c.area.drawn) {
        val b = c.box
        fun place(nb: CensorBox) {
            val s = model.censorClip()?.third ?: c.anchor
            model.setCensor(fx, c.copy(box = nb.tidy, anchor = if (c.target == null) s else c.anchor, boxAt = if (c.target != null) s else c.boxAt))
        }
        FXSlider("Left / right", b.x + b.w / 2) { place(b.copy(x = it - b.w / 2)) }
        FXSlider("Up / down", b.y + b.h / 2) { place(b.copy(y = it - b.h / 2)) }
        FXSlider("Width", b.w, 0.02..1.0) { place(b.copy(x = b.x + b.w / 2 - it / 2, w = it)) }
        FXSlider("Height", b.h, 0.02..1.0) { place(b.copy(y = b.y + b.h / 2 - it / 2, h = it)) }
        if (onClip) Row(androidx.compose.ui.Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()), horizontalArrangement = gap) {
            FXPill("Follow the area", c.track) { model.setCensor(fx, c.copy(track = !c.track)) }
            if (c.track) {
                // iOS 1.5 11: a second box on the thing to follow, the area keeps its own place
                FXPill("Pick what to follow", c.target != null) {
                    val (clip, _, now) = model.censorClip() ?: return@FXPill
                    val here = CensorBox.of(c.areaBox(now, clip.mediaFile)).tidy
                    model.setCensor(fx, if (c.target == null) c.copy(target = here, box = here, anchor = now, boxAt = now)
                                        else c.copy(box = here, target = null, boxAt = null, anchor = now))
                }
                FXPill("Grow and shrink with it", c.scale) { model.setCensor(fx, c.copy(scale = !c.scale)) }
            }
        }
    }
    if (!c.coversWhole) FXSlider("Soft edge", c.feather) { model.setCensor(fx, c.copy(feather = it)) }
    if (onClip) {
        label("Quick")
        Row(androidx.compose.ui.Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            FXPill("Censor faces", c.faces) { model.setCensor(fx, c.copy(faces = !c.faces)) }
            FXPill("Censor people", c.people) { model.setCensor(fx, c.copy(people = !c.people)) }
            FXPill("Blur only the eyes", c.eyeBlur) { model.setCensor(fx, c.copy(eyeBlur = !c.eyeBlur)) }
        }
        if (c.people) hint("People are cut out frame by frame, like the Mask. It takes a moment the first time.")
        if ((c.track && c.area.drawn) || c.faces || c.eyeBlur) AnalyzeRow(model, fx.kind, model.censorState(c), "Analyze again")
    }
}

@Composable
private fun AnalyzeRow(model: EditorModel, kind: FXKind, state: CensorTrackState, title: String) {
    val a = model.analysis
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        when {
            a != null -> {
                Text("${loc(a.title)} ${Math.round(a.progress * 100)} %", color = Color.White, fontWeight = FontWeight.Bold)
                FXPill("Cancel", false) { model.analysisJob?.cancel() }
            }
            state == CensorTrackState.ready -> Text(loc("Analyzed"), color = Theme.accent, fontWeight = FontWeight.Bold)
            else -> {
                FXPill(if (state == CensorTrackState.none) "Analyze" else title, true) { model.analyzeCensor(kind) }
                Text(loc(if (state == CensorTrackState.none) "Not analyzed yet." else "The clip or the area changed since the last analysis."),
                     color = Theme.muted, fontSize = 12.sp)
            }
        }
    }
}

/** Which censor's settings are open (the area is drawn on the preview while they are). */
object CensorView { var editing by androidx.compose.runtime.mutableStateOf<FXKind?>(null) }

/**
 * The drawn area on the preview (iOS CensorAreaOverlay): a lime frame (an ellipse inside it for Ellipse) where the
 * area is at the playhead, on the clip's upright footage mapped onto the canvas. Drag inside to move it, a corner to
 * size it; it is placed at the playhead (its anchor).
 */
@Composable
fun CensorBoxEditor(model: EditorModel) {
    if (model.selectedOverlay != null) return
    val i = model.selectedIndex ?: return
    val p = model.project
    val c = p.clips[i]
    val fx = model.editedFXs.firstOrNull { it.kind == FXKind.censor } ?: return
    val cs = fx.censorSettings
    if (!cs.area.drawn) return
    val src = c.retime.source((model.currentTime - p.clipStarts[i]).coerceIn(0.0, c.duration))
    val m = cz.krechler.bombocut.model.ClipMap.map(c, src, p.canvas.aspect)
    val inv = cz.krechler.bombocut.model.ClipMap.inverse(m) ?: return
    var live by androidx.compose.runtime.remember(fx) { mutableStateOf<CensorBox?>(null) }
    var liveTarget by androidx.compose.runtime.remember(fx) { mutableStateOf<CensorBox?>(null) }
    val r = live?.rect ?: cs.areaBox(src, c.mediaFile)
    val tr = liveTarget?.rect ?: cs.targetBox(src, c.mediaFile)
    fun toCanvas(x: Double, y: Double) = cz.krechler.bombocut.model.ClipMap.apply(m, x, y).let { (a, b) -> a + 0.5 to b + 0.5 }
    fun toSource(fx0: Double, fy0: Double) = cz.krechler.bombocut.model.ClipMap.apply(inv, fx0 - 0.5, fy0 - 0.5)
    val corners = listOf(r.x to r.y, r.x + r.w to r.y, r.x + r.w to r.y + r.h, r.x to r.y + r.h).map { (x, y) -> toCanvas(x, y) }
    val tCorners = tr?.let { t -> listOf(t.x to t.y, t.x + t.w to t.y, t.x + t.w to t.y + t.h, t.x to t.y + t.h).map { (x, y) -> toCanvas(x, y) } }
    androidx.compose.foundation.Canvas(androidx.compose.ui.Modifier.fillMaxSize().pointerInput(fx, src) {
        var mode = -1   // 0..3 a corner, 4 the whole area
        var start: CensorBox? = null
        var grab = 0.0 to 0.0
        var onTarget = false
        detectDragGestures(
            onDragStart = { o ->
                val fx0 = o.x.toDouble() / size.width; val fy0 = o.y.toDouble() / size.height
                val reach = 28.0 * density / minOf(size.width, size.height)
                fun hit(cs0: List<Pair<Double, Double>>) = cs0.indexOfFirst { (cx, cy) -> kotlin.math.hypot(cx - fx0, (cy - fy0) * size.height / size.width) < reach }
                val (sx, sy) = toSource(fx0, fy0)
                // the target (white) first: it sits inside or over the area
                val tb = cs.targetBox(src, c.mediaFile)
                onTarget = false
                mode = -1
                if (tb != null) {
                    mode = hit(tCorners ?: emptyList())
                    if (mode < 0 && sx in tb.x..(tb.x + tb.w) && sy in tb.y..(tb.y + tb.h)) mode = 4
                    if (mode >= 0) { onTarget = true; start = CensorBox(tb.x, tb.y, tb.w, tb.h); grab = sx - tb.x to sy - tb.y }
                }
                if (!onTarget) {
                    val b = cs.areaBox(src, c.mediaFile)
                    start = CensorBox(b.x, b.y, b.w, b.h)
                    mode = hit(corners)
                    if (mode < 0) mode = if (sx in b.x..(b.x + b.w) && sy in b.y..(b.y + b.h)) 4 else -1
                    grab = sx - b.x to sy - b.y
                }
            },
            onDragEnd = {
                live?.let { nb -> model.setFX(fx.copy(censor = cs.copy(box = nb.tidy,
                    anchor = if (cs.target == null) src else cs.anchor, boxAt = if (cs.target != null) src else cs.boxAt))) }
                // the target moved: following starts from here (again)
                liveTarget?.let { nt -> model.setFX(fx.copy(censor = cs.copy(target = nt.tidy, anchor = src))) }
                live = null; liveTarget = null; mode = -1
            },
            onDragCancel = { live = null; liveTarget = null; mode = -1 },
        ) { change, _ ->
            val b = start ?: return@detectDragGestures
            if (mode < 0) return@detectDragGestures
            change.consume()
            val (sx, sy) = toSource(change.position.x.toDouble() / size.width, change.position.y.toDouble() / size.height)
            val nb = if (mode == 4) b.copy(x = sx - grab.first, y = sy - grab.second).tidy else {
                // the opposite corner stays
                val ox = if (mode == 0 || mode == 3) b.x + b.w else b.x
                val oy = if (mode == 0 || mode == 1) b.y + b.h else b.y
                CensorBox(minOf(ox, sx), minOf(oy, sy), kotlin.math.abs(sx - ox), kotlin.math.abs(sy - oy)).tidy
            }
            if (onTarget) liveTarget = nb else live = nb
        }
    }) {
        val pts = corners.map { (x, y) -> androidx.compose.ui.geometry.Offset((x * size.width).toFloat(), (y * size.height).toFloat()) }
        val path = androidx.compose.ui.graphics.Path().apply { moveTo(pts[0].x, pts[0].y); for (k in 1..3) lineTo(pts[k].x, pts[k].y); close() }
        drawPath(path, Theme.accent, style = androidx.compose.ui.graphics.drawscope.Stroke(2.5f * density))
        if (cs.area == cz.krechler.bombocut.model.CensorArea.ellipse) {
            val ell = androidx.compose.ui.graphics.Path()
            for (k in 0..48) {
                val a = k / 48.0 * 2 * Math.PI
                val (x, y) = toCanvas(r.x + r.w / 2 + r.w / 2 * kotlin.math.cos(a), r.y + r.h / 2 + r.h / 2 * kotlin.math.sin(a))
                val px = (x * size.width).toFloat(); val py = (y * size.height).toFloat()
                if (k == 0) ell.moveTo(px, py) else ell.lineTo(px, py)
            }
            drawPath(ell, Theme.accent.copy(alpha = 0.6f), style = androidx.compose.ui.graphics.drawscope.Stroke(1.5f * density))
        }
        for (pt in pts) drawCircle(Theme.accent, 7f * density, pt)
        // what it follows: white and dashed, its own corners
        tCorners?.let { tc ->
            val tp = tc.map { (x, y) -> androidx.compose.ui.geometry.Offset((x * size.width).toFloat(), (y * size.height).toFloat()) }
            val path2 = androidx.compose.ui.graphics.Path().apply { moveTo(tp[0].x, tp[0].y); for (k in 1..3) lineTo(tp[k].x, tp[k].y); close() }
            drawPath(path2, Color.White, style = androidx.compose.ui.graphics.drawscope.Stroke(2f * density,
                pathEffect = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(6f * density, 4f * density))))
            for (pt in tp) drawCircle(Color.White, 5f * density, pt)
        }
    }
}
