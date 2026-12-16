// Ported from Bombocut/Editor/Preview.swift (iOS 1.4): the tools a panel draws over the picture. AutoZoom's two
// framings over the unzoomed picture (drag the lime one to move it, its corner to choose how close, tap the dashed
// one to set that framing instead), the subject's lime outline while the Mask panel is open, and the tracked box
// while the Track panel is open.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.calculatePan
import androidx.compose.foundation.gestures.calculateZoom
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.unit.IntSize
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.Theme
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

    /** Moving a window: an edge near a canvas edge, or its middle near the canvas middle, snaps there. */
    fun snapMove(f: AutoZoom.Framing, t: ClipTransform, reachX: Double, reachY: Double): AutoZoom.Framing {
        val r = window(f, t)
        fun snap(cands: List<Double>, reach: Double): Double = cands.filter { kotlin.math.abs(it) < reach }.minByOrNull { kotlin.math.abs(it) } ?: 0.0
        val sx = snap(listOf(-r[0], 1 - (r[0] + r[2]), 0.5 - (r[0] + r[2] / 2)), reachX)
        val sy = snap(listOf(-r[1], 1 - (r[1] + r[3]), 0.5 - (r[1] + r[3] / 2)), reachY)
        return f.copy(x = f.x + sx, y = f.y + sy)
    }

    /** The zoom for a corner dragged to (qx, qy) around the window's middle (cx, cy), canvas fractions; 1...4. */
    fun zoomFor(cx: Double, cy: Double, qx: Double, qy: Double): Double? {
        val zs = listOfNotNull((qx - cx).takeIf { it > 0.005 }?.let { 0.5 / it }, (qy - cy).takeIf { it > 0.005 }?.let { 0.5 / it })
        if (zs.isEmpty()) return null
        return (zs.sum() / zs.size).coerceIn(1.0, 4.0)
    }
}

/** The transform the AutoZoom works from at the playhead: the picked Stack's or clip's. */
private val EditorModel.zoomBase: ClipTransform?
    get() {
        selectedStack?.let { return stackTransformNow ?: it.look(0.0).transform }
        val i = selectedIndex ?: return null
        val c = project.clips[i]
        return c.look(c.retime.source((currentTime - project.clipStarts[i]).coerceIn(0.0, c.duration))).transform
    }

/** AutoZoom's framings on the preview (iOS zoomFrames). */
@Composable
fun AutoZoomFrames(model: EditorModel) {
    val z = model.editedAutoZoom ?: return
    val t = model.zoomBase ?: return
    val end = model.autoZoomEditsEnd
    var live by remember(model.selectedStackID ?: model.selectedClipID, end) { mutableStateOf<AutoZoom.Framing?>(null) }
    val cur = live ?: if (end) z.end else z.start
    val other = if (end) z.start else z.end
    val lime = Theme.accent
    Canvas(Modifier.fillMaxSize()
        .pointerInput(z, t, end) {
            detectTapGestures { o ->
                // a tap in the dashed framing switches to it
                val r = ZoomFrames.window(other, t)
                val x = o.x / size.width; val y = o.y / size.height
                val c = ZoomFrames.window(cur, t)
                val inCur = x >= c[0] && x <= c[0] + c[2] && y >= c[1] && y <= c[1] + c[3]
                // inside the dashed one: switch, unless the lime one is the smaller one there
                if (x >= r[0] && x <= r[0] + r[2] && y >= r[1] && y <= r[1] + r[3] && (!inCur || r[2] < c[2])) model.autoZoomEditsEnd = !end
            }
        }
        .pointerInput(z, t, end) {
            var mode = 0          // 1 move, 2 corner
            var start = cur
            var acc = Offset.Zero
            detectDragGestures(
                onDragStart = { o ->
                    val r = ZoomFrames.window(cur, t)
                    val corner = Offset(((r[0] + r[2]) * size.width).toFloat(), ((r[1] + r[3]) * size.height).toFloat())
                    val inside = o.x >= r[0] * size.width && o.x <= (r[0] + r[2]) * size.width && o.y >= r[1] * size.height && o.y <= (r[1] + r[3]) * size.height
                    mode = if ((o - corner).getDistance() < 40 * density) 2 else if (inside) 1 else 0
                    start = cur; acc = Offset.Zero
                },
                onDrag = { ch, d ->
                    if (mode == 0) return@detectDragGestures
                    ch.consume()
                    acc += d
                    val r = ZoomFrames.window(start, t)
                    live = if (mode == 1) {
                        ZoomFrames.snapMove(start.copy(x = start.x + acc.x / size.width, y = start.y + acc.y / size.height), t,
                                            8.0 * density / size.width, 8.0 * density / size.height)
                    } else {
                        val cx = r[0] + r[2] / 2; val cy = r[1] + r[3] / 2
                        ZoomFrames.zoomFor(cx, cy, r[0] + r[2] + acc.x / size.width, r[1] + r[3] + acc.y / size.height)
                            ?.let { zoom -> ZoomFrames.framing(cx, cy, zoom, t) } ?: live
                    }
                },
                onDragEnd = { live?.let { f -> model.editAutoZoomFraming(end) { f } }; live = null; mode = 0 },
                onDragCancel = { live = null; mode = 0 })
        }) {
        fun rectOf(f: AutoZoom.Framing): Pair<Offset, Size> {
            val r = ZoomFrames.window(f, t)
            return Offset((r[0] * size.width).toFloat(), (r[1] * size.height).toFloat()) to Size((r[2] * size.width).toFloat(), (r[3] * size.height).toFloat())
        }
        val (co, cs) = rectOf(cur)
        val (oo, os) = rectOf(other)
        // outside the framing being set: dimmed
        val dim = Path().apply {
            fillType = PathFillType.EvenOdd
            addRect(androidx.compose.ui.geometry.Rect(-400f, -400f, size.width + 400f, size.height + 400f))
            addRoundRect(androidx.compose.ui.geometry.RoundRect(androidx.compose.ui.geometry.Rect(co, cs), CornerRadius(8 * density)))
        }
        drawPath(dim, Color.Black.copy(alpha = 0.42f))
        // which way it goes: corner to corner, start to end
        val (so, ss) = if (end) oo to os else co to cs
        val (eo, es) = if (end) co to cs else oo to os
        for ((fx, fy) in listOf(0f to 0f, 1f to 0f, 1f to 1f, 0f to 1f)) {
            val a = Offset(so.x + ss.width * fx, so.y + ss.height * fy); val b = Offset(eo.x + es.width * fx, eo.y + es.height * fy)
            if ((b - a).getDistance() > 18 * density) drawLine(lime.copy(alpha = 0.7f), a, b, strokeWidth = 2 * density)
        }
        drawRoundRect(Color.White.copy(alpha = 0.85f), oo, os, CornerRadius(8 * density),
                      style = Stroke(1.5f * density, pathEffect = PathEffect.dashPathEffect(floatArrayOf(6 * density, 5 * density))))
        drawRoundRect(lime, co, cs, CornerRadius(8 * density), style = Stroke(2.5f * density))
        drawCircle(lime, 13 * density, Offset(co.x + cs.width, co.y + cs.height))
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
fun CaptionDrag(model: EditorModel) {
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
            if (moved) model.liveEnded()
        }
    })
}
