// Crop > Curve on the preview (iOS 1.5.2 30, Preview.swift curveFrame). Tap: an open outline gets the next point after
// the last one, a tap on its first point closes it; a closed one gets a point where its line was tapped. Draw (the
// switch in the panel): one finger around something draws the whole outline, closed when the finger lifts. Points: a
// drag inside the closed shape moves it all. Either way a point can be dragged, double tap one to remove it.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.ClipMap
import cz.krechler.bombocut.model.CropCurve
import cz.krechler.bombocut.model.CropPoint
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.CurveMask
import cz.krechler.bombocut.model.Defaults
import kotlin.math.hypot

/** Curve: one finger draws the outline (true) or moves the shape (false, Points); remembered (iOS curveDraws). */
object CurveTool {
    private var state by mutableStateOf<Boolean?>(null)
    var draws: Boolean get() = state ?: Defaults.curveDraws; set(v) { state = v; Defaults.curveDraws = v }

    /** What to do now (iOS curveHint). */
    fun hint(c: CropRect): String = when {
        c.points.size >= 3 && !c.closed -> "Tap the next point. Tap the first point to close the mask."
        draws && c.points.size < 3 -> "Draw around what you want to keep with one finger, or tap the video point by point."
        draws -> "Draw again to start over. Drag a point to adjust it, tap the line to add one, double tap one to remove it."
        c.points.size < 3 -> "Tap the video point by point around what you want to keep, then tap the first point to close it."
        else -> "Drag a point to adjust it, tap the line to add one, double tap one to remove it. Drag inside to move it all."
    }
}

// MARK: What the fingers do to the outline (points as parts of the picture)

fun CropRect.tapped(t: CurveMask.Tap, at: CropPoint): CropRect = when (t) {
    CurveMask.Tap.Append -> copy(points = points + at, closed = false)
    CurveMask.Tap.Close -> copy(closed = true)
    is CurveMask.Tap.Insert -> copy(points = points.toMutableList().also { it.add(minOf(t.at, points.size), at) })
    CurveMask.Tap.None -> this
}

/** Under three points the outline is open again. */
fun CropRect.without(k: Int): CropRect = points.filterIndexed { i, _ -> i != k }.let { copy(points = it, closed = closed && it.size >= 3) }

/** The spot is inside the closed outline (even-odd over its polygon). */
fun insideCurve(p: Pair<Double, Double>, poly: List<Pair<Double, Double>>): Boolean {
    var on = false
    for (i in poly.indices) {
        val (ax, ay) = poly[i]; val (bx, by) = poly[(i + 1) % poly.size]
        if ((ay > p.second) != (by > p.second) && p.first < (bx - ax) * (p.second - ay) / (by - ay) + ax) on = !on
    }
    return on
}

/** Fills the whole preview area: a zoomed picture reaches past the canvas, and points can sit beside it. */
@Composable
fun CurveEditor(model: EditorModel, stage: PreviewStage) {
    val map = model.cropMap ?: return
    val c = model.editedCrop(model.shown) ?: CropRect()
    val m by rememberUpdatedState(map); val crop by rememberUpdatedState(c)
    val stroke = remember { mutableStateListOf<Offset>() }
    var lines by remember { mutableStateOf(emptyList<CropSnapLine>()) }
    val haptic = LocalHapticFeedback.current

    /** A point of the picture on the preview area (pixels), and back. */
    fun shown(p: Pair<Double, Double>): Offset {
        val q = ClipMap.apply(m, p.first, p.second)
        return Offset((stage.area.w / 2 + stage.offset.x + q.first * stage.canvas.w * stage.zoom).toFloat(), (stage.area.h / 2 + stage.offset.y + q.second * stage.canvas.h * stage.zoom).toFloat())
    }
    fun source(o: Offset): CropPoint {
        val inv = ClipMap.inverse(m) ?: return CropPoint(0.5, 0.5)
        val q = ClipMap.apply(inv, (o.x - stage.area.w / 2 - stage.offset.x) / (stage.canvas.w * stage.zoom), (o.y - stage.area.h / 2 - stage.offset.y) / (stage.canvas.h * stage.zoom))
        return CropPoint(q.first.coerceIn(-0.5, 1.5), q.second.coerceIn(-0.5, 1.5))
    }
    fun live(n: CropRect) = model.editLive { p -> model.cropChanged(p) { it.copy(points = n.points, closed = n.closed) } }

    Canvas(Modifier.fillMaxSize().semantics { contentDescription = loc("Curve") }.pointerInput(Unit) {
        /** The point under the finger. */
        fun pointAt(o: Offset): Int? = crop.points.indices.map { it to (shown(crop.points[it].x to crop.points[it].y) - o).getDistance() }
            .filter { it.second < 20 * density }.minByOrNull { it.second }?.first

        /** From the first finger to the last one lifting: where it tapped, null when it was anything else. */
        suspend fun AwaitPointerEventScope.one(down: PointerInputChange, k: Int?): Offset? {
            val g = crop
            val draws = CurveTool.draws
            val poly = CropCurve.outline(g.points.map { shown(it.x to it.y).let { o -> o.x.toDouble() to o.y.toDouble() } }, choppy = g.choppy)
            val whole = k == null && !draws && g.points.size >= 3 && insideCurve(down.position.x.toDouble() to down.position.y.toDouble(), poly)
            if (k != null || draws || whole) down.consume()   // (beside the shape: Points leaves the finger to the scrub)
            val a = source(down.position)
            val slop = (if (k != null) 2 else if (draws) 6 else 8) * density
            var moving = false; var spoiled = false
            fun end() { lines = emptyList(); if (moving && (k != null || whole)) model.liveEnded() }
            try {
                while (true) {
                    val ev = awaitPointerEvent()
                    val ch = ev.changes.firstOrNull { it.id == down.id } ?: ev.changes.first()
                    // two fingers look closer: this was no mask, even after one of them lifts again
                    if (ev.changes.any { it.isConsumed } || ev.changes.count { it.pressed } > 1) { spoiled = true; stroke.clear() }
                    if (ev.changes.none { it.pressed }) {
                        if (spoiled) return null
                        if (!moving) { val quick = ch.uptimeMillis - down.uptimeMillis < 350 || down.isConsumed; if (quick) ch.consume(); return down.position.takeIf { quick } }
                        ch.consume()
                        if (k == null && draws) {
                            val made = CurveMask.outline(stroke.map { it.x / density.toDouble() to it.y / density.toDouble() })
                            if (made != null) {
                                val pts = made.map { source(Offset((it.first * density).toFloat(), (it.second * density).toFloat())) }
                                model.setCrop { it.copy(points = pts, closed = true) }
                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                            }
                        }
                        return null
                    }
                    if (spoiled) continue
                    if (!moving) {
                        if ((ch.position - down.position).getDistance() < slop) continue
                        if (k == null && !draws && !whole) return null
                        moving = true
                        if (k == null && draws) stroke.add(down.position)
                    }
                    ch.consume()
                    val q = source(ch.position)
                    when {
                        k != null -> live(g.copy(points = g.points.mapIndexed { i, p -> if (i == k) p.copy(x = p.x + q.x - a.x, y = p.y + q.y - a.y) else p }))
                        draws -> stroke.add(ch.position)
                        else -> {
                            // the shape's sides and middle stick to the picture's edges and middle
                            val o = shown(0.0 to 0.0); val px = shown(1.0 to 0.0) - o; val py = shown(0.0 to 1.0) - o
                            val (n, on) = CropDrag.moved(g, CropGrab.Move, q.x - a.x, q.y - a.y, 8.0 * density / maxOf(px.getDistance(), 1f), 8.0 * density / maxOf(py.getDistance(), 1f), 1.0)
                            if (on.any { it !in lines }) haptic.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
                            lines = on
                            live(n)
                        }
                    }
                }
            } finally { stroke.clear(); end() }
        }

        awaitEachGesture {
            var down = awaitFirstDown()
            while (true) {
                val k = pointAt(down.position)
                val at = one(down, k) ?: return@awaitEachGesture
                if (k == null) {
                    val pts = crop.points.map { p -> shown(p.x to p.y).let { it.x / density.toDouble() to it.y / density.toDouble() } }
                    val t = CurveMask.tap(at.x / density.toDouble() to at.y / density.toDouble(), pts, crop.closed)
                    if (t == CurveMask.Tap.None) return@awaitEachGesture
                    val spot = source(at)
                    model.setCrop { it.tapped(t, spot) }
                    haptic.performHapticFeedback(if (t == CurveMask.Tap.Close) HapticFeedbackType.LongPress else HapticFeedbackType.ContextClick)
                    return@awaitEachGesture
                }
                // a point: twice takes it away, once on the first one of an open outline finishes it
                val next = withTimeoutOrNull(260) { awaitFirstDown() }
                if (next != null && pointAt(next.position) == k) {
                    if (one(next, k) != null) { model.setCrop { it.without(k) }; haptic.performHapticFeedback(HapticFeedbackType.ContextClick) }
                    return@awaitEachGesture
                }
                if (k == 0 && !crop.closed && crop.points.size >= 3) {
                    model.setCrop { it.copy(closed = true) }; haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                }
                down = next ?: return@awaitEachGesture
            }
        }
    }) {
        val pts = c.points.map { shown(it.x to it.y) }
        val open = !c.closed && pts.size >= 2
        fun dash(a: Float, b: Float) = PathEffect.dashPathEffect(floatArrayOf(a * density, b * density))
        fun path(p: List<Offset>, close: Boolean) = Path().apply { p.forEachIndexed { i, o -> if (i == 0) moveTo(o.x, o.y) else lineTo(o.x, o.y) }; if (close) close() }
        if (pts.size >= 2) {
            val line = CropCurve.outline(pts.map { it.x.toDouble() to it.y.toDouble() }, choppy = c.choppy, open = open).map { Offset(it.first.toFloat(), it.second.toFloat()) }
            drawPath(path(line, close = !open), Color.Black.copy(alpha = 0.35f), style = Stroke(4.5f * density))
            drawPath(path(line, close = !open), Theme.accent, style = Stroke(2.5f * density, pathEffect = if (pts.size < 3) dash(6f, 4f) else null))
            // where the mask closes: tap the first point to finish the outline
            if (open && pts.size >= 3) drawLine(Theme.accent.copy(alpha = 0.6f), pts.last(), pts[0], 1.5f * density, pathEffect = dash(4f, 5f))
        }
        if (stroke.size >= 2) drawPath(path(stroke, false), Theme.accent, style = Stroke(3 * density, cap = StrokeCap.Round, join = StrokeJoin.Round))
        for (l in lines) drawLine(Theme.accent, shown(if (l.vertical) l.at to 0.0 else 0.0 to l.at), shown(if (l.vertical) l.at to 1.0 else 1.0 to l.at), 1.5f * density, pathEffect = dash(6f, 4f))
        val faint = if (stroke.isEmpty()) 1f else 0.35f
        pts.forEachIndexed { k, p ->
            val first = k == 0 && open && pts.size >= 3
            val r = (if (first) 11 else 8) * density
            if (first) drawCircle(Theme.accent.copy(alpha = 0.7f * faint), 16 * density, p, style = Stroke(2 * density))
            drawCircle(Color.Black.copy(alpha = 0.45f * faint), r + 1.2f * density, p)
            drawCircle((if (k == 0) Theme.accent else Color.White).copy(alpha = faint), r, p)
        }
    }
}
