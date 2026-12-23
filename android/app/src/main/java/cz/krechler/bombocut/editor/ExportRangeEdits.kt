// Ported from Bombocut/Editor/ExportRangeEdits.swift + RangeMarks.swift (iOS 1.5 08, 14, 20): export part of the
// timeline. Start and end marks next to Play (nothing selected) in an outlined group with a quiet × once a part is
// set; a faint dashed lime line on the ruler's top edge with a mark hanging from each end (icon B: an edge and an
// arrow pointing into the part), the timeline dimmed outside it. Only the marks take a finger: drag one to move that
// end, it snaps onto cuts first, then beats, the playhead, the start and end.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.model.ExportRange
import cz.krechler.bombocut.engine.timelineBeats

/** The two buttons show next to Play only when nothing is selected and there is something to export. */
val EditorModel.showsRangeButtons: Boolean
    get() = project.clips.isNotEmpty() && selectedClipID == null && selectedOverlayID == null && selectedStackID == null &&
        selectedAudioID == null && selectedCue == null && voiceover == null

fun EditorModel.setRangeIn() {
    val r = ExportRange.settingIn(project.exportRange, currentTime, duration)
    if (r == null) { note = loc("Too close to the end: move the playhead back a bit."); return }
    setExportRange(r)
}

fun EditorModel.setRangeOut() {
    val r = ExportRange.settingOut(project.exportRange, currentTime, duration)
    if (r == null) { note = loc("Too close to the start: move the playhead on a bit."); return }
    setExportRange(r)
}

fun EditorModel.clearExportRange() { if (project.exportRange != null) setExportRange(null) }

/** One undo step, saved with the project. Nothing in the video changes. */
fun EditorModel.setExportRange(r: ExportRange?) {
    if (project.exportRange == r) return
    mutate { it.copy(exportRange = r) }
}

/** A mark dragged to `t`: onto a cut first, then a beat, the playhead, the start or the end. */
fun EditorModel.snapRangeEdge(t: Double, reach: Double): Double {
    val starts = project.clipStarts
    val cuts = project.clips.indices.flatMap { listOf(starts[it], starts[it] + project.clips[it].duration) }
    val beats = project.audio.flatMap { it.timelineBeats } + (project.tempo?.takeIf { it.on }?.let { tp ->
        val step = 60.0 / maxOf(tp.bpm, 1.0)
        generateSequence(tp.offset) { it + step }.takeWhile { it <= duration }.toList()
    } ?: emptyList())
    return ExportRange.snap(t, cuts, listOf(currentTime, 0.0, duration) + beats, reach * 1.4, reach) ?: t
}

/** Icon B: an edge with a solid arrow pointing into the part, drawn in a 14 x 24 box (end: mirrored). */
fun DrawScope.rangeMark(left: Float, top: Float, w: Float, h: Float, end: Boolean, color: Color) {
    val k = h / 24f
    fun x(v: Float) = if (end) left + w - v * k else left + v * k
    fun y(v: Float) = top + v * k
    drawRoundRect(color, topLeft = Offset(if (end) x(3f) else x(0f), y(0f)), size = androidx.compose.ui.geometry.Size(3f * k, 24f * k),
                  cornerRadius = androidx.compose.ui.geometry.CornerRadius(1.2f * k))
    val p = Path().apply { moveTo(x(5.5f), y(5f)); lineTo(x(14f), y(12f)); lineTo(x(5.5f), y(19f)); close() }
    drawPath(p, color)
}

/** The start and end marks next to Play in their outlined group, a quiet × once a part is set. */
@Composable
fun RangeButtons(model: EditorModel) {
    val lit = model.project.exportPart != null
    val shape = RoundedCornerShape(8.dp)
    Row(Modifier.padding(start = 4.dp).height(30.dp).helperAnchor(HelperAnchor.editorRange)
            .background(if (lit) Theme.accent.copy(alpha = 0.14f) else Theme.panel2, shape)
            .border(1.dp, if (lit) Theme.accent.copy(alpha = 0.55f) else Color.White.copy(alpha = 0.08f), shape)
            .padding(horizontal = 2.dp), verticalAlignment = Alignment.CenterVertically) {
        for (end in listOf(false, true)) {
            Canvas(Modifier.size(28.dp, 30.dp).clickable { if (end) model.setRangeOut() else model.setRangeIn() }
                .semantics { contentDescription = loc(if (end) "Export end" else "Export start") }) {
                val h = 16.dp.toPx(); val w = h * 14f / 24f
                rangeMark((size.width - w) / 2, (size.height - h) / 2, w, h, end, Color.White)
            }
        }
        if (model.project.exportRange != null)
            Text("✕", color = Color.White.copy(alpha = 0.45f), fontSize = 10.sp,
                 modifier = Modifier.width(18.dp).clickable { model.clearExportRange() }
                     .semantics { contentDescription = loc("Export the whole video") })
    }
}

/** The part on the ruler and the dimmed timeline outside it. `zero`: where time 0 sits, `px`: dp per second. */
@Composable
fun ExportRangeLayer(model: EditorModel, range: ExportRange, zero: () -> Dp, px: Float, active: Boolean) {
    var drag by remember { mutableStateOf<Pair<Boolean, ExportRange>?>(null) }
    val shown = drag?.second ?: range
    Canvas(Modifier.fillMaxSize().zIndex(4f)) {
        val z = zero().toPx()
        val x0 = z + (shown.start * px).toFloat() * density
        val x1 = z + (shown.end * px).toFloat() * density
        val top = 26.dp.toPx()
        val dim = Color.Black.copy(alpha = 0.45f)
        if (x0 > 0) drawRect(dim, Offset(0f, top), androidx.compose.ui.geometry.Size(minOf(x0, size.width), size.height - top))
        if (x1 < size.width) drawRect(dim, Offset(maxOf(0f, x1), top), androidx.compose.ui.geometry.Size(size.width - maxOf(0f, x1), size.height - top))
        drawLine(Theme.accent.copy(alpha = 0.5f), Offset(x0, 1.dp.toPx()), Offset(x1, 1.dp.toPx()), strokeWidth = 2.dp.toPx(),
                 pathEffect = PathEffect.dashPathEffect(floatArrayOf(5.dp.toPx(), 4.dp.toPx())))
        for (start in listOf(true, false)) {
            val ex = if (start) x0 else x1
            val on = drag?.first == start
            val h = (if (on) 24 else 20).dp.toPx(); val w = h * 14f / 24f
            if (on) drawRect(Theme.accent.copy(alpha = 0.7f), Offset(ex - 0.75.dp.toPx(), 0f), androidx.compose.ui.geometry.Size(1.5.dp.toPx(), size.height))
            rangeMark(if (start) ex else ex - w, 0f, w, h, !start, Theme.accent.copy(alpha = if (on) 1f else 0.8f))
        }
    }
    if (!active) return
    for (start in listOf(true, false)) {
        val t = if (start) shown.start else shown.end
        Box(Modifier.zIndex(5f).offset(x = zero() + (t * px).dp + (if (start) 6.dp else (-6).dp) - 22.dp, y = (-10).dp).size(44.dp)
            .semantics { contentDescription = loc(if (start) "Export start" else "Export end") }
            .pointerInput(range, px, start) {
                var dx = 0f
                detectDragGestures(
                    onDragStart = { dx = 0f; drag = start to range },
                    onDragEnd = { drag?.second?.let { model.setExportRange(it) }; drag = null },
                    onDragCancel = { drag = null },
                ) { change, amount ->
                    change.consume()
                    dx += amount.x
                    val from = if (start) range.start else range.end
                    val tt = model.snapRangeEdge(from + dx / density / px, 10.0 / px)
                    drag = start to range.moving(start, tt, model.duration)
                }
            })
    }
}
