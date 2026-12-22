// The trackball of the 3D tab, ported from Bombocut/Editor/ThreeDSheet.swift (TrackballView, BallTouches). One finger
// rolls it (the picture turns around the axis across the drag), two fingers twist it around Z. A drag that starts
// straight across locks to Y, straight up or down to X, a twist to Z. Angles click into 0, 90, 180 ... degrees.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Card3D
import cz.krechler.bombocut.model.ClipTransform
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot

/** The ball's rules without the drawing: a drag in, the turned picture out. */
class BallRoll(start: ClipTransform, private val radius: Double) {
    enum class Lock { X, Y, Z, Free }

    private var raw = start
    private var dx = 0.0
    private var dy = 0.0
    private var twist = 0.0
    var lock: Lock? = null
        private set
    var out = start
        private set
    /** True after a step that locked an axis or reached a straight angle (a tick). */
    var tick = false
        private set
    private var straight = detents(start)

    /** The fingers' middle moved by (x, y) dp and they twisted by `tw` radians. */
    fun move(x: Double, y: Double, tw: Double, fingers: Int): Boolean {
        tick = false
        val l = lock
        if (l == null) {
            dx += x; dy += y; twist += tw
            val far = hypot(dx, dy)
            if (fingers >= 2 && abs(twist) > 0.12 && abs(twist) * radius > far) lock = Lock.Z
            else if (far > lockAfter) {
                val a = Math.toDegrees(atan2(abs(dy), abs(dx)))
                lock = if (a < 15) Lock.Y else if (a > 75) Lock.X else Lock.Free
            }
            val got = lock ?: return false
            if (got != Lock.Free) tick = true
            // what moved before the lock was decided counts too
            raw = turn(raw, got, dx, dy, twist, fingers)
        } else raw = turn(raw, l, x, y, tw, fingers)
        out = raw.copy(tiltX = snapped(raw.tiltX), tiltY = snapped(raw.tiltY), roll = snapped(raw.roll))
        val now = detents(out)
        if ((now - straight).isNotEmpty()) tick = true
        straight = now
        return true
    }

    private fun turn(t: ClipTransform, l: Lock, x: Double, y: Double, tw: Double, fingers: Int): ClipTransform = when (l) {
        Lock.Z -> t.copy(roll = (t.roll ?: 0.0) + tw)
        Lock.Y -> t.copy(tiltY = (t.tiltY ?: 0.0) + x / radius)    // dragging right sends the right side away
        Lock.X -> t.copy(tiltX = (t.tiltX ?: 0.0) - y / radius)    // dragging down brings the top towards you
        Lock.Free -> Card3D.rolled(t, x, y, radius).let { if (fingers >= 2) it.copy(roll = (it.roll ?: 0.0) + tw) else it }
    }

    companion object {
        const val lockAfter = 14.0
        private const val detent = 4.0 * PI / 180
        private const val quarter = PI / 2

        /** An angle within a few degrees of a straight one clicks into it. */
        fun snapped(a: Double?): Double {
            val v = a ?: 0.0
            val k = Math.round(v / quarter)
            return if (abs(v - k * quarter) < detent) k * quarter else v
        }

        private fun detents(t: ClipTransform): Set<Int> =
            listOf(t.tiltX, t.tiltY, t.roll).mapIndexedNotNull { i, a ->
                val v = a ?: 0.0; val k = Math.round(v / quarter)
                if (abs(v - k * quarter) < 1e-9) i * 10_000 + k.toInt() else null
            }.toSet()
    }
}

@Composable
fun Trackball(transform: ClipTransform, changed: (ClipTransform) -> Unit, ended: () -> Unit) {
    val haptic = LocalHapticFeedback.current
    val now by rememberUpdatedState(transform)
    val change by rememberUpdatedState(changed)
    val end by rememberUpdatedState(ended)
    var lock by remember { mutableStateOf<BallRoll.Lock?>(null) }
    val measure = rememberTextMeasurer()
    Canvas(Modifier.size(200.dp).clip(CircleShape).semantics { contentDescription = loc("Trackball") }
        // the ball sees the fingers first and keeps them, the panel under it never scrolls
        .pointerInput(Unit) {
            awaitEachGesture {
                val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                down.consume()
                haptic.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
                val roll = BallRoll(now, 100.0)
                var moved = false
                while (true) {
                    val ev = awaitPointerEvent(PointerEventPass.Initial)
                    val on = ev.changes.filter { it.pressed && it.previousPressed }.take(2)
                    ev.changes.forEach { it.consume() }
                    if (ev.changes.none { it.pressed }) break
                    if (on.isEmpty()) continue
                    val d = on.fold(Offset.Zero) { a, c -> a + (c.position - c.previousPosition) } / on.size.toFloat() / density
                    var tw = 0.0
                    if (on.size == 2) {
                        val a = on[1].position - on[0].position; val b = on[1].previousPosition - on[0].previousPosition
                        tw = (atan2(a.y, a.x) - atan2(b.y, b.x)).toDouble()
                        if (tw > PI) tw -= 2 * PI
                        if (tw < -PI) tw += 2 * PI
                    }
                    if (roll.move(d.x.toDouble(), d.y.toDouble(), tw, on.size)) { moved = true; change(roll.out) }
                    lock = roll.lock
                    if (roll.tick) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                }
                lock = null
                if (moved) end()
            }
        }) {
        val r = size.width / 2
        val c = Offset(r, r)
        drawCircle(Brush.radialGradient(listOf(Color.White.copy(alpha = 0.26f), Theme.panel2), Offset(size.width * 0.38f, size.height * 0.32f), size.width * 0.55f), r, c)
        drawCircle(Color.White.copy(alpha = 0.15f), r - 0.5.dp.toPx(), c, style = Stroke(1.dp.toPx()))
        // the picture as a small card turned like the real one
        val t = ClipTransform(tiltX = transform.tiltX, tiltY = transform.tiltY, roll = transform.roll)
        val side = size.width.toDouble()
        val card = Card3D.of(t, side / 2, side / 2, side, side)
        val hw = 39.dp.toPx().toDouble(); val hh = 26.dp.toPx().toDouble()
        val pts = listOf(Pt(side / 2 - hw, side / 2 - hh), Pt(side / 2 + hw, side / 2 - hh), Pt(side / 2 + hw, side / 2 + hh), Pt(side / 2 - hw, side / 2 + hh))
            .map { q -> card?.apply(q.x, q.y)?.let { (x, y) -> Pt(x, y) } ?: q }
        drawPath(Path().apply { moveTo(pts[0].x.toFloat(), pts[0].y.toFloat()); pts.drop(1).forEach { lineTo(it.x.toFloat(), it.y.toFloat()) }; close() },
                 if (card?.front == false) Color.White.copy(alpha = 0.1f) else Theme.accent.copy(alpha = 0.35f))
        // its axes: a line from the middle, the letter at the end (dim when it points away)
        val m = Card3D.rotation(t)
        for ((i, name) in listOf("X", "Y", "Z").withIndex()) {
            val on = lock == BallRoll.Lock.entries[i]
            val dir = Offset(m[i].toFloat(), m[3 + i].toFloat()) * (r * 0.74f)
            val ink = if (on) Theme.accent else Color.White.copy(alpha = if (m[6 + i] >= -0.05) 0.85f else 0.35f)
            drawLine(ink, c - dir * 0.45f, c + dir, strokeWidth = (if (on) 3 else 2).dp.toPx(), cap = StrokeCap.Round)
            drawCircle(ink, 11.dp.toPx(), c + dir)
            val l = measure.measure(name, TextStyle(color = Color.Black, fontSize = 12.sp, fontWeight = FontWeight.Black))
            drawText(l, topLeft = c + dir - Offset(l.size.width / 2f, l.size.height / 2f))
        }
    }
}
