// The boxes a finger moves and sizes over the preview: Censor's areas (CensorEdits.kt) and an adjustment layer's area
// (AreaSheet.kt). Same look as on the iPhone (Preview.swift censorFrame, areaFrame): a line, a dot on each corner.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.DrawScope
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.text.TextMeasurer
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp

/**
 * One finger on something of the frame: `grab` says what is under it (null: nothing, the preview keeps the finger),
 * `drag` gets it with where the finger came down and where it is, `done` comes after a move (also when the frame goes
 * away under the finger).
 */
suspend fun <T : Any> PointerInputScope.holdAndDrag(grab: (Offset) -> T?, drag: (T, Offset, Offset) -> Unit, done: () -> Unit) = awaitEachGesture {
    val down = awaitFirstDown()
    val held = grab(down.position) ?: return@awaitEachGesture
    down.consume()
    var moved = false
    try {
        while (true) {
            val ev = awaitPointerEvent()
            val ch = ev.changes.firstOrNull { it.id == down.id }
            ev.changes.forEach { it.consume() }
            if (ch == null || !ch.pressed) break
            if (!moved && (ch.position - down.position).getDistance() < 2.dp.toPx()) continue
            moved = true
            drag(held, down.position, ch.position)
        }
    } finally { if (moved) done() }
}

object FrameTools {
    /** The corner (0...3) under the finger, null: none within reach. */
    fun corner(corners: List<Offset>, at: Offset, reach: Float): Int? =
        corners.indices.filter { (corners[it] - at).getDistance() < reach }.minByOrNull { (corners[it] - at).getDistance() }

    /** The point is inside the turned box with these corners (in order around it). */
    fun holds(corners: List<Offset>, at: Offset): Boolean {
        val turns = corners.indices.map { k ->
            val a = corners[k]; val b = corners[(k + 1) % corners.size]
            (b.x - a.x) * (at.y - a.y) - (b.y - a.y) * (at.x - a.x)
        }
        return turns.all { it >= 0 } || turns.all { it <= 0 }
    }

    fun ring(points: List<Offset>) = Path().apply {
        points.forEachIndexed { i, p -> if (i == 0) moveTo(p.x, p.y) else lineTo(p.x, p.y) }
        close()
    }
}

fun DrawScope.dashes(on: Float, off: Float): PathEffect = PathEffect.dashPathEffect(floatArrayOf(on * density, off * density))

/** A box (or the ellipse in it, with the box thin around it) with a dot on each corner; `name` over its top edge. */
fun DrawScope.toolFrame(corners: List<Offset>, ellipse: List<Offset>?, color: Color, dashed: Boolean = false, name: String? = null, text: TextMeasurer? = null) {
    drawPath(FrameTools.ring(ellipse ?: corners), color, style = Stroke(2.5f * density, pathEffect = if (dashed) dashes(7f, 5f) else null))
    if (ellipse != null) drawPath(FrameTools.ring(corners), Color.White.copy(alpha = 0.35f), style = Stroke(density, pathEffect = dashes(4f, 4f)))
    if (name != null && text != null) {
        val t = text.measure(name, TextStyle(color = Color.Black, fontSize = 11.sp, fontWeight = FontWeight.Black))
        val w = t.size.width + 12 * density; val h = t.size.height + 4 * density
        val x = (corners[0].x + corners[1].x) / 2 - w / 2; val y = minOf(corners[0].y, corners[1].y) - 12 * density - h / 2
        drawRoundRect(color, Offset(x, y), Size(w, h), CornerRadius(h / 2))
        drawText(t, topLeft = Offset(x + 6 * density, y + 2 * density))
    }
    for (p in corners) {
        drawCircle(Color.Black.copy(alpha = 0.4f), 10f * density, p)
        drawCircle(color, 8.5f * density, p)
    }
}
