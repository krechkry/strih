// Ported from Bombocut/Editor/Preview.swift (iOS 1.4): the tools a panel draws over the picture. AutoZoom's two
// framings over the unzoomed picture (drag the lime one to move it, its corner to choose how close, tap the dashed
// one's label to set that framing instead), the subject's lime outline while the Mask panel is open, and the tracked box
// while the Track panel is open.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Rect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.SubjectMasks
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.ClipMap
import cz.krechler.bombocut.model.ClipTransform
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

object ZoomFrames {
    /** What a framing shows on the unzoomed picture, canvas fractions [left, top, width, height] (iOS zoomWindow). */
    fun window(f: AutoZoom.Framing, t: ClipTransform): DoubleArray {
        val k = maxOf(f.zoom, 0.05)
        val cx = 0.5 + t.x + f.x - t.x / k
        val cy = 0.5 + t.y + f.y - t.y / k
        return doubleArrayOf(cx - 0.5 / k, cy - 0.5 / k, 1 / k, 1 / k)
    }

    /** The framing whose window is centered on (cx, cy) (canvas fractions) at `zoom` (iOS zoomFraming). */
    fun framing(cx: Double, cy: Double, zoom: Double, t: ClipTransform): AutoZoom.Framing =
        AutoZoom.Framing(zoom, cx - 0.5 - t.x + t.x / zoom, cy - 0.5 - t.y + t.y / zoom)

    /** Moving a window: an edge near a canvas edge, or its middle near the canvas middle, snaps there (iOS snapZoomMove). */
    fun snapMove(f: AutoZoom.Framing, t: ClipTransform, reachX: Double, reachY: Double): Pair<AutoZoom.Framing, Set<SnapGuide>> {
        val r = window(f, t)
        fun snap(cands: List<Pair<Double, SnapGuide>>, reach: Double) = cands.filter { kotlin.math.abs(it.first) < reach }.minByOrNull { kotlin.math.abs(it.first) }
        val sx = snap(listOf(-r[0] to SnapGuide.left, 1 - (r[0] + r[2]) to SnapGuide.right, 0.5 - (r[0] + r[2] / 2) to SnapGuide.centerX), reachX)
        val sy = snap(listOf(-r[1] to SnapGuide.top, 1 - (r[1] + r[3]) to SnapGuide.bottom, 0.5 - (r[1] + r[3] / 2) to SnapGuide.centerY), reachY)
        return f.copy(x = f.x + (sx?.first ?: 0.0), y = f.y + (sy?.first ?: 0.0)) to setOfNotNull(sx?.second, sy?.second)
    }

    /** Resizing a window around its middle (cx, cy): the edge closest to a canvas edge lands on it (iOS snapZoomSize). */
    fun snapSize(zoom: Double, cx: Double, cy: Double, reachX: Double, reachY: Double): Pair<Double, Set<SnapGuide>> {
        val half = 0.5 / zoom
        class Edge(val off: Double, val zoom: Double, val guide: SnapGuide)
        val options = ArrayList<Edge>()
        // (how far that edge is from its canvas edge in snap reaches, the zoom that puts it there)
        if (cx > 0.003) options += Edge(kotlin.math.abs(cx - half) / reachX, 0.5 / cx, SnapGuide.left)
        if (1 - cx > 0.003) options += Edge(kotlin.math.abs(1 - cx - half) / reachX, 0.5 / (1 - cx), SnapGuide.right)
        if (cy > 0.003) options += Edge(kotlin.math.abs(cy - half) / reachY, 0.5 / cy, SnapGuide.top)
        if (1 - cy > 0.003) options += Edge(kotlin.math.abs(1 - cy - half) / reachY, 0.5 / (1 - cy), SnapGuide.bottom)
        val n = options.filter { it.off < 1 && it.zoom in 1.0..4.0 }.minByOrNull { it.off } ?: return zoom to emptySet()
        return n.zoom to setOf(n.guide)
    }

    /** The zoom for a corner dragged to (qx, qy) around the window's middle (cx, cy), canvas fractions; 1...4. */
    fun zoomFor(cx: Double, cy: Double, qx: Double, qy: Double): Double? {
        val zs = listOfNotNull((qx - cx).takeIf { it > 0.005 }?.let { 0.5 / it }, (qy - cy).takeIf { it > 0.005 }?.let { 0.5 / it })
        if (zs.isEmpty()) return null
        return (zs.sum() / zs.size).coerceIn(1.0, 4.0)
    }
}

/** The transform the AutoZoom works from at the playhead: the picked layer's, Stack's or clip's; null away from it. */
private val EditorModel.zoomBase: ClipTransform?
    get() {
        val p = shown
        autoZoomLayer?.let { o -> return if (currentTime >= o.start - 0.001 && currentTime <= o.end + 0.001) p.pinnedTransform(o, currentTime) else null }
        selectedStack?.let { return stackTransformNow ?: it.look(0.0).transform }
        val i = selectedIndex ?: return null
        val c = p.clips.getOrNull(i) ?: return null
        val at = currentTime - p.clipStarts[i]
        if (at < -0.05 || at > c.duration + 0.05) return null
        return c.look(c.retime.source(at.coerceIn(0.0, c.duration))).transform
    }

/** AutoZoom's framings on the preview (iOS zoomFrames): the lime one is being set (drag it, its corner says how close),
 *  the dashed one's label switches to it, arrows say which way it goes. */
@Composable
fun AutoZoomFrames(model: EditorModel) {
    val z = model.editedAutoZoom ?: return
    val t = model.zoomBase ?: return
    val end = model.autoZoomEditsEnd
    val cur by rememberUpdatedState(if (end) z.end else z.start)
    val base by rememberUpdatedState(t)
    val other = if (end) z.start else z.end
    val lime = Theme.accent
    val haptic = LocalHapticFeedback.current
    var guides by remember { mutableStateOf(emptySet<SnapGuide>()) }
    fun lines(g: Set<SnapGuide>) { if ((g - guides).isNotEmpty()) haptic.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick); guides = g }
    BoxWithConstraints(Modifier.fillMaxSize().pointerInput(end) {
        awaitEachGesture {
            val d = awaitFirstDown()
            val W = size.width.toDouble(); val H = size.height.toDouble()
            val f0 = cur; val tr = base
            val r = ZoomFrames.window(f0, tr)
            val right = (r[0] + r[2]) * W; val bottom = (r[1] + r[3]) * H
            val corner = kotlin.math.hypot(d.position.x - right, d.position.y - bottom) < 23 * density
            val inside = d.position.x >= r[0] * W && d.position.x <= right && d.position.y >= r[1] * H && d.position.y <= bottom
            // (a tap anywhere is Play, like on the rest of the picture)
            if (!corner && !inside) return@awaitEachGesture
            var moved = false
            while (true) {
                val ev = awaitPointerEvent()
                val c = ev.changes.firstOrNull { it.id == d.id } ?: ev.changes.first()
                if (c.isConsumed) break
                val dx = (c.position.x - d.position.x) / W; val dy = (c.position.y - d.position.y) / H
                if (!moved && (c.position - d.position).getDistance() > (if (corner) 2 * density else viewConfiguration.touchSlop)) moved = true
                if (moved) {
                    val rx = 8 * density / W; val ry = 8 * density / H
                    if (corner) {
                        val cx = r[0] + r[2] / 2; val cy = r[1] + r[3] / 2
                        ZoomFrames.zoomFor(cx, cy, r[0] + r[2] + dx, r[1] + r[3] + dy)?.let { raw ->
                            val (zoom, g) = ZoomFrames.snapSize(raw, cx, cy, rx, ry)
                            lines(g)
                            model.editAutoZoomLive(end) { ZoomFrames.framing(cx, cy, zoom, tr) }
                        }
                    } else {
                        val (n, g) = ZoomFrames.snapMove(f0.copy(x = f0.x + dx, y = f0.y + dy), tr, rx, ry)
                        lines(g)
                        model.editAutoZoomLive(end) { n }
                    }
                    ev.changes.forEach { it.consume() }
                }
                if (!c.pressed) break
            }
            guides = emptySet()
            if (moved) model.liveEnded()
        }
    }) {
        val W = constraints.maxWidth.toFloat(); val H = constraints.maxHeight.toFloat()
        fun rectOf(f: AutoZoom.Framing): Rect { val r = ZoomFrames.window(f, t); return Rect(Offset((r[0] * W).toFloat(), (r[1] * H).toFloat()), Size((r[2] * W).toFloat(), (r[3] * H).toFloat())) }
        val cs = rectOf(cur); val os = rectOf(other)
        Canvas(Modifier.fillMaxSize()) {
            // outside the framing being set: dimmed
            drawPath(Path().apply {
                fillType = PathFillType.EvenOdd
                addRect(Rect(minOf(0f, cs.left, os.left), minOf(0f, cs.top, os.top), maxOf(W, cs.right, os.right), maxOf(H, cs.bottom, os.bottom)).inflate(400 * density))
                addRoundRect(androidx.compose.ui.geometry.RoundRect(cs, CornerRadius(8 * density)))
            }, Color.Black.copy(alpha = 0.42f))
            // which way it goes: from each corner of the first framing to the same corner of the last
            val a = if (end) os else cs; val b = if (end) cs else os
            val way = Path().apply {
                for ((s0, e0) in listOf(a.topLeft to b.topLeft, a.topRight to b.topRight, a.bottomRight to b.bottomRight, a.bottomLeft to b.bottomLeft)) {
                    val v = e0 - s0; val len = v.getDistance()
                    if (len <= 18 * density) continue
                    val u = v / len; val e1 = e0 - u * (8 * density); val s1 = s0 + u * (8 * density); val k = e1 - u * (7 * density)
                    val n = Offset(-u.y, u.x) * (4 * density)
                    moveTo(s1.x, s1.y); lineTo(e1.x, e1.y); moveTo((k + n).x, (k + n).y); lineTo(e1.x, e1.y); lineTo((k - n).x, (k - n).y)
                }
            }
            drawPath(way, lime.copy(alpha = 0.7f), style = Stroke(2 * density, cap = StrokeCap.Round, join = StrokeJoin.Round))
            drawSnapGuides(guides)
            drawRoundRect(Color.White.copy(alpha = 0.85f), os.topLeft, os.size, CornerRadius(8 * density),
                          style = Stroke(1.5f * density, pathEffect = PathEffect.dashPathEffect(floatArrayOf(6 * density, 5 * density))))
            drawRoundRect(lime, cs.topLeft, cs.size, CornerRadius(8 * density), style = Stroke(2.5f * density))
            // the corner: how close
            val q = cs.bottomRight; val arm = 4.5f * density; val head = 4 * density
            drawCircle(Color.Black.copy(alpha = 0.3f), 14.5f * density, q)
            drawCircle(lime, 13 * density, q)
            drawPath(Path().apply {
                moveTo(q.x - arm, q.y - arm); lineTo(q.x + arm, q.y + arm)
                moveTo(q.x - arm + head, q.y - arm); lineTo(q.x - arm, q.y - arm); lineTo(q.x - arm, q.y - arm + head)
                moveTo(q.x + arm - head, q.y + arm); lineTo(q.x + arm, q.y + arm); lineTo(q.x + arm, q.y + arm - head)
            }, Color.Black, style = Stroke(1.8f * density, cap = StrokeCap.Round, join = StrokeJoin.Round))
        }
        val d = LocalDensity.current.density
        @Composable
        fun pill(title: String, color: Color, x: Float, y: Float, tap: (() -> Unit)?) =
            Box(Modifier.offset { IntOffset((x - 8 * d).toInt(), (y - 8 * d).toInt()) }
                    .then(if (tap != null) Modifier.clickable(interactionSource = null, indication = null, onClick = tap) else Modifier).padding(8.dp)) {
                Text(loc(title).uppercase(), color = Color.Black, fontWeight = FontWeight.Black, fontSize = 11.sp, maxLines = 1,
                     modifier = Modifier.background(color, RoundedCornerShape(50)).padding(horizontal = 8.dp, vertical = 2.dp))
            }
        pill(if (end) "End" else "Start", lime, cs.left + 8 * d, cs.top + 8 * d, null)
        // (when both framings start at the same corner, the other label sits just under this one)
        val stacked = kotlin.math.abs(os.left - cs.left) < 70 * d && kotlin.math.abs(os.top - cs.top) < 30 * d
        pill(if (end) "Start" else "End", Color.White, os.left + 8 * d, if (stacked) cs.top + 36 * d else os.top + 8 * d) { model.autoZoomEditsEnd = !end }
    }
}

/** The subject's lime outline while the Mask panel is open (iOS maskOutline), redrawn when the frame or the mask changes. */
@Composable
fun MaskOutline(model: EditorModel) {
    val p = model.project
    val t = model.currentTime
    var img by remember { mutableStateOf<ImageBitmap?>(null) }
    val made = SubjectMasks.made
    LaunchedEffect(p.clips, p.stacks, p.canvas, made, Math.round(t * 30)) {
        val mh = 360
        val mw = maxOf(1, Math.round(mh * p.canvas.aspect).toInt())
        img = withContext(Dispatchers.Default) {
            val m = SubjectMasks.onCanvas(p, t, mw, mh)?.first ?: return@withContext null
            val px = IntArray(mw * mh)
            val lime = android.graphics.Color.argb(255, (Theme.accent.red * 255).toInt(), (Theme.accent.green * 255).toInt(), (Theme.accent.blue * 255).toInt())
            for (y in 0 until mh) for (x in 0 until mw) {
                val on = m[y * mw + x] >= 0.5f
                if (!on) continue
                val edge = x == 0 || y == 0 || x == mw - 1 || y == mh - 1 ||
                    m[y * mw + x - 1] < 0.5f || m[y * mw + x + 1] < 0.5f || m[(y - 1) * mw + x] < 0.5f || m[(y + 1) * mw + x] < 0.5f
                if (edge) px[y * mw + x] = lime
            }
            android.graphics.Bitmap.createBitmap(px, mw, mh, android.graphics.Bitmap.Config.ARGB_8888).asImageBitmap()
        }
    }
    val b = img ?: return
    Canvas(Modifier.fillMaxSize()) {
        drawImage(b, srcSize = IntSize(b.width, b.height), dstSize = IntSize(size.width.toInt(), size.height.toInt()))
    }
}

/** The tracked subject's box on the preview while the Track panel is open (iOS trackPanelOpen). */
@Composable
fun TrackedBox(model: EditorModel) {
    val p = model.project
    val now = model.currentTime
    val box: DoubleArray = model.selectedStack?.let { st ->
        val tr = st.tracking ?: return
        val (a, _) = p.stackTime(st) ?: return
        val s = tr.samples.minByOrNull { kotlin.math.abs(it.t - (now - a)) } ?: return
        doubleArrayOf(s.x - s.w / 2, s.y - s.h / 2, s.x + s.w / 2, s.y + s.h / 2)
    } ?: run {
        val i = model.selectedIndex ?: return
        val c = p.clips[i]
        val tr = c.tracking ?: return
        val src = c.retime.source((now - p.clipStarts[i]).coerceIn(0.0, c.duration))
        val s = tr.samples.minByOrNull { kotlin.math.abs(it.t - src) } ?: return
        val m = ClipMap.map(c, src, p.canvas.aspect)
        val a = ClipMap.apply(m, s.x - s.w / 2, s.y - s.h / 2); val b = ClipMap.apply(m, s.x + s.w / 2, s.y + s.h / 2)
        doubleArrayOf(minOf(a.first, b.first) + 0.5, minOf(a.second, b.second) + 0.5, maxOf(a.first, b.first) + 0.5, maxOf(a.second, b.second) + 0.5)
    }
    Canvas(Modifier.fillMaxSize()) {
        drawRoundRect(Theme.accent, Offset((box[0] * size.width).toFloat(), (box[1] * size.height).toFloat()),
                      Size(((box[2] - box[0]) * size.width).toFloat(), ((box[3] - box[1]) * size.height).toFloat()),
                      CornerRadius(6 * density), style = Stroke(2.5f * density))
    }
}

/**
 * Captions > Style > Layout: a finger on the captions moves them, a pinch sizes them (iOS captionDragBegan / Changed,
 * captionPinchChanged). One undo step a gesture; the middle snaps to the center line. A touch away from them does nothing.
 */
@Composable
fun CaptionDrag(model: EditorModel, stage: PreviewStage) {
    androidx.compose.foundation.layout.Box(Modifier.fillMaxSize().pointerInput(Unit) {
        awaitEachGesture {
            val down = awaitFirstDown(requireUnconsumed = false)
            val w = size.width.toFloat(); val h = size.height.toFloat()
            val short = minOf(w, h)
            val now = model.currentTime
            // the captions under the finger: their lines' band, the whole width (they are centered); the active track
            // first, then any other one showing now (it becomes the active one)
            fun band(st: cz.krechler.bombocut.model.CaptionStyle) =
                maxOf(28.dp.toPx(), (st.size * short * st.lines * 1.35 / 2).toFloat() + 14.dp.toPx())
            val tracks = model.project.captionTracks
            val order = listOf(model.project.activeCaption) + tracks.indices.filter { it != model.project.activeCaption }
            val k = order.firstOrNull { i ->
                val c = tracks.getOrNull(i) ?: return@firstOrNull false
                !c.isOff && c.cue(now) != null && kotlin.math.abs(down.position.y - (c.style.y * h).toFloat()) <= band(c.style)
            } ?: return@awaitEachGesture
            val st0 = tracks[k].style
            down.consume()
            stage.held = true   // a pinch sizes the captions, not the view
            var dx = 0f; var dy = 0f; var zoom = 1f
            var moved = false
            do {
                val ev = awaitPointerEvent()
                val pan = ev.calculatePan(); dx += pan.x; dy += pan.y
                zoom *= ev.calculateZoom()
                // a tap changes nothing (no snap, no undo step); it counts once the finger really moves
                if (!moved && kotlin.math.hypot(dx, dy) < viewConfiguration.touchSlop && kotlin.math.abs(zoom - 1f) < 0.03f) {
                    ev.changes.forEach { it.consume() }; continue
                }
                moved = true
                var x = st0.x + dx / w
                if (kotlin.math.abs(x) < 0.015) x = 0.0   // snaps to the middle
                val y = (st0.y + dy / h).coerceIn(0.02, 0.98)
                val size = (st0.size * zoom).coerceIn(0.02, 0.3)
                model.editLive { p ->
                    val tr = p.captionTracks.toMutableList()
                    tr.getOrNull(k)?.let { tr[k] = it.copy(style = it.style.copy(x = x, y = y, size = size)) }
                    // the grabbed track becomes the active one in the same undo step
                    p.copy(captionTracks = tr, activeCaption = k)
                }
                ev.changes.forEach { it.consume() }
            } while (ev.changes.any { it.pressed })
            stage.held = false
            if (moved) model.liveEnded()
        }
    })
}
