// Picking on the picture, ported from Bombocut/Editor/Preview.swift: the eyedropper with its loupe (eyedropperLayer) and
// the subject or spot to track (pickOverlay, pickGesture): box it, then fix the box before tracking starts.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentWidth
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.CenterFocusStrong
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material.icons.filled.CenterFocusWeak
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Colorize
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.RGBA

/** Picking a color off the video: drag on it, a loupe shows the color under the finger, lift to keep it. */
@Composable
fun EyedropperLayer(preview: PreviewState, cancel: () -> Unit, picked: (RGBA) -> Unit) {
    val haptic = LocalHapticFeedback.current
    val done by rememberUpdatedState(picked)
    var at by remember { mutableStateOf<Offset?>(null) }
    var color by remember { mutableStateOf<RGBA?>(null) }
    Box(Modifier.fillMaxSize()) {
        Canvas(Modifier.fillMaxSize().pointerInput(preview) {
            awaitEachGesture {
                val d = awaitFirstDown()
                d.consume()
                var busy = false; var last = d.position; var up = false; var asked = d.position
                fun look() {
                    if (busy) return
                    busy = true; asked = last
                    preview.colorAt((last.x / size.width).toDouble().coerceIn(0.0, 1.0), (last.y / size.height).toDouble().coerceIn(0.0, 1.0)) { c ->
                        busy = false
                        if (c != null) color = c
                        // the finger went on meanwhile: read again where it is now, the last one is what is kept
                        if (asked != last) look()
                        else if (up) { at = null; (c ?: color)?.let { haptic.performHapticFeedback(HapticFeedbackType.ContextClick); done(it) }; color = null }
                    }
                }
                at = last; look()
                while (true) {
                    val ev = awaitPointerEvent()
                    val c = ev.changes.firstOrNull { it.id == d.id } ?: ev.changes.first()
                    if (c.isConsumed) { at = null; color = null; return@awaitEachGesture }   // two fingers look closer
                    last = c.position; at = last
                    c.consume()
                    if (!c.pressed) { up = true; if (!busy) look(); break }
                    look()
                }
            }
        }) {
            val p = at ?: return@Canvas
            val c = color ?: return@Canvas
            val m = Offset(p.x, maxOf(30 * density, p.y - 70 * density))
            drawCircle(Brush.radialGradient(listOf(Color.Black.copy(alpha = 0.5f), Color.Transparent), m, 36 * density), 36 * density, m)
            drawCircle(Color(c.r.toFloat().coerceIn(0f, 1f), c.g.toFloat().coerceIn(0f, 1f), c.b.toFloat().coerceIn(0f, 1f)), 29 * density, m)
            drawCircle(Color.White, 27.5f * density, m, style = Stroke(3 * density))
            drawCircle(Color.Black.copy(alpha = 0.6f), 7 * density, p, style = Stroke(3 * density))
            drawCircle(Color.White, 6 * density, p, style = Stroke(2 * density))
        }
        if (at == null) Row(Modifier.align(Alignment.TopCenter).wrapContentWidth(unbounded = true).padding(top = 8.dp).height(34.dp).background(Color.Black.copy(alpha = 0.7f), RoundedCornerShape(50))
                .padding(start = 12.dp, end = 4.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Filled.Colorize, null, tint = Color.White, modifier = Modifier.size(15.dp))
            Text(loc("Drag on the video to pick a color"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 13.sp, maxLines = 1, softWrap = false)
            Box(Modifier.size(26.dp).background(Color.White.copy(alpha = 0.2f), CircleShape).clickable(onClick = cancel)
                    .semantics { contentDescription = loc("Cancel") }, contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Close, null, tint = Color.White, modifier = Modifier.size(14.dp))
            }
        }
    }
}

/** A box on the picture, fractions of the canvas from its top left. */
data class PickRect(val l: Double, val t: Double, val r: Double, val b: Double) {
    val w get() = r - l
    val h get() = b - t
    fun corner(k: Int) = when (k) { 0 -> Pt(l, t); 1 -> Pt(r, t); 2 -> Pt(r, b); else -> Pt(l, b) }
    fun inFrame() = PickRect(l.coerceIn(0.0, 1.0), t.coerceIn(0.0, 1.0), r.coerceIn(0.0, 1.0), b.coerceIn(0.0, 1.0))
    val list: List<Double> get() = listOf(l, t, r, b)

    /** Corner `k` moved, the opposite one stays; never smaller than `min` (fractions). */
    fun sized(k: Int, dx: Double, dy: Double, minW: Double, minH: Double): PickRect {
        var x0 = l; var y0 = t; var x1 = r; var y1 = b
        if (k == 0 || k == 3) x0 += dx else x1 += dx
        if (k == 0 || k == 1) y0 += dy else y1 += dy
        val a = minOf(x0, x1); val c = minOf(y0, y1)
        return PickRect(a, c, a + maxOf(kotlin.math.abs(x1 - x0), minW), c + maxOf(kotlin.math.abs(y1 - y0), minH))
    }

    companion object {
        fun between(a: Pt, b: Pt) = PickRect(minOf(a.x, b.x), minOf(a.y, b.y), maxOf(a.x, b.x), maxOf(a.y, b.y))
        /** A box `side` of the canvas' short side big around a tap. */
        fun around(p: Pt, side: Double, aspect: Double): PickRect {
            val w = if (aspect < 1) side else side / aspect; val h = if (aspect < 1) side * aspect else side
            return PickRect(p.x - w / 2, p.y - h / 2, p.x + w / 2, p.y + h / 2).inFrame()
        }
    }
}

/** The box being picked: null while nothing is boxed yet (iOS pickPhase select), else it can be moved and sized. */
object TrackPick {
    var rect by mutableStateOf<PickRect?>(null)
    /** Being drawn right now: not ready. */
    var drawing by mutableStateOf(false)
    /** Tracking stopped where it lost the subject: the box is fixed there (iOS trackFix). */
    var fix by mutableStateOf<cz.krechler.bombocut.engine.TrackFix?>(null)
    /** While tracking: the box on the frame being followed. */
    var live by mutableStateOf<PickRect?>(null)
    /** Counts up when a clip's subject was followed to its ends: its panel opens. */
    var done by mutableStateOf(0)
    val ready: Boolean get() = !drawing && (rect?.let { it.w > 0.02 && it.h > 0.01 } == true)
    fun again() { rect = null; drawing = false }
}

val EditorModel.isPickingTrack: Boolean get() = pinPick != null || trackPick != null || stackTrackPick != null

/** What to do now, while picking (iOS pickHint). */
val EditorModel.trackPickHint: String
    get() = if (TrackPick.fix != null) "Subject lost. Select it again (step frame by frame if needed), then Continue"
            else if (TrackPick.rect != null && !TrackPick.drawing) "Drag the box to fix it, then Track"
            else if (pinPick != null) {
                // Track on an adjustment layer moves its drawn area
                if (project.overlays.firstOrNull { it.id == pinPick }?.isAdjustment == true) "Tap or box the spot the area should follow"
                else "Tap or box the spot the overlay sticks to"
            } else "Tap or roughly box the subject"

fun EditorModel.cancelTrackPick() { pinPick = null; trackPick = null; stackTrackPick = null; TrackPick.fix = null; TrackPick.again() }

/** Track with the box as it is now. True: a Stack's subject (its panel opens; a clip's opens when it is done). */
fun EditorModel.trackPicked(): Boolean {
    val r = TrackPick.rect?.takeIf { TrackPick.ready }?.inFrame() ?: return false
    TrackPick.again()
    val x = (r.l + r.r) / 2; val y = (r.t + r.b) / 2
    if (pinPick != null) { runPinTracking(x, y, r.list); return false }
    if (trackPick != null) { runClipTracking(x, y, r.list); return false }
    runStackTracking(x, y, r.list)
    return true
}

/** The box on the frame being followed while tracking runs (iOS trackLiveBox). */
@Composable
fun TrackLiveBox() {
    val b = TrackPick.live ?: return
    Canvas(Modifier.fillMaxSize()) {
        drawRoundRect(Theme.accent, Offset((b.l * size.width).toFloat(), (b.t * size.height).toFloat()), Size((b.w * size.width).toFloat(), (b.h * size.height).toFloat()),
                      CornerRadius(6 * density), style = Stroke(2.5f * density))
    }
}

/** The pick's buttons (iOS TrackPickPanel): the hint, ✕, Again (or a frame back / on while fixing) and Start tracking. */
@Composable
fun TrackPickBar(model: EditorModel, tracked: () -> Unit) {
    val fixing = TrackPick.fix != null
    @Composable
    fun round(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, on: Boolean = true, tap: () -> Unit) =
        Box(Modifier.size(48.dp).background(Theme.panel2, CircleShape).clickable(enabled = on, onClick = tap), contentAlignment = Alignment.Center) {
            Icon(icon, loc(label), tint = Color.White.copy(alpha = if (on) 1f else 0.35f), modifier = Modifier.size(22.dp))
        }
    Column(Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp), verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(loc(model.trackPickHint), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 2)
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp), verticalAlignment = Alignment.CenterVertically) {
            round(Icons.Filled.Close, "Cancel") { model.cancelTrackPick() }
            if (fixing) {
                // this frame's box is kept, then one frame back or on
                round(Icons.AutoMirrored.Filled.KeyboardArrowLeft, "Previous frame") { model.stepFixFrame(-1) }
                round(Icons.AutoMirrored.Filled.KeyboardArrowRight, "Next frame") { model.stepFixFrame(1) }
            } else round(Icons.Filled.RestartAlt, "Again", TrackPick.rect != null) { TrackPick.again() }
            // Bombo's tracking guide: Start, and once a subject is picked
            Row(Modifier.weight(1f).height(48.dp).helperAnchor(HelperAnchor.panelTrackStart).helperAnchor(HelperAnchor.panelTrackReady, on = TrackPick.ready)
                    .background(Theme.accent.copy(alpha = if (TrackPick.ready) 1f else 0.4f), RoundedCornerShape(50))
                    .clickable(enabled = TrackPick.ready) { if (model.trackPicked()) tracked() },
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp, Alignment.CenterHorizontally)) {
                Icon(Icons.Filled.CenterFocusStrong, null, tint = Color.Black, modifier = Modifier.size(20.dp))
                Text(loc(if (fixing) "Continue" else "Start tracking"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 16.sp, maxLines = 1)
            }
        }
    }
}

@Composable
fun TrackPickLayer(model: EditorModel) {
    val haptic = LocalHapticFeedback.current
    val spot = model.pinPick != null
    val aspect = model.project.canvas.aspect
    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
        val r = TrackPick.rect
        val adjust = r != null && !TrackPick.drawing
        Canvas(Modifier.fillMaxSize().background(Color.Black.copy(alpha = if (adjust) 0.2f else 0.3f))
            .background(Theme.accent.copy(alpha = if (r == null) 0.12f else 0f))
            .pointerInput(spot, aspect) {
                awaitEachGesture {
                    val d = awaitFirstDown()
                    d.consume()
                    fun f(o: Offset) = Pt((o.x / size.width).toDouble().coerceIn(0.0, 1.0), (o.y / size.height).toDouble().coerceIn(0.0, 1.0))
                    val s = TrackPick.rect
                    val from = f(d.position)
                    val pad = 12 * density
                    val corner = s?.let { b -> (0..3).firstOrNull { k -> val c = b.corner(k)
                        (Offset((c.x * size.width).toFloat(), (c.y * size.height).toFloat()) - d.position).getDistance() < 30 * density } }
                    val inside = s != null && from.x > s.l - pad / size.width && from.x < s.r + pad / size.width && from.y > s.t - pad / size.height && from.y < s.b + pad / size.height
                    val draws = corner == null && !inside
                    var last = d.position
                    if (draws) { TrackPick.drawing = true; TrackPick.rect = PickRect.between(from, from) }
                    while (true) {
                        val ev = awaitPointerEvent()
                        val c = ev.changes.firstOrNull { it.id == d.id } ?: ev.changes.first()
                        last = c.position
                        val dx = ((last.x - d.position.x) / size.width).toDouble(); val dy = ((last.y - d.position.y) / size.height).toDouble()
                        TrackPick.rect = when {
                            draws -> PickRect.between(from, f(last))
                            corner != null -> s!!.sized(corner, dx, dy, 16.0 * density / size.width, 16.0 * density / size.height)
                            else -> PickRect(s!!.l + dx, s.t + dy, s.r + dx, s.b + dy)
                        }
                        ev.changes.forEach { it.consume() }
                        if (!c.pressed) break
                    }
                    if (draws) {
                        val n = TrackPick.rect!!
                        // a tap: a box around it (the spot itself for a layer, wider for a subject)
                        if (n.w * size.width < 14 * density || n.h * size.height < 14 * density) TrackPick.rect = PickRect.around(f(last), if (spot) 0.18 else 0.3, aspect)
                        TrackPick.drawing = false
                        haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                    }
                }
            }) {
            val b = r ?: return@Canvas
            val o = Offset((b.l * size.width).toFloat(), (b.t * size.height).toFloat()); val z = Size((b.w * size.width).toFloat(), (b.h * size.height).toFloat())
            drawRect(Theme.accent.copy(alpha = if (adjust) 0.08f else 0.12f), o, z)
            drawRect(Theme.accent, o, z, style = Stroke(2.5f * density, pathEffect = if (adjust) null else PathEffect.dashPathEffect(floatArrayOf(8 * density, 5 * density))))
            if (adjust) for (k in 0..3) { val c = b.corner(k)
                drawRoundRect(Theme.accent, Offset((c.x * size.width).toFloat() - 7 * density, (c.y * size.height).toFloat() - 7 * density), Size(14 * density, 14 * density), CornerRadius(3 * density)) }
        }
        // what to do, right on the picture (no button look: the picture itself is the target)
        if (r == null) Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Icon(Icons.Filled.CenterFocusWeak, null, tint = Color.White, modifier = Modifier.size(24.dp))
            Text(loc(if (spot) "Select a spot" else "Select subject"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 20.sp,
                 style = androidx.compose.ui.text.TextStyle(shadow = androidx.compose.ui.graphics.Shadow(Color.Black.copy(alpha = 0.6f), Offset(0f, 2f), 12f)))
        }
    }
}
