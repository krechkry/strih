// The Speed panel (iOS Bombocut/Editor/SpeedSheet.swift): Constant (0.1x to 100x, snaps to the ticks) and Curve (drag
// the points, tap the line to add one, slide beside it to scrub), its own undo / redo and Play for the clip.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowForward
import androidx.compose.material.icons.automirrored.filled.Redo
import androidx.compose.material.icons.automirrored.filled.Undo
import androidx.compose.material.icons.filled.Add
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.layout
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.fmt
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.model.SpeedCurve
import cz.krechler.bombocut.model.SpeedPoint
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.log10

/** What the panel sets: which tab, the constant speed and the curve. */
data class SpeedSnap(val tab: Int, val speed: Double, val points: List<SpeedPoint>)

/** The panel's own undo / redo: only this clip's speed, not the whole timeline. */
class SpeedHistory(start: SpeedSnap) {
    private var past by mutableStateOf(listOf<SpeedSnap>())
    private var future by mutableStateOf(listOf<SpeedSnap>())
    private var committed = start
    val canUndo get() = past.isNotEmpty()
    val canRedo get() = future.isNotEmpty()

    /** After a change was applied: the state before it becomes one undo step. */
    fun record(now: SpeedSnap) {
        if (committed != now) { past = past + committed; future = emptyList() }
        committed = now
    }

    fun undo(): SpeedSnap? = past.lastOrNull()?.also { past = past.dropLast(1); future = future + committed; committed = it }
    fun redo(): SpeedSnap? = future.lastOrNull()?.also { future = future.dropLast(1); past = past + committed; committed = it }
}

/** One finger on the speed graph (w x h in points): a point or the line edits the curve, beside them it scrubs. */
class SpeedTouch(var points: List<SpeedPoint>, val w: Double, val h: Double, private val head: Double?) {
    /** The point in the finger, `scrubs` beside the curve, `line` on it (moving makes a point there). */
    var index = none
        private set
    var moved = false
        private set
    var onHead = false
        private set
    var at1x = false
        private set
    /** Where the playhead goes with the finger. */
    var seek: Double? = null
        private set
    private var x0 = 0.0
    private var y0 = 0.0

    private fun y(v: Double) = SpeedScale.graphY(v) * h
    private fun pointAt(x: Double, y: Double): Int? =
        points.indices.map { it to hypot(points[it].t * w - x, y(points[it].v) - y) }.filter { it.second < 26 }.minByOrNull { it.second }?.first
    private fun onLine(x: Double, y: Double): Boolean {
        val u = x / w
        return abs(y(SpeedCurve.value(points, u)) - y) < 18 && u > 0.02 && u < 0.98
    }

    fun down(x: Double, y: Double) { x0 = x; y0 = y; index = pointAt(x, y) ?: if (onLine(x, y)) line else scrubs }
    val edits get() = index != scrubs

    fun move(x: Double, y: Double) {
        seek = null
        if (index == scrubs) { moved = true; seek = (x / w).coerceIn(0.0, 1.0); return }
        if (!moved && hypot(x - x0, y - y0) <= 3) return
        moved = true
        if (index == line) index = add(x0 / w)
        var p = points[index]
        val inner = index > 0 && index < points.size - 1
        if (inner) {
            val lo = points[index - 1].t + 0.02; val hi = points[index + 1].t - 0.02
            var t = x / w
            // snaps to where the playhead was when the point was grabbed (it follows the point then)
            onHead = head != null && abs(head - t) * w < 10 && head > lo && head < hi
            if (onHead) t = head!!
            // points that ended up closer than that: it stays between them
            p = p.copy(t = if (lo <= hi) t.coerceIn(lo, hi) else p.t)
        }
        var v = SpeedScale.graphValue(y / h)
        at1x = abs(log10(v)) < 0.04
        if (at1x) v = 1.0
        p = p.copy(v = Math.round(v * 100) / 100.0)
        if (p.t != points[index].t || !inner) seek = p.t
        points = points.toMutableList().also { it[index] = p }
    }

    /** A tap (never moved): picks a point, adds one on the line, or jumps there. True when the curve changed. */
    fun tap(): Boolean {
        val u = (x0 / w).coerceIn(0.0, 1.0)
        if (index >= 0) { seek = points[index].t; return false }
        if (index == scrubs) { seek = u; return false }
        if (points.any { abs(it.t - u) < 0.03 }) { index = none; return false }
        index = add(u); return true
    }

    private fun add(u: Double): Int {
        val p = SpeedPoint(u, Math.round(SpeedCurve.value(points, u) * 100) / 100.0)
        points = (points + p).sortedBy { it.t }
        return points.indexOf(p)
    }

    companion object {
        const val none = -3
        const val line = -2
        const val scrubs = -1

        /** A point at the playhead: the new curve and that point (the one already there), null at the ends. */
        fun addAt(points: List<SpeedPoint>, u: Double?): Pair<List<SpeedPoint>, Int>? {
            if (u == null || u <= 0.01 || u >= 0.99) return null
            points.indexOfFirst { abs(it.t - u) < 0.015 }.takeIf { it >= 0 }?.let { return points to it }
            val p = SpeedPoint(u, Math.round(SpeedCurve.value(points, u) * 100) / 100.0)
            val list = (points + p).sortedBy { it.t }
            return list to list.indexOf(p)
        }
    }
}

@Composable
fun SpeedSheet(model: EditorModel, scrub: (Double) -> Unit, playing: Boolean = false, play: () -> Unit = {}) {
    val i = model.selectedIndex ?: return
    val clip = model.project.clips[i]
    val haptic = LocalHapticFeedback.current
    var tab by remember(clip.id) { mutableStateOf(if (clip.hasCurve) 1 else 0) }
    var speed by remember(clip.id) { mutableStateOf(clip.speed) }
    var points by remember(clip.id) { mutableStateOf(clip.speedCurve ?: SpeedCurve.flat()) }
    var selected by remember(clip.id) { mutableStateOf<Int?>(null) }
    var snapped by remember { mutableStateOf(false) }
    val past = remember(clip.id) { SpeedHistory(SpeedSnap(tab, speed, points)) }
    val original = clip.outPoint - clip.inPoint

    fun commit() {
        if (tab == 0) model.setSpeed(speed) else model.setCurve(points)
        past.record(SpeedSnap(tab, speed, points))
    }
    fun restore(s: SpeedSnap?) {
        if (s == null) return
        tab = s.tab; speed = s.speed; points = s.points; selected = null
        if (s.tab == 0) model.setSpeed(s.speed) else model.setCurve(s.points)
    }

    PanelHeader(0) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            // Basic: no curve, unless the clip has one already
            if (!cz.krechler.bombocut.app.UIMode.isPro && tab == 0) Text(loc("Speed"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp)
            else listOf("Constant", "Curve").forEachIndexed { k, title ->
                TransformChip(title, tab == k, Modifier.helperAnchor(HelperAnchor.panelSpeedTab(k)).width(if (k == 0) 96.dp else 84.dp)) {
                    if (tab != k) {
                        tab = k
                        if (k == 1 && !clip.hasCurve) points = SpeedCurve.flat(speed)
                        commit()
                    }
                }
            }
            Spacer(Modifier.weight(1f))
            Row(Modifier.height(36.dp).border(1.dp, Theme.line, RoundedCornerShape(12.dp))) {
                for ((icon, label, on) in listOf(Triple(Icons.AutoMirrored.Filled.Undo, "Undo", past.canUndo), Triple(Icons.AutoMirrored.Filled.Redo, "Redo", past.canRedo)))
                    Box(Modifier.size(38.dp, 36.dp).clickable(enabled = on) { restore(if (label == "Undo") past.undo() else past.redo()) }, contentAlignment = Alignment.Center) {
                        Icon(icon, loc(label), tint = Color.White.copy(alpha = if (on) 1f else 0.3f), modifier = Modifier.size(19.dp))
                    }
            }
            Box(Modifier.size(36.dp).background(Theme.accent, CircleShape).clickable(onClick = play), contentAlignment = Alignment.Center) {
                Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, loc("Play"), tint = Color.Black, modifier = Modifier.size(22.dp))
            }
        }
    }

    // tap the new length to type it: the speed follows (iOS askLength / setLength)
    var asking by remember(clip.id) { mutableStateOf<TransformTyping?>(null) }
    asking?.let { TypeNumber(it) { asking = null } }
    val outer = maxOf(clip.outerSpeed, 0.01)   // a Stack's own speed on top of the clip's
    @Composable
    fun lengths(now: Double) = Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(Fmt.duration(original), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Icon(Icons.AutoMirrored.Filled.ArrowForward, null, tint = Theme.muted, modifier = Modifier.size(13.dp))
        Row(Modifier.height(28.dp).background(Theme.panel2, RoundedCornerShape(50)).semantics { contentDescription = loc("Type the clip's length") }
                .clickable {
                    asking = TransformTyping("Clip length", "s", now, "The speed changes to fit it") { len ->
                        if (len > 0) {
                            if (tab == 0) speed = SpeedLength.constant(original, outer, len)
                            else { points = SpeedLength.curve(clip, points, len); selected = null }
                            commit()
                        }
                    }
                }.padding(horizontal = 9.dp), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Text(Fmt.duration(now), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
            Icon(Icons.Filled.Edit, null, tint = Theme.muted, modifier = Modifier.size(12.dp))
        }
    }

    // Bombo's speed guide: the speeds, the curve, and which tab is open
    Column(Modifier.helperAnchor(if (tab == 0) HelperAnchor.panelSpeedConstant else HelperAnchor.panelSpeedCurve), verticalArrangement = Arrangement.spacedBy(16.dp)) {
    if (tab == 0) {
        val one = { speed = 1.0; commit() }
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
            Text(Fmt.speed(speed), color = Color.White, fontSize = 44.sp, fontWeight = FontWeight.Black, modifier = Modifier.doubleTapNumberReset(one))
            Spacer(Modifier.weight(1f))
            lengths(original / maxOf(speed * outer, 0.01))
        }
        SliderReset(one) {
            BSlider(SpeedScale.position(speed), 0.0..1.0, change = { v ->
                val tick = SpeedScale.ticks.lastOrNull { abs(SpeedScale.position(it) - v) < 0.0125 }
                if (tick != null && !snapped) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                snapped = tick != null
                val s = tick ?: SpeedScale.speed(v)
                speed = if (s >= 10) Math.round(s).toDouble() else Math.round(s * 100) / 100.0
            }, done = { commit() })
        }
        // each label sits centered under its place on the slider
        BoxWithConstraints(Modifier.fillMaxWidth().height(16.dp)) {
            for (t in listOf(0.1, 0.5, 1.0, 2.0, 10.0, 100.0))
                Text(Fmt.speed(t), color = if (abs(speed - t) < 0.001) Theme.accent else Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.Bold, maxLines = 1,
                     modifier = Modifier.offset(x = 14.dp + (maxWidth - 28.dp) * SpeedScale.position(t).toFloat()).centeredX())
        }
    } else {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(loc("Tap the line to add · slide to scrub"), color = Theme.muted, fontSize = 13.sp, lineHeight = 16.sp, fontWeight = FontWeight.SemiBold,
                 modifier = Modifier.weight(1f))
            lengths(clip.copy(speedCurve = points).duration)
        }
        val head = model.playheadU(i)
        SpeedGraph(points, selected, head,
            change = { pts, sel -> points = pts; selected = sel },
            commit = { commit() },
            scrubU = { u -> scrub(model.timeAtU(i, u)) })
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            RoundReset(loc("Reset curve"), 36) { points = SpeedCurve.flat(1.0); selected = null; commit() }
            val sel = selected?.takeIf { it > 0 && it < points.size - 1 }
            pill("Delete", Icons.Filled.Delete, sel != null) {
                if (sel != null) { points = points.toMutableList().also { it.removeAt(sel) }; selected = null; commit() }
            }
            Spacer(Modifier.weight(1f))
            pill("Add at playhead", Icons.Filled.Add, head != null) {
                SpeedTouch.addAt(points, head)?.let { (pts, k) ->
                    val new = pts.size != points.size
                    points = pts; selected = k
                    if (new) { commit(); haptic.performHapticFeedback(HapticFeedbackType.ContextClick) }
                }
            }
        }
    }
    }
    Column(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp))) {
        OnOffRow("Keep pitch", isOn = clip.pitchCorrect) { model.setPitch(it) }
        if (tab == 1) OnOffRow("Stick to frames",
            subtitle = if (clip.sticksCurve) "Trimming keeps the points on their frames" else "The curve stretches with the clip",
            isOn = clip.sticksCurve) { model.setCurveSticks(it) }
        OnOffRow("Smooth slow motion", subtitle = "Invents in-between frames",
            isOn = clip.smoothSlowMo) { model.setSmoothSlowMo(it) }
    }
    ApplyAllRow(model, ApplyKind.speed)
}

@Composable
private fun pill(title: String, icon: ImageVector, on: Boolean, tap: () -> Unit) =
    Row(Modifier.height(36.dp).alpha(if (on) 1f else 0.4f).background(Theme.panel2, RoundedCornerShape(50)).clickable(enabled = on, onClick = tap).padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(17.dp))
        Text(loc(title), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1)
    }

/** Its middle, not its left edge, sits where it is put. */
private fun Modifier.centeredX() = layout { m, c ->
    val p = m.measure(c.copy(minWidth = 0))
    layout(0, p.height) { p.place(-p.width / 2, 0) }
}

/** x = the place in the clip's source, y = the speed on a log scale (15x on top), slow motion with more room. */
@Composable
private fun SpeedGraph(points: List<SpeedPoint>, selected: Int?, head: Double?,
                       change: (List<SpeedPoint>, Int?) -> Unit, commit: () -> Unit, scrubU: (Double) -> Unit) {
    val haptic = LocalHapticFeedback.current
    val text = rememberTextMeasurer()
    val pts by rememberUpdatedState(points)
    val at by rememberUpdatedState(head)
    val picked by rememberUpdatedState(selected)
    val changed by rememberUpdatedState(change)
    val done by rememberUpdatedState(commit)
    val seek by rememberUpdatedState(scrubU)
    /** The finger on a point (points on the graph): the speed shows beside it. */
    var finger by remember { mutableStateOf<Pair<Offset, Int>?>(null) }

    BoxWithConstraints(
        Modifier.fillMaxWidth().height(190.dp).clip(RoundedCornerShape(14.dp)).background(Theme.panel2)
            .pointerInput(Unit) {
                awaitEachGesture {
                    val d = awaitFirstDown()
                    val t = SpeedTouch(pts, size.width / density.toDouble(), size.height / density.toDouble(), at)
                    t.down(d.position.x / density.toDouble(), d.position.y / density.toDouble())
                    // on the curve the panel doesn't scroll
                    if (t.edits) d.consume()
                    if (t.index >= 0) changed(t.points, t.index)
                    var going = false; var snap = false; var onHead = false
                    while (true) {
                        val ch = awaitPointerEvent().changes.firstOrNull { it.id == d.id } ?: break
                        // an up / down swipe beside the curve scrolls the panel
                        if (ch.isConsumed && !going) { finger = null; return@awaitEachGesture }
                        if (!ch.pressed) break
                        val way = ch.position - d.position
                        if (!going) {
                            if (t.edits) { ch.consume(); if (way.getDistance() <= 4 * density) continue }
                            else if (way.getDistance() <= viewConfiguration.touchSlop * 0.8f || abs(way.x) <= abs(way.y) * 1.2f) continue
                            going = true
                        }
                        ch.consume()
                        t.move(ch.position.x / density.toDouble(), ch.position.y / density.toDouble())
                        if (t.edits) {
                            finger = Offset(ch.position.x / density, ch.position.y / density) to t.index
                            changed(t.points, t.index)
                            if ((t.at1x && !snap) || (t.onHead && !onHead)) haptic.performHapticFeedback(HapticFeedbackType.SegmentTick)
                            snap = t.at1x; onHead = t.onHead
                        }
                        t.seek?.let { seek(it) }
                    }
                    finger = null
                    if (going) { if (t.edits) done() }
                    else {
                        val new = t.tap()
                        changed(t.points, t.index.takeIf { it >= 0 } ?: picked)
                        if (new) { done(); haptic.performHapticFeedback(HapticFeedbackType.ContextClick) }
                        t.seek?.let { seek(it) }
                    }
                }
            },
    ) {
        Canvas(Modifier.fillMaxWidth().height(190.dp)) {
            val w = size.width; val h = size.height
            fun yFor(v: Double) = (SpeedScale.graphY(v) * h).toFloat()
            for ((v, label) in listOf(15.0 to "15x", 4.0 to "4x", 1.0 to "1x", 0.5 to "0.5x", 0.25 to "0.25x", 0.1 to "0.1x")) {
                val y = yFor(v).coerceIn(1f, h - 1)
                drawLine(Color.White.copy(alpha = if (v == 1.0) 0.3f else 0.12f), Offset(0f, y), Offset(w, y), strokeWidth = density,
                         pathEffect = if (v == 1.0) null else PathEffect.dashPathEffect(floatArrayOf(4 * density, 4 * density)))
                val t = text.measure(label, TextStyle(color = Color.White.copy(alpha = 0.45f), fontSize = 10.sp, fontWeight = FontWeight.Bold))
                drawText(t, topLeft = Offset(8 * density, (y - 8 * density).coerceIn(8 * density, h - 8 * density) - t.size.height / 2f))
            }
            val path = Path()
            for (k in 0..120) {
                val u = k / 120.0
                val x = (u * w).toFloat(); val y = yFor(SpeedCurve.value(points, u))
                if (k == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            drawPath(path, Theme.accent, style = Stroke(3 * density))
            head?.let { val x = (it * w).toFloat().coerceIn(1f, w - 1); drawLine(Color.White, Offset(x, 0f), Offset(x, h), strokeWidth = 2 * density) }
            points.forEachIndexed { k, p ->
                val c = Offset((p.t * w).toFloat(), yFor(p.v))
                val r = (if (k == selected) 10 else 8) * density
                drawCircle(if (k == selected) Theme.accent else Theme.panel2, r, c)
                drawCircle(if (k == selected) Color.Black else Color.White, r, c, style = Stroke(2.5f * density))
            }
        }
        // the speed beside the finger (never under it), inside the graph
        finger?.let { (f, k) ->
            val p = points.getOrNull(k) ?: return@let
            val w = maxWidth.value
            val x = if (f.x > w / 2) maxOf(f.x - 62, 34f) else minOf(f.x + 62, w - 34)
            val y = (f.y - 34).coerceIn(16f, 174f)
            Text(fmt(if (p.v < 1) "%.2fx" else "%.1fx", p.v), color = Color.Black, fontWeight = FontWeight.Black, fontSize = 15.sp, maxLines = 1,
                 modifier = Modifier.offset(x.dp, (y - 15).dp).centeredX().background(Theme.accent, RoundedCornerShape(50)).padding(horizontal = 10.dp, vertical = 5.dp))
        }
    }
}
