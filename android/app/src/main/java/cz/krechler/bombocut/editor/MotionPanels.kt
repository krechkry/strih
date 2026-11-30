// Ported from Bombocut/Editor/EasingSheet.swift (AutoZoomSheet, EaseGrid) and Sheets.swift (StabilizeSheet,
// TrackSheet), plus the subject pick on the preview (iOS TrackPickOverlay). Android: AutoZoom's framing is set with
// sliders (zoom, horizontal, vertical) and the preview shows the result at that frame (iOS: the clip unzoomed with
// the lime frame to drag); values commit when the finger lifts (one undo step).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.Ease
import cz.krechler.bombocut.model.EaseDir
import cz.krechler.bombocut.model.FollowMode
import cz.krechler.bombocut.model.StabMode
import kotlin.math.roundToInt

@Composable
private fun Muted(text: String, color: Color = Theme.muted) {
    Text(text, color = color, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
}

@Composable
private fun Label(title: String, value: String? = null) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        value?.let { Text(it, color = Color.White, fontWeight = FontWeight.Bold) }
    }
}

@Composable
private fun RoundButton(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, onClick: () -> Unit) {
    Box(Modifier.size(36.dp).background(Theme.panel2, CircleShape).clickable(onClick = onClick), contentAlignment = Alignment.Center) {
        Icon(icon, loc(label), tint = Color.White, modifier = Modifier.size(18.dp))
    }
}

/** A slider that commits when the finger lifts; `shown` formats the value. */
@Composable
private fun CommitSlider(title: String, value: Double, range: ClosedFloatingPointRange<Double>, shown: (Double) -> String,
                         set: (Double) -> Unit) {
    var v by remember(title, value) { mutableStateOf(value) }
    Label(title, shown(v))
    BSlider(v.coerceIn(range.start, range.endInclusive), range, { v = it }, { set(v) })
}

/** The easing choices (iOS EaseGrid): Linear / Ease / Quad / Bezier, and In / Out / Both. */
@Composable
fun EaseRow(ease: Ease, dir: EaseDir, set: (Ease, EaseDir) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (e in Ease.entries) Pill(loc(e.title), ease == e, Modifier.weight(1f)) { set(e, dir) }
    }
    if (ease != Ease.linear) Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (d in listOf(EaseDir.`in`, EaseDir.out, EaseDir.both)) Pill(loc(d.title), dir == d, Modifier.weight(1f)) { set(ease, d) }
    }
}

// MARK: AutoZoom

@Composable
fun AutoZoomSheet(model: EditorModel, scrub: (Double) -> Unit) {
    val i = model.selectedIndex ?: return
    val z = model.project.clips[i].autoZoom
    LaunchedEffect(i) { if (z != null) model.selectAutoZoomFraming(false, scrub) }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(loc("AutoZoom"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        if (z != null) RoundButton(Icons.Filled.RestartAlt, "Reset") { model.setAutoZoom(AutoZoom()) }
        androidx.compose.material3.Switch(z != null, { on ->
            model.setAutoZoom(if (on) z ?: AutoZoom() else null)
            if (on) model.selectAutoZoomFraming(model.motionUi.autoZoomEditsEnd, scrub)
        }, Modifier.semantics { contentDescription = loc("AutoZoom") },
            colors = androidx.compose.material3.SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.Black))
    }
    if (z == null) {
        Muted(loc("A slow push in or pull out over the whole clip, like a camera move. Switch it on to set it up."))
        return
    }
    val end = model.motionUi.autoZoomEditsEnd
    val f = if (end) z.end else z.start
    val zoomsIn = z.end.zoom >= z.start.zoom
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Pill(loc("Zoom in"), zoomsIn, Modifier.weight(1f)) { model.setAutoZoomDirection(true) }
        Pill(loc("Zoom out"), !zoomsIn, Modifier.weight(1f)) { model.setAutoZoomDirection(false) }
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Pill(loc("Start"), !end) { model.selectAutoZoomFraming(false, scrub) }
        Pill(loc("End"), end) { model.selectAutoZoomFraming(true, scrub) }
    }
    CommitSlider("Zoom", f.zoom, 1.0..4.0, { "${(it * 100).roundToInt()} %" }) { v -> model.editAutoZoomFraming { it.copy(zoom = v) } }
    // where the view is centered, as canvas fractions from the clip's middle (iOS: drag the lime frame)
    val reach = 0.5 * (1 - 1 / maxOf(f.zoom, 1.0)) + 0.001
    CommitSlider("Horizontal", f.x, -reach..reach, { "${(it * 100).roundToInt()}" }) { v -> model.editAutoZoomFraming { it.copy(x = v) } }
    CommitSlider("Vertical", f.y, -reach..reach, { "${(it * 100).roundToInt()}" }) { v -> model.editAutoZoomFraming { it.copy(y = v) } }
    EaseRow(z.ease, z.easeDir ?: EaseDir.both) { e, d -> model.setAutoZoom(z.copy(ease = e, easeDir = if (d == EaseDir.both) null else d)) }
}

// MARK: Stabilize

@Composable
fun StabilizeSheet(model: EditorModel) {
    val i = model.selectedIndex ?: return
    PanelTitle("Stabilize")
    val st = model.editedStabilization
    val busy = model.motionUi.analysis != null
    if (st == null) {
        Muted(loc("BOMBOCUT measures how the camera shakes, tilts and wobbles in this clip (things moving in the shot are ignored), then smooths it out and zooms in slightly to hide the edges."))
        Box(Modifier.fillMaxWidth().heightIn(min = 52.dp).background(if (busy) Theme.panel2 else Theme.accent, RoundedCornerShape(16.dp))
                .clickable(enabled = !busy) { model.analyzeStabilization() }, contentAlignment = Alignment.Center) {
            Text(loc("Analyze & stabilize"), color = if (busy) Theme.muted else Color.Black, fontWeight = FontWeight.Bold, fontSize = 17.sp)
        }
        model.motionUi.note?.let { Muted(it, Color(0xFFFF9F0A)) }
        return
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (m in StabMode.entries) Pill(loc(m.title), st.mode == m, Modifier.weight(1f)) { model.editStabilization { it.copy(mode = m) } }
    }
    if (st.mode == StabMode.smooth) {
        CommitSlider("Strength", st.strength, 0.0..1.0, { "${(it * 100).roundToInt()}" }) { v -> model.editStabilization { it.copy(strength = v) } }
    } else {
        Muted(loc("Holds the shot still as if on a tripod. Where the camera really moves, it follows as little as the zoom allows."))
    }
    CommitSlider("Max zoom", st.maxZoom, 0.03..0.4, { "${(it * 100).roundToInt()} %" }) { v -> model.editStabilization { it.copy(maxZoom = v) } }
    val aspect = model.project.clips[i].aspect ?: (16.0 / 9)
    val crop = remember(st, aspect) { st.curve(aspect)?.crop }
    crop?.let { Muted(locf("Zoomed in %lld %% to hide the moving edges. More zoom lets it take out bigger shakes.", ((it - 1) * 100).roundToInt())) }
    if (st.path.none { it.a != 0.0 || it.z != 0.0 }) {
        Muted(loc("Analyzed by an older version (shake only). Analyze again to also straighten tilting and zoom wobble."), Color(0xFFFF9F0A))
    }
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Pill(loc("Analyze again"), false) { if (!busy) model.analyzeStabilization() }
        Pill(loc("Remove"), false) { model.removeStabilization() }
    }
}

// MARK: Track

@Composable
fun TrackSheet(model: EditorModel, scrub: (Double) -> Unit) {
    val tr = model.editedTracking
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(loc("Track subject"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        if (tr != null) {
            Pill(loc("Pick again"), false) { model.startTrackPick(scrub) }
            RoundButton(Icons.Filled.Delete, "Remove") { model.removeTracking() }
        }
    }
    if (tr == null) {
        Muted(loc("Tap or roughly box the subject"))
        Pill(loc("Track"), true) { model.startTrackPick(scrub) }
        model.motionUi.note?.let { Muted(it, Color(0xFFFF9F0A)) }
        return
    }
    Label("Follow")
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (m in FollowMode.entries) Pill(loc(m.title), tr.mode == m, Modifier.weight(1f)) { model.setFollow(m) }
    }
    if (tr.mode != FollowMode.off) {
        Label("Edges")
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Pill(loc("Keep borders"), tr.retain == null && tr.noBorders != true, Modifier.weight(1f)) { model.setNoBorders(false) }
            Pill(loc("Fill, no borders"), tr.retain == null && tr.noBorders == true, Modifier.weight(1f)) { model.setNoBorders(true) }
        }
        Pill(loc("Retain size"), tr.retain != null && model.onRetainFrame) { model.setRetainSize() }
        if (tr.retain != null) Muted(loc(if (model.onRetainFrame) "The subject keeps its size from this frame" else "Tap Retain size to keep the size from this frame instead"))
    }
    CommitSlider("Smoothness", tr.smooth, 0.0..1.0, { "${(it * 100).roundToInt()}" }) { v -> model.editTracking { it.copy(smooth = v) } }
}

// MARK: Picking the subject on the preview, the analysis bar

/** Over the preview while picking: drag a box around the subject, or tap it (a box around the tap). */
@Composable
fun TrackPickLayer(model: EditorModel) {
    val ui = model.motionUi
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val w = constraints.maxWidth.toFloat(); val h = constraints.maxHeight.toFloat()
        var start by remember { mutableStateOf(Offset.Zero) }
        Canvas(Modifier.fillMaxSize()
            .pointerInput(w, h) {
                detectTapGestures { p ->
                    val side = 0.3 * minOf(w, h)
                    val x = ((p.x - side / 2) / w).coerceIn(0.0, 1.0); val y = ((p.y - side / 2) / h).coerceIn(0.0, 1.0)
                    ui.pickRect = listOf(x, y, minOf(side / w, 1 - x), minOf(side / h, 1 - y))
                }
            }
            .pointerInput(w, h) {
                detectDragGestures(onDragStart = { start = it }) { change, _ ->
                    val p = change.position
                    val x0 = minOf(start.x, p.x).coerceIn(0f, w); val x1 = maxOf(start.x, p.x).coerceIn(0f, w)
                    val y0 = minOf(start.y, p.y).coerceIn(0f, h); val y1 = maxOf(start.y, p.y).coerceIn(0f, h)
                    ui.pickRect = listOf(x0 / w.toDouble(), y0 / h.toDouble(), (x1 - x0) / w.toDouble(), (y1 - y0) / h.toDouble())
                }
            }) {
            drawRect(Color.Black.copy(alpha = 0.25f))
            ui.pickRect?.let { r ->
                drawRect(Theme.accent, Offset((r[0] * size.width).toFloat(), (r[1] * size.height).toFloat()),
                         Size((r[2] * size.width).toFloat(), (r[3] * size.height).toFloat()), style = Stroke(3.dp.toPx()))
            }
        }
    }
}

/** Instead of the tools: picking the subject (✕, the hint, ✓ Track) or an analysis running (its progress, ✕). */
@Composable
fun MotionBar(model: EditorModel): Boolean {
    val ui = model.motionUi
    val a = ui.analysis
    if (a == null && !ui.picking) return false
    Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(46.dp).background(Theme.panel2, CircleShape).clickable { if (a != null) model.cancelAnalysis() else model.cancelTrackPick() },
            contentAlignment = Alignment.Center) { Icon(Icons.Filled.Close, loc("Cancel"), tint = Color.White) }
        val text = a?.let { it.title + " " + "${(it.progress * 100).roundToInt()} %" }
            ?: loc(if (ui.pickRect == null) "Tap or roughly box the subject" else "Drag the box to fix it, then Track")
        Text(text, color = if (a != null) Theme.accent else Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp,
             textAlign = TextAlign.Center, maxLines = 2, modifier = Modifier.weight(1f))
        if (a == null) {
            val ready = ui.pickRect != null
            Box(Modifier.size(46.dp).background(if (ready) Theme.accent else Theme.panel2, CircleShape).clickable(enabled = ready) { model.trackPicked() },
                contentAlignment = Alignment.Center) { Icon(Icons.Filled.Check, loc("Track"), tint = if (ready) Color.Black else Theme.muted) }
        } else Icon(Icons.Filled.Refresh, null, tint = Theme.accent)
    }
    return true
}
