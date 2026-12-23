// Fingers on the preview (iOS Preview.swift touch, scrubSurface, viewFingers and TouchSurface.swift). No panel open:
// what is picked moves, scales and turns; nothing picked: two fingers look closer, one moves around. A panel open: one
// finger scrubs inside the picked item (or moves around the zoomed picture), two look closer over any tool. A tap plays,
// a double tap goes full screen, resting a finger shows the picture without its effects.
package cz.krechler.bombocut.editor

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.tween
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.AdjustArea
import cz.krechler.bombocut.model.PinPath
import cz.krechler.bombocut.model.corners
import cz.krechler.bombocut.model.hasDrawnArea
import kotlin.math.PI
import kotlin.math.hypot
import kotlin.math.roundToInt

private fun Offset.pt() = Pt(x.toDouble(), y.toDouble())

/** Lays its content out as the picture shows on the stage: the canvas, as close and as shifted as the view is. What is
 *  drawn inside works with its own size, so lines and handles keep their width at any zoom. */
fun Modifier.onStage(s: PreviewStage) = layout { m, c ->
    val z = s.zoom; val k = s.canvas; val o = s.offset
    val w = (k.w * z).roundToInt().coerceAtLeast(1); val h = (k.h * z).roundToInt().coerceAtLeast(1)
    val p = m.measure(Constraints.fixed(w, h))
    layout(c.maxWidth, c.maxHeight) {
        p.place(((s.area.w - w) / 2 + o.x).roundToInt(), ((s.area.h - h) / 2 + o.y).roundToInt())
    }
}

/** What the fingers on the preview do; the editor fills it in. */
class PreviewTouch(
    /** A panel is open: one finger scrubs, a tap plays at once (no double tap). */
    val panel: Boolean,
    /** Two fingers look closer (a panel is open and no tool needs both). */
    val twoFingers: Boolean,
    /** The surface itself listens (not while picking, painting or tracking). */
    val on: Boolean,
    /** One finger moves the zoomed picture around instead of scrubbing. */
    val pans: () -> Boolean,
    val tap: (Offset) -> Unit,
    val doubleTap: () -> Unit,
    val hold: (Boolean) -> Unit,
    /** Sideways move since the finger touched, in pixels; ended. */
    val scrub: (Float, Boolean) -> Unit,
    /** Something is picked: true when it moves with the fingers. */
    val moves: () -> Boolean,
    val move: PreviewMove?,
    /** Beside the picture while a panel is open: a swipe down there closes it (iOS panelDismissArea). */
    val beside: (Offset) -> Boolean = { false },
    val close: () -> Unit = {},
)

private const val holdMs = 350L

/** Two fingers over any tool: seen first, before the tools under them (iOS TwoFingerRecognizer). */
@Composable
fun Modifier.viewFingers(stage: PreviewStage, touch: PreviewTouch): Modifier {
    val now by rememberUpdatedState(touch)
    return pointerInput(stage) {
        awaitEachGesture {
            awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
            var starts: List<Pair<Long, Offset>> = emptyList()
            var from: Pt? = null
            var far = 1.0; var zoom0 = 1.0; var offset0 = Pt(0.0, 0.0)
            var done = false
            while (true) {
                val ev = awaitPointerEvent(PointerEventPass.Initial)
                val down = ev.changes.filter { it.pressed }
                if (down.isEmpty()) { if (from != null && !done) stage.settle(); if (from != null) ev.changes.forEach { it.consume() }; break }
                if (from == null) {
                    if (down.size < 2 || !now.twoFingers || stage.held) { starts = emptyList(); continue }
                    if (starts.isEmpty()) starts = down.take(2).map { it.id.value to it.position }
                    val moved = down.any { d -> starts.firstOrNull { it.first == d.id.value }?.let { (d.position - it.second).getDistance() > 4 * density } == true }
                    if (!moved) continue
                    // measured from where the fingers are now, so nothing jumps when it begins
                    from = mid(down); far = apart(down); zoom0 = stage.zoom; offset0 = stage.offset
                } else if (!done) {
                    if (down.size < 2) { done = true; stage.settle() }
                    else stage.pinched(from, mid(down), apart(down) / far, zoom0, offset0)
                }
                ev.changes.forEach { it.consume() }
            }
        }
    }
}

private fun mid(d: List<PointerInputChange>) = Pt((d[0].position.x + d[1].position.x) / 2.0, (d[0].position.y + d[1].position.y) / 2.0)
private fun apart(d: List<PointerInputChange>) = maxOf(1.0, (d[1].position - d[0].position).getDistance().toDouble())

/** The surface under the tools: what they don't take is a tap, a hold, a scrub or a move. */
@Composable
fun Modifier.previewSurface(stage: PreviewStage, touch: PreviewTouch): Modifier {
    val now by rememberUpdatedState(touch)
    val haptic = LocalHapticFeedback.current
    return pointerInput(stage) {
        awaitEachGesture {
            var down = awaitFirstDown()
            while (true) {
                val h = now
                if (!h.on) return@awaitEachGesture
                val at = follow(down, h, stage) { haptic.performHapticFeedback(HapticFeedbackType.SegmentTick) } ?: return@awaitEachGesture
                if (h.panel) { h.tap(at); return@awaitEachGesture }
                // a second tap soon after goes full screen, so a single one waits for it
                val next = withTimeoutOrNull(260) { awaitFirstDown() }
                if (next == null) { h.tap(at); return@awaitEachGesture }
                if ((next.position - at).getDistance() > 48 * density) { h.tap(at); down = next; continue }
                if (follow(next, h, stage) { haptic.performHapticFeedback(HapticFeedbackType.SegmentTick) } != null) h.doubleTap()
                return@awaitEachGesture
            }
        }
    }
}

/** One gesture from its first finger to the last one lifting; where it tapped, or null when it was anything else. */
private suspend fun AwaitPointerEventScope.follow(down: PointerInputChange, h: PreviewTouch, stage: PreviewStage, tick: () -> Unit): Offset? {
    val starts = hashMapOf(down.id.value to down.position)
    val fingers = FingerMove()
    fingers.update(listOf(down.id.value to down.position.pt()))
    var active = false; var held = false; var moving = false
    var zoom0 = 1.0; var offset0 = Pt(0.0, 0.0); var pans = false
    var aside: Offset? = null
    fun stop() {
        if (held) h.hold(false)
        aside?.let { if (it.y > 40 * density && it.y > kotlin.math.abs(it.x)) h.close(); return }
        if (active) { if (h.panel) { if (!pans) h.scrub(((fingers.current.tx)).toFloat(), true) } else if (moving) h.move?.end() else stage.settle() }
    }
    while (true) {
        val waiting = !active && !held && starts.size == 1
        val left = holdMs - (android.os.SystemClock.uptimeMillis() - down.uptimeMillis)
        val ev = if (waiting && left > 0) withTimeoutOrNull(left) { awaitPointerEvent() } else awaitPointerEvent()
        if (ev == null) { held = true; h.hold(true); continue }
        // a tool over the picture took it, or two fingers are looking closer
        if (ev.changes.any { it.isConsumed }) { stop(); while (true) { if (awaitPointerEvent().changes.none { it.pressed }) return null } }
        val on = ev.changes.filter { it.pressed }
        if (on.isEmpty()) {
            stop()
            ev.changes.forEach { it.consume() }
            return if (active || held) null else down.position
        }
        for (c in on) if (c.id.value !in starts) starts[c.id.value] = c.position
        // holding (before / after): the finger can wander, nothing moves
        if (held) { on.forEach { it.consume() }; continue }
        if (h.panel && h.beside(down.position)) {
            on.forEach { it.consume() }
            val d = on[0].position - down.position
            if (d.getDistance() > 16 * density) { aside = d; active = true }
            continue
        }
        val slop = (if (h.panel) 4 else 6) * density
        if (!active) {
            val moved = on.any { c -> (c.position - (starts[c.id.value] ?: c.position)).getDistance() > slop }
            if (!moved && (on.size < 2 || h.panel)) continue
            active = true
            zoom0 = stage.zoom; offset0 = stage.offset
            if (h.panel) pans = h.pans() else if (h.moves()) moving = (h.move?.begin() == true).also { if (!it) return waitUp() } else zoom0 = stage.zoom
        }
        val g = fingers.update(on.take(if (h.panel) 1 else 2).map { it.id.value to it.position.pt() })
        when {
            h.panel && pans -> stage.panned(g.tx, g.ty, offset0)
            h.panel -> h.scrub(g.tx.toFloat(), false)
            moving -> if (h.move?.change(stage.onPicture(g), stage.canvas, SnapRules.reach * density) == true) tick()
            else -> stage.moved(g, zoom0, offset0)
        }
        ev.changes.forEach { it.consume() }
    }
}

private suspend fun AwaitPointerEventScope.waitUp(): Offset? {
    while (true) { val e = awaitPointerEvent(); e.changes.forEach { it.consume() }; if (e.changes.none { it.pressed }) return null }
}

// MARK: What shows over the picture

private fun DrawScope.quad(pts: List<Pair<Double, Double>>) = Path().apply {
    pts.forEachIndexed { i, (x, y) -> if (i == 0) moveTo(x.toFloat(), y.toFloat()) else lineTo(x.toFloat(), y.toFloat()) }
    close()
}

private fun DrawScope.dash(a: Float, b: Float) = PathEffect.dashPathEffect(floatArrayOf(a * density, b * density))

/** A dashed or solid lime outline with the picture under it still readable. */
private fun DrawScope.outline(p: Path, width: Float, dash: PathEffect? = null) = drawPath(p, Theme.accent, style = Stroke(width * density, pathEffect = dash))

/** The outline of what is picked (paused, the playhead on it), the captions' box while they move or can be moved, the
 *  point a layer sticks to, and the lines a move snapped to (iOS selectionBox, overlayBox, stackBox, captionBox). */
@Composable
fun PreviewMarks(model: EditorModel, preview: PreviewState, move: PreviewMove, sheet: String?) {
    val playing = preview.playing
    Canvas(Modifier.fillMaxSize()) {
        val p = model.shown
        val now = model.currentTime
        val w = size.width.toDouble(); val h = size.height.toDouble()
        if (!playing) {
            model.selectedIndex?.takeIf { EdgeViewer.now == null && p.clipIndex(now)?.first == it && it < p.clips.size }?.let {
                val t = model.editedTransform ?: return@let
                val (bw, bh) = model.placeBase(w, h)
                outline(quad(t.corners(bw, bh, w, h)), 1.5f)
            }
            p.overlays.firstOrNull { it.id == model.selectedOverlayID }?.takeIf { it.showsAt(now) && (!it.isAdjustment || it.hasDrawnArea && sheet != "area") }?.let { o ->
                val (fw, fh) = if (o.isAdjustment) 1.0 to 1.0 else layerBase(o, p.canvas.aspect)
                val t = p.pinnedTransform(o, now)
                val dash = dash(5f, 3f)
                if (o.isAdjustment && o.area?.shape == AdjustArea.Shape.ellipse) {
                    val m = Place.onCanvas(t, fw * w, fh * h, w, h)
                    val pts = (0 until 64).map { k -> val a = k * 2 * PI / 64
                        m.apply(Pt(kotlin.math.cos(a) * fw * w / 2, kotlin.math.sin(a) * fh * h / 2)).let { it.x to it.y } }
                    outline(quad(pts), 1.5f, dash)
                } else outline(quad(t.corners(fw * w, fh * h, w, h)), 1.5f, dash)
            }
            model.selectedStackID?.takeIf { sheet != "crop" && model.placeOnScreen }?.let {
                model.editedTransform?.let { t -> outline(quad(t.corners(w, h, w, h)), 2f, dash(8f, 4f)) }
            }
            // the point a layer sticks to, while its Track panel is open (iOS pinnedPoint)
            if (sheet == "overlaytrack" && model.pinPick == null) model.selectedOverlay?.takeIf { it.pin != null }?.let { o ->
                val path = PinPath.cached(o, p, p.canvas.aspect) ?: return@let
                if (path.t.isEmpty() || now < path.t.first() - 0.01 || now > path.t.last() + 0.01) return@let
                val at = path.at(now)
                val c = Offset((w * (0.5 + at[0])).toFloat(), (h * (0.5 + at[1])).toFloat())
                drawCircle(Theme.accent, 11 * density, c, style = Stroke(2 * density))
                drawCircle(Theme.accent, 2.5f * density, c)
            }
        }
        // captions: picked in their lane or being laid out (iOS captionBox)
        val k = if (move.captions || model.selectedCue != null) model.selectedCue?.first else if (sheet == "captions" && model.captionLayoutOpen) p.activeCaption else null
        if (k != null && (!playing || move.captions)) p.captionTracks.getOrNull(k)?.let { caps ->
            val cue = caps.cue(now) ?: return@let
            val (bw, bh) = captionBase(cue.text, caps.style, p.canvas.aspect)
            val m = Affine.turn(caps.style.rotation).then(Affine.move(w / 2 + caps.style.x * w, caps.style.y * h))
            val pts = listOf(-0.5 to -0.5, 0.5 to -0.5, 0.5 to 0.5, -0.5 to 0.5).map { (x, y) -> m.apply(Pt(x * bw * w, y * bh * h)).let { it.x to it.y } }
            outline(quad(pts), 1.5f, dash(5f, 3f))
        }
        drawSnapGuides(move.guides)
    }
}

/** The lines a move snapped to, dashed (iOS guides). */
fun DrawScope.drawSnapGuides(g: Set<SnapGuide>) {
    if (g.isEmpty()) return
    val w = size.width; val h = size.height
    fun line(a: Offset, b: Offset) = drawLine(Theme.accent, a, b, 1.5f * density, pathEffect = dash(6f, 4f))
    val e = density
    if (SnapGuide.centerX in g) line(Offset(w / 2, 0f), Offset(w / 2, h))
    if (SnapGuide.centerY in g) line(Offset(0f, h / 2), Offset(w, h / 2))
    if (SnapGuide.left in g) line(Offset(e, 0f), Offset(e, h))
    if (SnapGuide.right in g) line(Offset(w - e, 0f), Offset(w - e, h))
    if (SnapGuide.top in g) line(Offset(0f, e), Offset(w, e))
    if (SnapGuide.bottom in g) line(Offset(0f, h - e), Offset(w, h - e))
}

/** The anchor's crosshair on the Transform tab: dragged, the pivot moves under the finger, the picture stays (iOS
 *  anchorCross). */
@Composable
fun AnchorCross(model: EditorModel, stage: PreviewStage) {
    val haptic = LocalHapticFeedback.current
    fun at(w: Double, h: Double): Pt? { val t = model.editedTransform ?: return null; val (bw, bh) = model.placeBase(w, h); return Place.anchorShown(t, bw, bh, w, h) }
    Canvas(Modifier.fillMaxSize().semantics { contentDescription = loc("Anchor point") }.pointerInput(model, stage) {
        awaitEachGesture {
            val d = awaitFirstDown()
            val w = size.width.toDouble(); val h = size.height.toDouble()
            val a = at(w, h) ?: return@awaitEachGesture
            if (kotlin.math.abs(d.position.x - a.x) > 24 * density || kotlin.math.abs(d.position.y - a.y) > 24 * density) return@awaitEachGesture
            d.consume()
            haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
            var moved = false
            while (true) {
                val ev = awaitPointerEvent()
                val c = ev.changes.firstOrNull { it.id == d.id } ?: break
                if (c.isConsumed || !c.pressed) { c.consume(); break }
                if (!moved && (c.position - d.position).getDistance() < 2 * density) continue
                moved = true
                val (bw, bh) = model.placeBase(w, h)
                model.editPlace { Place.anchoredAt(it, c.position.pt(), bw, bh, w, h) }
                c.consume()
            }
            if (moved) model.liveEnded()
        }
    }) {
        val a = at(size.width.toDouble(), size.height.toDouble()) ?: return@Canvas
        val c = Offset(a.x.toFloat(), a.y.toFloat())
        drawCircle(Color.Black.copy(alpha = 0.55f), 11 * density, c, style = Stroke(4 * density))
        drawCircle(Theme.accent, 11 * density, c, style = Stroke(2 * density))
        drawRect(Theme.accent, Offset(c.x - density, c.y - 17 * density), Size(2 * density, 34 * density))
        drawRect(Theme.accent, Offset(c.x - 17 * density, c.y - density), Size(34 * density, 2 * density))
    }
}

/** The scale and the angle while the fingers move something. */
@Composable
fun BoxScope.MoveReadout(move: PreviewMove) {
    val (s, r) = move.readout ?: return
    Text("${(s * 100).roundToInt()}%   ${(r * 180 / PI).roundToInt()}°", color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 13.sp,
         modifier = Modifier.align(Alignment.TopCenter).padding(top = 10.dp).background(Theme.accent, RoundedCornerShape(50)).padding(horizontal = 10.dp, vertical = 5.dp))
}

/** A play / pause sign that pops and fades over the picture. */
class PlayPulseState { var n by mutableStateOf(0); var play by mutableStateOf(true); fun show(playing: Boolean) { play = playing; n++ } }

@Composable
fun BoxScope.PlayPulse(s: PlayPulseState) {
    if (s.n == 0) return
    val f = remember(s.n) { Animatable(0f) }
    LaunchedEffect(s.n) { f.animateTo(1f, tween(550)) }
    if (f.value >= 1f) return
    Box(Modifier.align(Alignment.Center).graphicsLayer { val k = 0.8f + 0.35f * f.value; scaleX = k; scaleY = k; alpha = 1 - f.value }
            .size(72.dp).background(Color.Black.copy(alpha = 0.45f), CircleShape), contentAlignment = Alignment.Center) {
        Icon(if (s.play) Icons.Filled.PlayArrow else Icons.Filled.Pause, null, tint = Color.White, modifier = Modifier.size(34.dp))
    }
}

/** Scrubbing on the picture while a panel is open: through the picked clip or Stack, else the whole video. */
class PreviewScrub {
    /** The stretch being scrubbed (a slim bar shows it). */
    var range by mutableStateOf<Pair<Double, Double>?>(null)
    var on by mutableStateOf(false)
    private var from = 0.0

    fun drag(model: EditorModel, dx: Double, width: Double, ended: Boolean, scrub: (Double) -> Unit) {
        val d = model.duration
        if (width <= 0 || d <= 0) return
        val (lo, hi) = model.selectedSpan ?: (0.0 to d)
        if (!on) { from = model.currentTime.coerceIn(lo, maxOf(lo, hi)); range = lo to hi; on = true }
        scrub(time(from, dx, width, lo, hi))
        if (ended) on = false
    }

    companion object {
        const val frame = 1.0 / 30
        /** The time under a finger moved `dx` of a picture `width` wide: the whole width is the whole stretch, on frames. */
        fun time(from: Double, dx: Double, width: Double, lo: Double, hi: Double): Double {
            val t = Math.round((from + dx / width * (hi - lo)) / frame) * frame
            return t.coerceIn(lo, maxOf(lo, hi - frame))
        }
    }
}

@Composable
fun BoxScope.ScrubBar(s: PreviewScrub, model: EditorModel, stage: PreviewStage) {
    val r = s.range ?: return
    val fade = remember { Animatable(1f) }
    LaunchedEffect(s.on) {
        if (s.on) fade.snapTo(1f) else { fade.animateTo(0f, tween(300, delayMillis = 500)); s.range = null }
    }
    val density = androidx.compose.ui.platform.LocalDensity.current
    val w = with(density) { minOf((stage.canvas.w * 0.7).toFloat().toDp(), 220.dp) }
    val below = with(density) { ((stage.area.h - stage.canvas.h) / 2).toFloat().toDp() }
    val f = ((model.currentTime - r.first) / maxOf(r.second - r.first, 0.001)).coerceIn(0.0, 1.0).toFloat()
    Box(Modifier.align(Alignment.BottomCenter).padding(bottom = below + 14.dp).graphicsLayer { alpha = fade.value }.width(w)
            .background(Color.Black.copy(alpha = 0.35f), RoundedCornerShape(50)).padding(6.dp)) {
        Box(Modifier.fillMaxWidth().height(4.dp).background(Color.White.copy(alpha = 0.25f), RoundedCornerShape(50)))
        Box(Modifier.fillMaxWidth(f.coerceAtLeast(0.02f)).height(4.dp).background(Theme.accent, RoundedCornerShape(50)))
    }
}

/** Before / after: hold the eye and every effect and adjustment is off in the preview; let go and they are back. */
@Composable
fun BoxScope.CompareEye(on: Boolean, hold: (Boolean) -> Unit) {
    val set by rememberUpdatedState(hold)
    Box(Modifier.align(Alignment.TopStart).padding(6.dp).size(40.dp)
            .background(if (on) Theme.accent else Color.Black.copy(alpha = 0.5f), CircleShape)
            .semantics { contentDescription = loc("Hold to see without effects") }
            .pointerInput(Unit) {
                awaitEachGesture {
                    awaitFirstDown().consume()
                    set(true)
                    try { while (true) { val e = awaitPointerEvent(); e.changes.forEach { it.consume() }; if (e.changes.none { it.pressed }) break } }
                    finally { set(false) }
                }
            }, contentAlignment = Alignment.Center) {
        Icon(if (on) Icons.Filled.VisibilityOff else Icons.Filled.Visibility, null, tint = if (on) Color.Black else Color.White, modifier = Modifier.size(20.dp))
    }
}
