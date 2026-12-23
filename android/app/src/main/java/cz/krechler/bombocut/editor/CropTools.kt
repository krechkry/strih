// The crop on the preview and its keyframes (iOS Preview.swift cropEditor + EditorView cropKeysRow, 1.4.1): the lime
// frame with its handles over the picture, snapping to the picture's edges and middle, and the folded Crop panel (one
// row of buttons, the timeline in view only to look at and scrub).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.KeyboardArrowUp
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.drawscope.clipRect
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.model.ClipMap
import cz.krechler.bombocut.model.CropEllipse
import cz.krechler.bombocut.model.CropKind
import cz.krechler.bombocut.model.CropPoint
import cz.krechler.bombocut.model.CropRect
import kotlin.math.abs
import kotlin.math.hypot

/** A line of the picture the crop snapped to: an edge (0 or 1) or the middle (0.5), across or down. */
data class CropSnapLine(val vertical: Boolean, val at: Double)

/** What a finger holds: a part of the rectangle, a side of the ellipse, a point of the curve, or the whole crop. */
sealed class CropGrab {
    data object Move : CropGrab()
    /** -1 left / top, 1 right / bottom, 0 not this way. */
    data class Edge(val x: Int, val y: Int) : CropGrab()
    data class Point(val k: Int) : CropGrab()
}

/** Dragging a crop, with snapping (iOS 1.4.1). Everything in parts of the picture; `rx` / `ry`: how far it snaps. */
object CropDrag {
    const val gap = 0.05

    /** The smallest shift (within reach) that puts one of the values on its target, and that target. */
    fun snap(pairs: List<Pair<Double, Double>>, reach: Double): Pair<Double, Double?> {
        var shift = 0.0; var line: Double? = null
        for ((v, t) in pairs) {
            val d = t - v
            if (abs(d) < reach && (line == null || abs(d) < abs(shift))) { shift = d; line = t }
        }
        return shift to line
    }

    fun moved(g: CropRect, part: CropGrab, dx: Double, dy: Double, rx: Double, ry: Double, aspect: Double): Pair<CropRect, List<CropSnapLine>> = when (g.kind) {
        CropKind.rect -> rect(g, part, dx, dy, rx, ry)
        CropKind.ellipse -> ellipse(g, part, dx, dy, rx, ry, aspect)
        CropKind.curve -> curve(g, part, dx, dy, rx, ry)
    }

    private fun rect(g: CropRect, part: CropGrab, dx: Double, dy: Double, rx: Double, ry: Double): Pair<CropRect, List<CropSnapLine>> {
        val lines = ArrayList<CropSnapLine>()
        if (part is CropGrab.Edge) {
            fun edge(v: Double, r: Double, vertical: Boolean): Double {
                val at = snap(listOf(v to 0.0, v to 0.5, v to 1.0), r).second ?: return v
                lines += CropSnapLine(vertical, at)
                return at
            }
            var n = g
            if (part.x < 0) n = n.copy(left = edge(g.left + dx, rx, true).coerceIn(0.0, 1 - n.right - gap))
            if (part.x > 0) n = n.copy(right = (1 - edge(1 - g.right + dx, rx, true)).coerceIn(0.0, 1 - n.left - gap))
            if (part.y < 0) n = n.copy(top = edge(g.top + dy, ry, false).coerceIn(0.0, 1 - n.bottom - gap))
            if (part.y > 0) n = n.copy(bottom = (1 - edge(1 - g.bottom + dy, ry, false)).coerceIn(0.0, 1 - n.top - gap))
            return n to lines
        }
        /** One way of a move: `lo` left before the crop, `hi` after it. */
        fun way(lo: Double, hi: Double, d: Double, r: Double, vertical: Boolean): Double {
            var m = d.coerceIn(-lo, hi)
            val a = lo + m; val b = 1 - (hi - m)
            val (s, at) = snap(listOf(a to 0.0, a to 0.5, b to 0.5, b to 1.0, (a + b) / 2 to 0.5), r)
            if (at != null && m + s >= -lo - 1e-9 && m + s <= hi + 1e-9) { m += s; lines += CropSnapLine(vertical, at) }
            return m
        }
        val mx = way(g.left, g.right, dx, rx, true); val my = way(g.top, g.bottom, dy, ry, false)
        return g.copy(left = g.left + mx, right = g.right - mx, top = g.top + my, bottom = g.bottom - my) to lines
    }

    private fun ellipse(g: CropRect, part: CropGrab, dx: Double, dy: Double, rx: Double, ry: Double, aspect: Double): Pair<CropRect, List<CropSnapLine>> {
        val e = g.ellipse(aspect)
        val lines = ArrayList<CropSnapLine>()
        if (part is CropGrab.Edge) {
            val across = part.x != 0
            val sign = if (across) part.x else part.y
            val mid = if (across) e.cx else e.cy
            var r = maxOf(0.02, (if (across) e.rx else e.ry) + sign * (if (across) dx else dy))
            val side = mid + sign * r
            val (s, at) = snap(listOf(side to 0.0, side to 0.5, side to 1.0), if (across) rx else ry)
            if (at != null && sign * (side + s - mid) >= 0.02) { r = sign * (side + s - mid); lines += CropSnapLine(across, at) }
            return g.copy(ellipse = if (across) e.copy(rx = r) else e.copy(ry = r)) to lines
        }
        var cx = (e.cx + dx).coerceIn(0.0, 1.0); var cy = (e.cy + dy).coerceIn(0.0, 1.0)
        // the middle to the picture's middle, the sides to its edges
        snap(listOf(cx to 0.5, cx - e.rx to 0.0, cx + e.rx to 1.0), rx).let { (s, at) -> if (at != null) { cx += s; lines += CropSnapLine(true, at) } }
        snap(listOf(cy to 0.5, cy - e.ry to 0.0, cy + e.ry to 1.0), ry).let { (s, at) -> if (at != null) { cy += s; lines += CropSnapLine(false, at) } }
        return g.copy(ellipse = e.copy(cx = cx, cy = cy)) to lines
    }

    private fun curve(g: CropRect, part: CropGrab, dx0: Double, dy0: Double, rx: Double, ry: Double): Pair<CropRect, List<CropSnapLine>> {
        if (g.points.isEmpty()) return g to emptyList()
        if (part is CropGrab.Point) return g.copy(points = g.points.mapIndexed { i, p -> if (i == part.k) p.copy(x = p.x + dx0, y = p.y + dy0) else p }) to emptyList()
        var dx = dx0; var dy = dy0
        val lines = ArrayList<CropSnapLine>()
        val x0 = g.points.minOf { it.x } + dx; val x1 = g.points.maxOf { it.x } + dx
        val y0 = g.points.minOf { it.y } + dy; val y1 = g.points.maxOf { it.y } + dy
        snap(listOf(x0 to 0.0, x1 to 1.0, (x0 + x1) / 2 to 0.5), rx).let { (s, at) -> if (at != null) { dx += s; lines += CropSnapLine(true, at) } }
        snap(listOf(y0 to 0.0, y1 to 1.0, (y0 + y1) / 2 to 0.5), ry).let { (s, at) -> if (at != null) { dy += s; lines += CropSnapLine(false, at) } }
        return g.copy(points = g.points.map { it.copy(x = it.x + dx, y = it.y + dy) }) to lines
    }
}

/** The picture the crop is on: its shape (for a first ellipse, round on it). */
private val EditorModel.croppedAspect: Double
    get() = if (selectedStack != null) project.canvas.aspect else cropLayer?.aspect ?: selectedIndex?.let { project.clips[it].aspect } ?: project.canvas.aspect

/**
 * The crop over the picture (iOS cropFrame, ellipseFrame): lime edges with handles, thirds to frame with and the whole
 * picture's outline. Edges and corners drag, inside moves it all, two fingers size an ellipse; it sticks lightly to the
 * picture's edges and middle. Works in the picture's own coordinates, so a turned or zoomed clip works too. One undo
 * step when the finger lifts. (The curve: CurveEditor.)
 */
@Composable
fun CropEditor(model: EditorModel) {
    val map = model.cropMap ?: return
    val c = model.editedCrop(model.shown) ?: CropRect()
    if (c.kind == CropKind.curve) return
    val aspect = model.croppedAspect
    var lines by remember { mutableStateOf(emptyList<CropSnapLine>()) }
    val haptic = LocalHapticFeedback.current
    val now by rememberUpdatedState(map)
    val crop by rememberUpdatedState(c)
    fun live(n: CropRect) = model.editLive { p -> model.cropChanged(p) { it.copy(left = n.left, top = n.top, right = n.right, bottom = n.bottom, ellipse = n.ellipse) } }
    Canvas(Modifier.fillMaxSize().semantics { contentDescription = loc("Crop") }.pointerInput(Unit) {
        val reachPx = 8 * density
        awaitEachGesture {
            val down = awaitFirstDown()
            val m = now; val g = crop
            val inv = ClipMap.inverse(m) ?: return@awaitEachGesture
            val W = size.width.toDouble(); val H = size.height.toDouble()
            fun source(o: Offset) = ClipMap.apply(inv, o.x / W - 0.5, o.y / H - 0.5)
            val grab = cropHandles(g, aspect, m, W, H, 12.0 * density).filter { (_, p) -> (p - down.position).getDistance() < 30 * density }
                .minByOrNull { (_, p) -> (p - down.position).getDistance() }?.first
                ?: if (cropHolds(g, aspect, source(down.position))) CropGrab.Move else null
            if (grab != null) down.consume()   // (what it leaves alone scrubs)
            // a few points on the screen along each of the picture's sides, so the pull feels the same at any size
            val rx = reachPx / maxOf(hypot(m[0] * W, m[3] * H), 1.0); val ry = reachPx / maxOf(hypot(m[1] * W, m[4] * H), 1.0)
            val a = source(down.position)
            var moved = false
            // two fingers size an ellipse, wherever on the picture they are
            var pinch: Pair<Float, CropEllipse>? = null
            while (true) {
                val ev = awaitPointerEvent()
                if (ev.changes.any { it.isConsumed }) break
                val on = ev.changes.filter { it.pressed }
                if (on.isEmpty()) { if (grab != null) ev.changes.forEach { it.consume() }; break }
                if (g.kind == CropKind.ellipse && (pinch != null || on.size > 1)) {
                    ev.changes.forEach { it.consume() }
                    if (on.size < 2) continue
                    val far = (on[1].position - on[0].position).getDistance()
                    val (far0, e) = pinch ?: (maxOf(far, 1f) to crop.ellipse(aspect)).also { pinch = it; lines = emptyList() }
                    moved = true
                    live(crop.copy(ellipse = e.copy(rx = (e.rx * far / far0).coerceIn(0.02, 2.0), ry = (e.ry * far / far0).coerceIn(0.02, 2.0))))
                    continue
                }
                val ch = on.firstOrNull { it.id == down.id } ?: continue
                val far = (ch.position - down.position).getDistance()
                if (grab == null) { if (far > 4 * density) break else continue }
                ch.consume()
                if (!moved && far < 2 * density) continue
                moved = true
                val q = source(ch.position)
                val (n, stuck) = CropDrag.moved(g, grab, q.first - a.first, q.second - a.second, rx, ry, aspect)
                if (stuck.any { it !in lines }) haptic.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
                lines = stuck
                live(n)
            }
            lines = emptyList()
            if (moved) model.liveEnded()
        }
    }) {
        val W = size.width.toDouble(); val H = size.height.toDouble()
        fun pt(x: Double, y: Double): Offset = ClipMap.apply(map, x, y).let { Offset(((it.first + 0.5) * W).toFloat(), ((it.second + 0.5) * H).toFloat()) }
        fun ring(pts: List<Pair<Double, Double>>) = Path().apply {
            pts.forEachIndexed { i, (x, y) -> pt(x, y).let { if (i == 0) moveTo(it.x, it.y) else lineTo(it.x, it.y) } }; close()
        }
        val outline = if (c.kind == CropKind.rect) c.rect.let { (x, y, w, h) -> listOf(x to y, x + w to y, x + w to y + h, x to y + h) }
            else c.ellipse(aspect).let { e -> (0 until 72).map { val t = it * Math.PI / 36; e.cx + e.rx * Math.cos(t) to e.cy + e.ry * Math.sin(t) } }
        fun dash(a: Float, b: Float) = PathEffect.dashPathEffect(floatArrayOf(a * density, b * density))
        // lines stay on the picture area (a zoomed or turned clip reaches far past it)
        clipRect {
            if (c.kind == CropKind.rect) {
                drawPath(ring(listOf(0.0 to 0.0, 1.0 to 0.0, 1.0 to 1.0, 0.0 to 1.0)), Color.White.copy(alpha = 0.35f), style = Stroke(density, pathEffect = dash(4f, 4f)))
                // thirds, to frame with
                val (x, y, w, h) = c.rect
                for (k in 1..2) {
                    drawLine(Color.White.copy(alpha = 0.3f), pt(x + w * k / 3, y), pt(x + w * k / 3, y + h), 0.75f * density)
                    drawLine(Color.White.copy(alpha = 0.3f), pt(x, y + h * k / 3), pt(x + w, y + h * k / 3), 0.75f * density)
                }
            }
            drawPath(ring(outline), Color.Black.copy(alpha = 0.4f), style = Stroke(4.5f * density))
            drawPath(ring(outline), Theme.accent, style = Stroke(2.5f * density))
            for (l in lines) drawLine(Theme.accent, if (l.vertical) pt(l.at, 0.0) else pt(0.0, l.at), if (l.vertical) pt(l.at, 1.0) else pt(1.0, l.at),
                                      strokeWidth = 1.5f * density, pathEffect = dash(6f, 4f))
        }
        for ((part, p) in cropHandles(c, aspect, map, W, H, 12.0 * density)) {
            val e = part as? CropGrab.Edge
            if (c.kind == CropKind.rect && e != null && (e.x == 0 || e.y == 0)) {
                // the sides: a bar along the edge, the corners a dot
                val s = if (e.x == 0) Size(30 * density, 8 * density) else Size(8 * density, 30 * density)
                val o = 1.5f * density
                drawRoundRect(Color.Black.copy(alpha = 0.45f), Offset(p.x - s.width / 2 - o, p.y - s.height / 2 - o), Size(s.width + 2 * o, s.height + 2 * o), CornerRadius(6 * density))
                drawRoundRect(Theme.accent, Offset(p.x - s.width / 2, p.y - s.height / 2), s, CornerRadius(4 * density))
            } else {
                drawCircle(Color.Black.copy(alpha = 0.45f), 10.5f * density, p)
                drawCircle(Theme.accent, 9 * density, p)
            }
        }
    }
}

/** The handles on the preview (pixels); one past the picture area stays on its border, where a finger can reach it, and
 *  a side's handle sits in the middle of the part of it that shows. */
fun cropHandles(c: CropRect, aspect: Double, m: DoubleArray, w: Double, h: Double, inset: Double): List<Pair<CropGrab, Offset>> {
    fun raw(x: Double, y: Double) = ClipMap.apply(m, x, y).let { (it.first + 0.5) * w to (it.second + 0.5) * h }
    val x1 = maxOf(inset, w - inset); val y1 = maxOf(inset, h - inset)
    fun inside(p: Pair<Double, Double>) = Offset(p.first.coerceIn(inset, x1).toFloat(), p.second.coerceIn(inset, y1).toFloat())
    fun side(a: Pair<Double, Double>, b: Pair<Double, Double>): Offset {
        var t0 = 0.0; var t1 = 1.0
        val dx = b.first - a.first; val dy = b.second - a.second
        for ((p, q) in listOf(-dx to a.first - inset, dx to x1 - a.first, -dy to a.second - inset, dy to y1 - a.second)) {
            if (abs(p) < 1e-6) { if (q < 0) { t0 = 1.0; t1 = 0.0 }; continue }
            if (p < 0) t0 = maxOf(t0, q / p) else t1 = minOf(t1, q / p)
        }
        val t = if (t0 <= t1) (t0 + t1) / 2 else 0.5
        return inside(a.first + dx * t to a.second + dy * t)
    }
    if (c.kind == CropKind.ellipse) return c.ellipse(aspect).let { e ->
        listOf(CropGrab.Edge(1, 0) to inside(raw(e.cx + e.rx, e.cy)), CropGrab.Edge(0, 1) to inside(raw(e.cx, e.cy + e.ry)),
               CropGrab.Edge(-1, 0) to inside(raw(e.cx - e.rx, e.cy)), CropGrab.Edge(0, -1) to inside(raw(e.cx, e.cy - e.ry)))
    }
    if (c.kind == CropKind.curve) return emptyList()
    val (x, y, rw, rh) = c.rect
    val tl = raw(x, y); val tr = raw(x + rw, y); val br = raw(x + rw, y + rh); val bl = raw(x, y + rh)
    return listOf(CropGrab.Edge(-1, -1) to inside(tl), CropGrab.Edge(1, -1) to inside(tr), CropGrab.Edge(1, 1) to inside(br), CropGrab.Edge(-1, 1) to inside(bl),
                  CropGrab.Edge(0, -1) to side(tl, tr), CropGrab.Edge(1, 0) to side(tr, br), CropGrab.Edge(0, 1) to side(br, bl), CropGrab.Edge(-1, 0) to side(bl, tl))
}

/** The spot (parts of the picture) is inside the crop, so a drag there moves all of it. */
private fun cropHolds(c: CropRect, aspect: Double, p: Pair<Double, Double>): Boolean = when (c.kind) {
    CropKind.rect -> { val (x, y, w, h) = c.rect; p.first in x..(x + w) && p.second in y..(y + h) }
    CropKind.ellipse -> c.ellipse(aspect).let { e -> hypot((p.first - e.cx) / maxOf(e.rx, 1e-4), (p.second - e.cy) / maxOf(e.ry, 1e-4)) <= 1 }
    CropKind.curve -> p.first in c.points.minOf { it.x }..c.points.maxOf { it.x } && p.second in c.points.minOf { it.y }..c.points.maxOf { it.y }
}

// MARK: Crop keyframes

/** The keyframe diamond with previous / next for what is picked (iOS PanelKeyBar). `added`: one was put in, not taken out. */
@Composable
fun KeyBar(model: EditorModel, seek: (Double) -> Unit, added: () -> Unit = {}) {
    if (!cz.krechler.bombocut.app.UIMode.isPro) return
    val here = model.anyKeyframeHere
    @Composable
    fun step(icon: String, dir: Int) {
        val to = model.keyframeStep(dir)
        Text(icon, color = Color.White.copy(alpha = if (to != null) 1f else 0.3f), fontWeight = FontWeight.Bold, fontSize = 22.sp, textAlign = TextAlign.Center,
             modifier = Modifier.size(38.dp).background(Theme.panel2, RoundedCornerShape(50)).clickable(enabled = to != null) { to?.let(seek) })
    }
    Row(Modifier.helperAnchor(HelperAnchor.panelKeys), horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.size(38.dp).helperAnchor(HelperAnchor.panelKeyHere, on = here).background(Theme.panel2, RoundedCornerShape(50))
                .clickable { model.toggleKeyframe(); if (!here) added() }
                .semantics { contentDescription = loc(if (here) "Delete keyframe" else "Add keyframe") }, contentAlignment = Alignment.Center) {
            Box(Modifier.size(13.dp).graphicsLayer { rotationZ = 45f }.background(if (here) Theme.accent else Color.Transparent)
                .border(2.dp, if (here) Theme.accent else Color.White))
        }
        step("‹", -1); step("›", 1)
    }
}

/** The folded Crop panel: keyframe and previous / next on the left, Crop (tap or swipe up for the whole panel) in the
 *  middle, undo / redo and the check on the right. The crop on the preview keeps working. */
@Composable
fun CropKeysRow(model: EditorModel, seek: (Double) -> Unit, unfold: () -> Unit, close: () -> Unit) {
    val up by rememberUpdatedState(unfold)
    Row(Modifier.fillMaxWidth().height(86.dp).background(Theme.panel, RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp))
            .pointerInput(Unit) {
                var dy = 0f
                detectVerticalDragGestures(onDragStart = { dy = 0f }, onDragEnd = { if (dy < -30 * density) up() }) { ch, d -> ch.consume(); dy += d }
            }.padding(start = 14.dp, end = 4.dp),
        verticalAlignment = Alignment.CenterVertically) {
        KeyBar(model, seek)
        Spacer(Modifier.weight(1f))
        Column(Modifier.clickable(onClick = unfold).semantics { contentDescription = loc("Show all crop settings") }.padding(horizontal = 8.dp, vertical = 6.dp),
               horizontalAlignment = Alignment.CenterHorizontally) {
            Icon(Icons.Filled.KeyboardArrowUp, null, tint = Color.White, modifier = Modifier.size(18.dp))
            Text(loc("Crop"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 14.sp, maxLines = 1)
        }
        Spacer(Modifier.weight(1f))
        IconButton({ model.undo() }, Modifier.size(40.dp), enabled = model.canUndo) { Icon(Icons.AutoMirrored.Filled.Undo, loc("Undo"), tint = if (model.canUndo) Color.White else Theme.muted) }
        IconButton({ model.redo() }, Modifier.size(40.dp), enabled = model.canRedo) { Icon(Icons.AutoMirrored.Filled.Redo, loc("Redo"), tint = if (model.canRedo) Color.White else Theme.muted) }
        IconButton(close, Modifier.size(40.dp)) { Icon(Icons.Filled.Check, loc("Done"), tint = Theme.accent) }
    }
}

/** Over the timeline while the Crop panel is folded: it is only to look at. A drag moves the playhead (it sticks to
 *  keyframes as it passes), two fingers zoom, nothing on it can be picked, moved or trimmed. */
@Composable
fun TimelineViewOnly(model: EditorModel, tl: TimelineState, scrub: (Double) -> Unit, modifier: Modifier) {
    val go by rememberUpdatedState(scrub)
    var free by remember { mutableStateOf(model.currentTime) }
    Box(modifier.pointerInput(Unit) {
        detectTransformGestures { _, pan, zoom, _ ->
            if (zoom != 1f) tl.pxPerSec = (tl.pxPerSec * zoom).coerceIn(TimelineTouch.minZoom, TimelineTouch.maxZoom)
            if (pan.x != 0f) {
                // the finger's own place (the playhead may sit on a keyframe a bit off it)
                if (abs(free - model.currentTime) > 12.0 / tl.pxPerSec) free = model.currentTime
                free = (free - pan.x / (tl.pxPerSec * density)).coerceIn(0.0, model.duration)
                go(stuckToKey(free, model.selectedKeyframeTimes, 6.0 / tl.pxPerSec))
            }
        }
    })
}

/** `t`, or the keyframe within `reach` of it. */
fun stuckToKey(t: Double, keys: List<Double>, reach: Double): Double = keys.minByOrNull { abs(it - t) }?.takeIf { abs(it - t) < reach } ?: t
