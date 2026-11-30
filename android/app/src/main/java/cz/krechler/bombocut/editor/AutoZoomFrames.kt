// Ported from Bombocut/Editor/Preview.swift (autoZoomLayer, zoomFrames, zoomMoveGesture, zoomCornerGesture): while the
// AutoZoom panel is open and paused, the clip shows unzoomed (EditorView passes the preview a project without the
// clip's AutoZoom) and the two framings are drawn over it: the one being set in lime (drag it to move it, its corner
// to choose how close; it snaps to the canvas edges and middle), the other dashed (tap its label to set that one),
// arrows from each corner of the first framing to the same corner of the last. One undo step when the finger lifts.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.RoundRect
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.PathFillType
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.AutoZoomFraming
import cz.krechler.bombocut.model.CanvasBox
import cz.krechler.bombocut.model.Guide
import kotlin.math.hypot
import kotlin.math.roundToInt

/** The preview shows the selected clip unzoomed with its framings to drag (the AutoZoom panel is open, paused). */
val EditorModel.framesAutoZoom: Boolean
    get() {
        val i = selectedIndex ?: return false
        return project.clips[i].autoZoom != null && playheadInSelected
    }

@Composable
fun AutoZoomFrames(model: EditorModel, scrub: (Double) -> Unit) {
    val i = model.selectedIndex ?: return
    val z = model.project.clips[i].autoZoom ?: return
    val t = model.lookAtPlayhead(i).transform
    val end = model.motionUi.autoZoomEditsEnd
    val saved = if (end) z.end else z.start
    // the framing while a finger moves it (saved when it lifts)
    var draft by remember(saved, end) { mutableStateOf(saved) }
    var guides by remember { mutableStateOf(emptySet<Guide>()) }
    val draftNow by rememberUpdatedState(draft)
    val tNow by rememberUpdatedState(t)
    val density = LocalDensity.current
    BoxWithConstraints(Modifier.fillMaxSize()) {
        val cw = constraints.maxWidth.toDouble(); val ch = constraints.maxHeight.toDouble()
        val reach = with(density) { 8.dp.toPx() }.toDouble()
        val grab = with(density) { 30.dp.toPx() }.toDouble()
        val cur = AutoZoomFraming.window(draft, t, cw, ch)
        val other = AutoZoomFraming.window(if (end) z.start else z.end, t, cw, ch)
        Canvas(Modifier.fillMaxSize().pointerInput(cw, ch, end) {
            // 0 nothing, 1 move, 2 corner
            var mode = 0
            var start = draftNow
            var startBox = AutoZoomFraming.window(start, tNow, cw, ch)
            var total = Offset.Zero
            detectDragGestures(
                onDragStart = { p ->
                    start = draftNow
                    startBox = AutoZoomFraming.window(start, tNow, cw, ch)
                    total = Offset.Zero
                    mode = when {
                        hypot(p.x - startBox.maxX, p.y - startBox.maxY) < grab -> 2
                        p.x >= startBox.x && p.x <= startBox.maxX && p.y >= startBox.y && p.y <= startBox.maxY -> 1
                        else -> 0
                    }
                },
                onDragEnd = {
                    if (mode != 0) { val f = draftNow; model.editAutoZoomFraming { f } }
                    mode = 0
                    guides = emptySet()
                },
                onDragCancel = { mode = 0; guides = emptySet(); draft = start },
            ) { change, d ->
                if (mode == 0) return@detectDragGestures
                change.consume()
                total += d
                if (mode == 1) {
                    val nf = start.copy(x = start.x + total.x / cw, y = start.y + total.y / ch)
                    val (f, g) = AutoZoomFraming.snapMove(nf, tNow, cw, ch, reach)
                    draft = f; guides = g
                } else {
                    val cx = startBox.midX; val cy = startBox.midY
                    val nz = AutoZoomFraming.cornerZoom(startBox.maxX + total.x, startBox.maxY + total.y, cx, cy, cw, ch)
                        ?: return@detectDragGestures
                    val (zoom, g) = AutoZoomFraming.snapSize(nz, cx, cy, cw, ch, reach)
                    draft = AutoZoomFraming.framing(cx, cy, zoom, tNow, cw, ch); guides = g
                }
            }
        }) {
            val r = 8.dp.toPx()
            fun rr(b: CanvasBox) = RoundRect(b.x.toFloat(), b.y.toFloat(), b.maxX.toFloat(), b.maxY.toFloat(), CornerRadius(r))
            // outside the framing being set: what it leaves out
            val shade = Path().apply {
                fillType = PathFillType.EvenOdd
                addRect(androidx.compose.ui.geometry.Rect(-400f, -400f, size.width + 400f, size.height + 400f))
                addRoundRect(rr(cur))
            }
            drawPath(shade, Color.Black.copy(alpha = 0.42f))
            // which way it goes: from each corner of the first framing to the same corner of the last
            val s = if (end) other else cur; val e = if (end) cur else other
            val arrows = Path()
            for ((a, b) in listOf(Offset(s.x.toFloat(), s.y.toFloat()) to Offset(e.x.toFloat(), e.y.toFloat()),
                                  Offset(s.maxX.toFloat(), s.y.toFloat()) to Offset(e.maxX.toFloat(), e.y.toFloat()),
                                  Offset(s.maxX.toFloat(), s.maxY.toFloat()) to Offset(e.maxX.toFloat(), e.maxY.toFloat()),
                                  Offset(s.x.toFloat(), s.maxY.toFloat()) to Offset(e.x.toFloat(), e.maxY.toFloat()))) {
                val dx = b.x - a.x; val dy = b.y - a.y
                val len = hypot(dx, dy)
                if (len <= 18.dp.toPx()) continue
                val ux = dx / len; val uy = dy / len
                val k = 8.dp.toPx()
                val s1 = Offset(a.x + ux * k, a.y + uy * k); val e1 = Offset(b.x - ux * k, b.y - uy * k)
                val bx = e1.x - ux * 7.dp.toPx(); val by = e1.y - uy * 7.dp.toPx(); val w = 4.dp.toPx()
                arrows.moveTo(s1.x, s1.y); arrows.lineTo(e1.x, e1.y)
                arrows.moveTo(bx - uy * w, by + ux * w); arrows.lineTo(e1.x, e1.y); arrows.lineTo(bx + uy * w, by - ux * w)
            }
            drawPath(arrows, Theme.accent.copy(alpha = 0.7f), style = Stroke(2.dp.toPx(), cap = StrokeCap.Round))
            // the canvas lines the framing snapped to
            val dash = PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 4.dp.toPx()))
            val W = size.width; val H = size.height
            for (g in guides) {
                val (p0, p1) = when (g) {
                    Guide.centerX -> Offset(W / 2, 0f) to Offset(W / 2, H)
                    Guide.centerY -> Offset(0f, H / 2) to Offset(W, H / 2)
                    Guide.left -> Offset(1f, 0f) to Offset(1f, H)
                    Guide.right -> Offset(W - 1, 0f) to Offset(W - 1, H)
                    Guide.top -> Offset(0f, 1f) to Offset(W, 1f)
                    Guide.bottom -> Offset(0f, H - 1) to Offset(W, H - 1)
                }
                drawLine(Theme.accent, p0, p1, 1.5.dp.toPx(), pathEffect = dash)
            }
            // the other framing dashed, the one being set in lime with its corner handle
            drawPath(Path().apply { addRoundRect(rr(other)) }, Color.White.copy(alpha = 0.85f),
                     style = Stroke(1.5.dp.toPx(), pathEffect = PathEffect.dashPathEffect(floatArrayOf(6.dp.toPx(), 5.dp.toPx()))))
            drawPath(Path().apply { addRoundRect(rr(cur)) }, Theme.accent, style = Stroke(2.5.dp.toPx()))
            val corner = Offset(cur.maxX.toFloat(), cur.maxY.toFloat())
            drawCircle(Color.Black.copy(alpha = 0.35f), 15.dp.toPx(), corner)
            drawCircle(Theme.accent, 13.dp.toPx(), corner)
            // the handle's mark: a small diagonal with arrow ends
            val m = 4.dp.toPx()
            drawLine(Color.Black, Offset(corner.x - m, corner.y - m), Offset(corner.x + m, corner.y + m), 2.dp.toPx(), cap = StrokeCap.Round)
        }
        // labels: tap the other one to set that framing
        val pad = with(density) { 8.dp.toPx() }
        FramePill(if (end) "End" else "Start", lime = true, x = cur.x + pad, y = cur.y + pad)
        val stacked = kotlin.math.abs(other.x - cur.x) < with(density) { 70.dp.toPx() } && kotlin.math.abs(other.y - cur.y) < with(density) { 30.dp.toPx() }
        FramePill(if (end) "Start" else "End", lime = false, x = other.x + pad,
                  y = if (stacked) cur.y + with(density) { 36.dp.toPx() } else other.y + pad) {
            model.selectAutoZoomFraming(!end, scrub)
        }
    }
}

@Composable
private fun FramePill(title: String, lime: Boolean, x: Double, y: Double, tap: (() -> Unit)? = null) {
    Text(loc(title).uppercase(), color = Color.Black, fontSize = 11.sp, fontWeight = FontWeight.Black,
         modifier = Modifier.offset { IntOffset(x.roundToInt(), y.roundToInt()) }
             .background(if (lime) Theme.accent else Color.White, RoundedCornerShape(50))
             .let { if (tap != null) it.clickable(onClick = tap) else it }
             .padding(horizontal = 8.dp, vertical = 3.dp))
}

/** The project the preview shows: with the AutoZoom panel open and paused, the selected clip unzoomed. */
fun EditorModel.previewProject(framing: Boolean): cz.krechler.bombocut.model.Project {
    if (!framing || !framesAutoZoom) return project
    val id = selectedClipID
    return project.copy(clips = project.clips.map { if (it.id == id) it.copy(autoZoom = null) else it })
}
