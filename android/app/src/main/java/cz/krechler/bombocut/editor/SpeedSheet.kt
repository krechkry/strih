// Ported from Bombocut/Editor/SpeedSheet.swift (iOS ad3827a): Constant (0.1x to 100x on the bent scale, ticks
// snap) and Curve (the same graph scale, drag points, tap the line to add, delete, reset, playhead snap).
// Smooth slow motion: frames mixed between the slowed source frames (engine/SmoothSlowMo.kt).
// Not yet: the panel's own undo / redo, the speed label beside the finger, Apply to.
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.drawnPose

import cz.krechler.bombocut.model.Gain
import cz.krechler.bombocut.model.withDefaultTransition
import cz.krechler.bombocut.model.edgeOwner
import cz.krechler.bombocut.model.withDefaultEdgeTransition
import cz.krechler.bombocut.model.cutButtonTime
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.SpeedCurve
import cz.krechler.bombocut.model.SpeedPoint
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.log10
import kotlin.math.pow

object SpeedScale {
    private const val below = 1.0 / 3
    private const val bend = 0.5
    val ticks = listOf(0.1, 0.25, 0.5, 1.0, 2.0, 4.0, 10.0, 25.0, 100.0)

    /** Slider position 0...1: 0.1x to 1x on the first third, 1x to 100x on the rest (below 1x stretched). */
    fun position(v0: Double): Double {
        val v = v0.coerceIn(0.1, 100.0)
        if (v >= 1) return below + (1 - below) * log10(v) / 2
        return below * (1 - (-log10(v)).pow(bend))
    }

    fun speed(pos: Double): Double {
        val p = pos.coerceIn(0.0, 1.0)
        if (p >= below) return 10.0.pow((p - below) / (1 - below) * 2)
        return 10.0.pow(-(1 - p / below).pow(1 / bend))
    }

    private val logTop = log10(SpeedCurve.maxV)
    private val logBottom = log10(SpeedCurve.minV)
    private const val graphBend = 0.53
    private val oneAt get() = logTop / (logTop - logBottom)

    /** Graph height 0 (top, 15x) ... 1 (bottom, 0.05x), slow motion stretched. */
    fun graphY(v: Double): Double {
        val l = log10(maxOf(v, 1e-6))
        if (l >= 0) return (logTop - l) / (logTop - logBottom)
        val f = minOf(-l / -logBottom, 1.0).pow(graphBend)
        return oneAt + f * (1 - oneAt)
    }

    fun graphValue(y0: Double): Double {
        val y = y0.coerceIn(0.0, 1.0)
        val l = if (y <= oneAt) logTop - y * (logTop - logBottom) else -((y - oneAt) / (1 - oneAt)).pow(1 / graphBend) * -logBottom
        return 10.0.pow(l).coerceIn(SpeedCurve.minV, SpeedCurve.maxV)
    }
}

/** A typed clip length as speed (iOS SpeedSheet setLength): constant speed worked out from it, or the whole curve
 *  sped up or slowed down until the clip is that long (within the curve's limits). */
object SpeedLength {
    fun constant(original: Double, outer: Double, length: Double): Double =
        (original / (length * maxOf(outer, 0.01))).coerceIn(0.1, 100.0)

    fun curve(c: cz.krechler.bombocut.model.Clip, pts0: List<SpeedPoint>, length: Double): List<SpeedPoint> {
        var pts = pts0
        repeat(6) {
            val d = c.copy(speedCurve = pts).duration
            if (d <= 0 || abs(d - length) <= 1e-4) return pts
            val k = d / length
            pts = pts.map { SpeedPoint(it.t, (it.v * k).coerceIn(SpeedCurve.minV, SpeedCurve.maxV)) }
        }
        return pts
    }
}

@Composable
fun SpeedSheet(model: EditorModel, scrub: (Double) -> Unit) {
    val i = model.selectedIndex ?: return
    val clip = model.project.clips[i]
    var tab by remember(clip.id) { mutableStateOf(if (clip.hasCurve) 1 else 0) }
    var speed by remember(clip.id) { mutableStateOf(clip.speed) }
    var points by remember(clip.id) { mutableStateOf(clip.speedCurve ?: SpeedCurve.flat()) }
    var selected by remember(clip.id) { mutableStateOf<Int?>(null) }
    val originalDuration = clip.outPoint - clip.inPoint

    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        listOf("Constant", "Curve").forEachIndexed { k, title ->
            TextButton({
                if (tab != k) {
                    tab = k
                    if (k == 0) model.setSpeed(speed) else {
                        if (!clip.hasCurve) points = SpeedCurve.flat(speed)
                        model.setCurve(points)
                    }
                }
            }, Modifier.background(if (tab == k) Theme.accent else Theme.panel2, RoundedCornerShape(50)).height(36.dp)) {
                Text(loc(title), color = if (tab == k) Color.Black else Color.White, fontWeight = FontWeight.Bold)
            }
        }
    }

    fun durationLine(newDuration: Double) = Fmt.duration(originalDuration) + " → " + Fmt.duration(newDuration) + " ✎"
    // tap the length to type it: the speed follows (iOS askLength / setLength)
    var asking by remember(clip.id) { mutableStateOf<Double?>(null) }
    asking?.let { now ->
        var typed by remember(now) { mutableStateOf(cz.krechler.bombocut.app.Fmt.cFixed(now, 1)) }
        androidx.compose.material3.AlertDialog(
            onDismissRequest = { asking = null },
            title = { Text(loc("Clip length")) },
            text = {
                Column {
                    Text(loc("The speed changes to fit it"), color = Theme.muted)
                    androidx.compose.material3.OutlinedTextField(typed, { typed = it }, singleLine = true, suffix = { Text("s") },
                        keyboardOptions = androidx.compose.foundation.text.KeyboardOptions(keyboardType = androidx.compose.ui.text.input.KeyboardType.Decimal))
                }
            },
            confirmButton = { TextButton({
                val len = typed.replace(',', '.').toDoubleOrNull()
                asking = null
                if (len != null && len > 0) {
                    if (tab == 0) { speed = SpeedLength.constant(originalDuration, clip.outerSpeed, len); model.setSpeed(speed) }
                    else { points = SpeedLength.curve(clip, points, len); selected = null; model.setCurve(points) }
                }
            }) { Text(loc("Done")) } },
            dismissButton = { TextButton({ asking = null }) { Text(loc("Cancel")) } })
    }

    if (tab == 0) {
        Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.Bottom) {
            Text(Fmt.speed(speed), color = Color.White, fontSize = 44.sp, fontWeight = FontWeight.Black)
            Spacer(Modifier.weight(1f))
            Text(durationLine(originalDuration / maxOf(speed, 0.01)), color = Theme.muted, fontWeight = FontWeight.SemiBold,
                 modifier = Modifier.clickable { asking = originalDuration / maxOf(speed, 0.01) })
        }
        BSlider(SpeedScale.position(speed), 0.0..1.0, change = { v ->
            var s = SpeedScale.speed(v)
            for (t in SpeedScale.ticks) if (abs(SpeedScale.position(t) - v) < 0.0125) s = t
            speed = if (s >= 10) Math.round(s).toDouble() else Math.round(s * 100) / 100.0
        }, done = { model.setSpeed(speed) })
        BoxWithConstraints(Modifier.fillMaxWidth().height(16.dp)) {
            for (t in listOf(0.1, 0.5, 1.0, 2.0, 10.0, 100.0)) {
                Text(Fmt.speed(t), color = if (abs(speed - t) < 0.001) Theme.accent else Theme.muted, fontSize = 11.sp,
                     fontWeight = FontWeight.Bold,
                     modifier = Modifier.padding(start = (14.dp + (maxWidth - 28.dp) * SpeedScale.position(t).toFloat() - 10.dp).coerceAtLeast(0.dp)))
            }
        }
    } else {
        val preview = clip.copy(speedCurve = points).duration
        Row(Modifier.fillMaxWidth()) {
            Text(loc("Tap the line to add · slide to scrub"), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold,
                 modifier = Modifier.weight(1f))
            Text(durationLine(preview), color = Theme.muted, fontWeight = FontWeight.SemiBold, modifier = Modifier.clickable { asking = preview })
        }
        val head = model.playheadU(i)
        CurveGraph(points, selected, head,
            change = { pts, sel -> points = pts; selected = sel },
            commit = { model.setCurve(points) },
            scrubU = { u -> scrub(model.timeAtU(i, u)) })
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            TextButton({ points = SpeedCurve.flat(1.0); selected = null; model.setCurve(points) },
                Modifier.background(Theme.panel2, RoundedCornerShape(50))) { Text(loc("Reset curve"), color = Color.White) }
            val sel = selected
            TextButton({
                if (sel != null && sel > 0 && sel < points.size - 1) {
                    points = points.toMutableList().also { it.removeAt(sel) }; selected = null; model.setCurve(points)
                }
            }, Modifier.background(Theme.panel2, RoundedCornerShape(50)), enabled = sel != null && sel > 0 && sel < points.size - 1) {
                Text(loc("Delete"), color = Color.White)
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
private fun CurveGraph(points: List<SpeedPoint>, selected: Int?, head: Double?,
                       change: (List<SpeedPoint>, Int?) -> Unit, commit: () -> Unit, scrubU: (Double) -> Unit) {
    var drag by remember { mutableStateOf<Int?>(null) }   // point index, -1 scrubbing
    var grabHead by remember { mutableStateOf<Double?>(null) }
    var pts by remember { mutableStateOf(points) }
    LaunchedEffect(points) { pts = points }

    Box(
        Modifier.fillMaxWidth().height(190.dp).background(Theme.panel2, RoundedCornerShape(14.dp))
            .pointerInput(Unit) {
                val w = size.width.toFloat(); val h = size.height.toFloat()
                fun yFor(v: Double) = (SpeedScale.graphY(v) * h).toFloat()
                fun pointAt(o: Offset): Int? = pts.indices.filter { hypot((pts[it].t * w).toFloat() - o.x, yFor(pts[it].v) - o.y) < 26 * density }
                    .minByOrNull { hypot((pts[it].t * w).toFloat() - o.x, yFor(pts[it].v) - o.y) }
                fun onLine(o: Offset): Boolean { val u = o.x / w; return abs(yFor(SpeedCurve.value(pts, u.toDouble())) - o.y) < 18 * density && u > 0.02 && u < 0.98 }
                detectTapGestures { o ->
                    val p = pointAt(o)
                    if (p != null) { change(pts, p); scrubU(pts[p].t); return@detectTapGestures }
                    if (onLine(o)) {
                        val u = (o.x / w).toDouble()
                        if (pts.none { abs(it.t - u) < 0.03 }) {
                            val n = SpeedPoint(u, Math.round(SpeedCurve.value(pts, u) * 100) / 100.0)
                            val list = (pts + n).sortedBy { it.t }
                            pts = list; change(list, list.indexOf(n)); commit()
                        }
                    } else scrubU((o.x / w).toDouble().coerceIn(0.0, 1.0))
                }
            }
            .pointerInput(Unit) {
                val w = size.width.toFloat(); val h = size.height.toFloat()
                fun yFor(v: Double) = (SpeedScale.graphY(v) * h).toFloat()
                detectDragGestures(
                    onDragStart = { o ->
                        grabHead = head
                        val p = pts.indices.filter { hypot((pts[it].t * w).toFloat() - o.x, yFor(pts[it].v) - o.y) < 26 * density }
                            .minByOrNull { hypot((pts[it].t * w).toFloat() - o.x, yFor(pts[it].v) - o.y) }
                        drag = when {
                            p != null -> p
                            abs(yFor(SpeedCurve.value(pts, (o.x / w).toDouble())) - o.y) < 18 * density -> {
                                val u = (o.x / w).toDouble()
                                val n = SpeedPoint(u, Math.round(SpeedCurve.value(pts, u) * 100) / 100.0)
                                pts = (pts + n).sortedBy { it.t }
                                pts.indexOf(n)
                            }
                            else -> -1
                        }
                        drag?.takeIf { it >= 0 }?.let { change(pts, it) }
                    },
                    onDragEnd = { if ((drag ?: -1) >= 0) commit(); drag = null },
                    onDragCancel = { drag = null },
                ) { change, _ ->
                    val i = drag ?: return@detectDragGestures
                    val at = change.position
                    if (i < 0) { scrubU((at.x / w).toDouble().coerceIn(0.0, 1.0)); return@detectDragGestures }
                    var p = pts[i]
                    if (i > 0 && i < pts.size - 1) {
                        val lo = pts[i - 1].t + 0.02; val hi = pts[i + 1].t - 0.02
                        var t = (at.x / w).toDouble()
                        val gh = grabHead
                        if (gh != null && abs((gh - t) * w) < 10 * density && gh > lo && gh < hi) t = gh
                        p = p.copy(t = t.coerceIn(lo, hi))
                    }
                    var v = SpeedScale.graphValue((at.y / h).toDouble())
                    if (abs(log10(v)) < 0.04) v = 1.0
                    p = p.copy(v = Math.round(v * 100) / 100.0)
                    val moved = p.t != pts[i].t
                    pts = pts.toMutableList().also { it[i] = p }
                    change(pts, i)
                    if (moved || i == 0 || i == pts.size - 1) scrubU(p.t)
                }
            },
    ) {
        Canvas(Modifier.fillMaxWidth().height(190.dp)) {
            val w = size.width; val h = size.height
            fun yFor(v: Double) = (SpeedScale.graphY(v) * h).toFloat()
            for (v in listOf(15.0, 4.0, 1.0, 0.5, 0.25, 0.1)) {
                val y = yFor(v).coerceIn(1f, h - 1)
                drawLine(Color.White.copy(alpha = if (v == 1.0) 0.3f else 0.12f), Offset(0f, y), Offset(w, y), strokeWidth = density,
                         pathEffect = if (v == 1.0) null else PathEffect.dashPathEffect(floatArrayOf(4 * density, 4 * density)))
            }
            val path = Path()
            for (k in 0..120) {
                val u = k / 120.0
                val x = (u * w).toFloat(); val y = yFor(SpeedCurve.value(pts, u))
                if (k == 0) path.moveTo(x, y) else path.lineTo(x, y)
            }
            drawPath(path, Theme.accent, style = Stroke(3 * density))
            head?.let { val x = (it * w).toFloat().coerceIn(1f, w - 1); drawLine(Color.White, Offset(x, 0f), Offset(x, h), strokeWidth = 2 * density) }
            pts.forEachIndexed { k, p ->
                val c = Offset((p.t * w).toFloat(), yFor(p.v))
                val r = (if (k == selected) 10 else 8) * density
                drawCircle(if (k == selected) Theme.accent else Theme.panel2, r, c)
                drawCircle(if (k == selected) Color.Black else Color.White, r, c, style = Stroke(2.5f * density))
            }
        }
        drag?.takeIf { it >= 0 && it < pts.size }?.let {
            Text(fmtSpeed(pts[it].v), color = Color.Black, fontWeight = FontWeight.Black,
                 modifier = Modifier.align(Alignment.TopCenter).padding(6.dp).background(Theme.accent, RoundedCornerShape(50)).padding(horizontal = 10.dp, vertical = 4.dp))
        }
    }
}

private fun fmtSpeed(v: Double) = cz.krechler.bombocut.app.fmt(if (v < 1) "%.2fx" else "%.1fx", v)

/** Where the playhead is along clip i (0...1 of its source), nil when it is on another clip. */
fun EditorModel.playheadU(i: Int): Double? {
    val c = project.clips[i]
    val start = project.clipStarts[i]
    if (currentTime < start - 1e-6 || currentTime > start + c.duration + 1e-6) return null
    val len = c.outPoint - c.inPoint
    if (len <= 0) return null
    return ((c.retime.source(currentTime - start) - c.inPoint) / len).coerceIn(0.0, 1.0)
}

/** Timeline time of position u (0...1 of clip i's source). */
fun EditorModel.timeAtU(i: Int, u: Double): Double {
    val c = project.clips[i]
    val src = c.inPoint + u.coerceIn(0.0, 1.0) * (c.outPoint - c.inPoint)
    return project.clipStarts[i] + minOf(c.retime.local(src), maxOf(c.duration - 0.001, 0.0))
}

@Composable
fun VolumeSheet(model: EditorModel) {
    val i = model.selectedIndex ?: return
    val c = model.project.clips[i]
    var vol by remember(c.id) { mutableStateOf(c.volume) }
    var fin by remember(c.id) { mutableStateOf(c.fadeIn) }
    var fout by remember(c.id) { mutableStateOf(c.fadeOut) }
    val most = maxOf(0.1, minOf(cz.krechler.bombocut.model.Fade.most, c.duration / 2))
    Text(loc("Volume"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(verticalAlignment = Alignment.CenterVertically) {
        // in dB: left end silent, middle 0 dB, right end +32 dB (see Gain)
        Box(Modifier.weight(1f)) {
            BSlider(Gain.position(vol), 0.0..1.0, { vol = Gain.fromPosition(it) }, { model.setVolume(vol) })
        }
        Text(Gain.label(vol), color = Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.padding(start = 12.dp).width(66.dp), textAlign = androidx.compose.ui.text.style.TextAlign.End)
    }
    for ((title, value, set) in listOf(
        Triple("Fade in", fin, { v: Double -> fin = v }),
        Triple("Fade out", fout, { v: Double -> fout = v }))) {
        Row { Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
              Text(if (value < 0.05) loc("Off") else cz.krechler.bombocut.app.fmt("%.1f s", minOf(value, most)), color = Color.White) }
        BSlider(minOf(value, most), 0.0..most, set, { model.setClipFade(fin, fout) })
    }
    ApplyAllRow(model, ApplyKind.volume)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.volume)
}

// MARK: Aspect (iOS CanvasSheet)

/** The shapes a video can have (iOS CanvasSheet.presets). */
val canvasPresets = listOf(9.0 to 16.0, 4.0 to 5.0, 1.0 to 1.0, 4.0 to 3.0, 16.0 to 9.0, 2.39 to 1.0)

fun EditorModel.setCanvas(c: cz.krechler.bombocut.model.Canvas) {
    if (project.canvas == c) return
    mutate { it.copy(canvas = c) }
}

/** The video's shape: a row of outlines with their ratio; picking one closes the panel. */
@Composable
fun CanvasSheet(model: EditorModel, close: () -> Unit) {
    Row(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for ((w, h) in canvasPresets) {
            val c = cz.krechler.bombocut.model.Canvas(w, h)
            val on = kotlin.math.abs(model.project.canvas.aspect - w / h) < 0.005
            Column(
                Modifier.weight(1f).height(74.dp)
                    .background(if (on) Theme.accent.copy(alpha = 0.1f) else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
                    .clickable { if (!on) model.setCanvas(c); close() },
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center,
            ) {
                val bw = if (w >= h) 30f else 30f * (w / h).toFloat()
                val bh = if (w >= h) 30f * (h / w).toFloat() else 30f
                Box(Modifier.size(bw.dp, bh.dp)
                    .background(if (on) Theme.accent.copy(alpha = 0.25f) else Color.Transparent, androidx.compose.foundation.shape.RoundedCornerShape(3.dp))
                    .border(2.dp, if (on) Theme.accent else Color.White.copy(alpha = 0.8f), androidx.compose.foundation.shape.RoundedCornerShape(3.dp)))
                androidx.compose.foundation.layout.Spacer(Modifier.height(7.dp))
                Text(c.label, color = if (on) Theme.accent else Color.White, fontWeight = FontWeight.Black, fontSize = 13.sp, maxLines = 1)
            }
        }
    }
}

// MARK: Fill / Reset (iOS EditorModel.fitClip, resetTransform)

/** Fill the canvas with the picked clip (no black bars), or fit it back. Older clips stored "fill" as a mode:
 *  it is folded into the scale so everything stays where it was. Keyframed moves get the same placement. */
fun EditorModel.fitClip(fill: Boolean) {
    val i = selectedIndex ?: return
    val a0 = project.canvas.aspect
    mutate { p ->
        var c = p.clips[i]
        val a = c.aspect ?: a0
        val fitB = cz.krechler.bombocut.model.Clip.baseFraction(a, false, a0)
        val fillB = cz.krechler.bombocut.model.Clip.baseFraction(a, true, a0)
        val fillScale = fillB.first / maxOf(fitB.first, 1e-6)
        val t = cz.krechler.bombocut.model.ClipTransform(scale = if (fill) fillScale else 1.0)
        c = c.copy(fill = false, transform = t,
                   keyframes = c.keyframes.map { k -> k.copy(look = k.look.copy(transform = t)) })
        p.copy(clips = p.clips.toMutableList().also { it[i] = c })
    }
}

/** Fill (or fit) every clip, keyframes too (iOS fitAll, the Fill button's hold menu). One undo step. */
fun EditorModel.fitAll(fill: Boolean) {
    val a0 = project.canvas.aspect
    mutate { p ->
        p.copy(clips = p.clips.map { c ->
            val a = c.aspect ?: a0
            val fitB = cz.krechler.bombocut.model.Clip.baseFraction(a, false, a0)
            val fillB = cz.krechler.bombocut.model.Clip.baseFraction(a, true, a0)
            val t = cz.krechler.bombocut.model.ClipTransform(scale = if (fill) fillB.first / maxOf(fitB.first, 1e-6) else 1.0)
            c.copy(fill = false, transform = t, keyframes = c.keyframes.map { k -> k.copy(look = k.look.copy(transform = t)) })
        })
    }
}

/** A captions track moved off the middle or turned (iOS captionsMoved). */
fun EditorModel.captionsMoved(k: Int): Boolean =
    project.captionTracks.getOrNull(k)?.style?.let { it.x != 0.0 || it.rotation != 0.0 } ?: false

/** Captions back to the middle, straight (iOS resetCaptionPlacement). */
fun EditorModel.resetCaptionPlacement(k: Int) {
    if (!captionsMoved(k)) return
    mutate { p -> p.copy(captionTracks = p.captionTracks.toMutableList().also { it[k] = it[k].copy(style = it[k].style.copy(x = 0.0, rotation = 0.0)) }) }
}

/** Back to fitted, in the middle, upright. */
fun EditorModel.resetTransform() {
    val i = selectedIndex ?: return
    val t = cz.krechler.bombocut.model.ClipTransform()
    mutate { p ->
        val c = p.clips[i]
        p.copy(clips = p.clips.toMutableList().also {
            it[i] = c.copy(fill = false, transform = t, keyframes = c.keyframes.map { k -> k.copy(look = k.look.copy(transform = t)) })
        })
    }
}

// MARK: Transform (iOS TransformTabView, the clip's placement; crop, stretch, anchor and 3D not yet)

/** The picked clip's source time under the playhead (null when the playhead is off it). */
val EditorModel.selectedSource: Double?
    get() {
        val i = selectedIndex ?: return null
        val c = project.clips[i]
        val local = currentTime - project.clipStarts[i]
        if (local < -0.001 || local > c.duration + 0.001) return null
        return c.retime.source(local.coerceIn(0.0, c.duration))
    }

/** The playhead moved onto the picked clip when it is elsewhere (iOS playheadIntoSelected, before Transform). */
fun EditorModel.playheadIntoSelected() {
    selectedStack?.let { st -> project.stackTime(st)?.let { (a, b) -> if (currentTime < a || currentTime > b) currentTime = a + 0.01 }; return }
    val i = selectedIndex ?: return
    val start = project.clipStarts[i]
    val end = start + project.clips[i].duration
    if (currentTime < start || currentTime > end) currentTime = start + 0.01
}

/** The keyframe under the playhead (within a frame), if there is one. */
/** A keyframe under the playhead for what is picked (clip, Stack or layer): the diamond lights up. */
val EditorModel.anyKeyframeHere: Boolean
    get() {
        val ks = keySet ?: return false
        return ks.times.any { kotlin.math.abs(it - ks.now) < 1.0 / 30 }
    }

val EditorModel.keyframeHere: cz.krechler.bombocut.model.Keyframe?
    get() {
        val i = selectedIndex ?: return null
        val s = selectedSource ?: return null
        return project.clips[i].keyframes.firstOrNull { kotlin.math.abs(it.t - s) < 1.0 / 30 }
    }

/** The last keyframe is gone: its crop becomes the fixed one (one without a crop leaves the fixed one alone). */
private fun lastCrop(key: cz.krechler.bombocut.model.CropRect?, fixed: cz.krechler.bombocut.model.CropRect?) =
    if (key == null) fixed else key.takeIf { !it.isEmpty }

/** The diamond (iOS keyframe button): a keyframe at the playhead with the look it has there, or that one gone. */
fun EditorModel.toggleKeyframe() {
    // a Stack: its own keyframes in Stack time (iOS toggleKeyframe on a Stack)
    selectedStack?.let { st ->
        val l = stackLocal ?: return
        val here = st.keyframes.firstOrNull { kotlin.math.abs(it.t - l) < 1.0 / 30 }
        changeStack { s ->
            val keys = if (here != null) s.keyframes.filter { it.id != here.id }
                       else (s.keyframes + s.keyAt(l).copy(crop = s.cropAt(l))).sortedBy { it.t }
            // the last one gone: the picture stays as it was there, its crop too
            if (keys.isEmpty() && here != null) s.withLook(here.look).copy(keyframes = keys, crop = lastCrop(here.crop, s.crop)) else s.copy(keyframes = keys)
        }
        return
    }
    // a layer: its placement keys (iOS OverlayKey)
    selectedOverlay?.let { o ->
        val l = currentTime - o.start
        if (l < -1e-3 || l > o.duration + 1e-3) return
        val here = o.keys.firstOrNull { kotlin.math.abs(it.t - l) < 1.0 / 30 }
        changeOverlay(o.id) { x ->
            if (here != null) {
                val keys = x.keys.filter { it.id != here.id }
                if (keys.isEmpty()) x.copy(keys = keys, transform = here.transform, opacity = here.opacity, crop = lastCrop(here.crop, x.crop)) else x.copy(keys = keys)
            } else {
                // a picture or video: the key keeps the crop showing there, so it can change from here on (iOS 1.4.1)
                val k = x.cutKey(currentTime)
                x.copy(keys = (x.keys + if (x.isMedia) k.copy(crop = x.cropAt(currentTime)) else k).sortedBy { it.t })
            }
        }
        return
    }
    val i = selectedIndex ?: return
    val s = selectedSource ?: return
    val c = project.clips[i]
    val here = keyframeHere
    val keys = if (here != null) c.keyframes.filter { it.id != here.id }
               else (c.keyframes + c.keyAt(s).copy(crop = c.cropAt(s))).sortedBy { it.t }
    // the last keyframe gone: the look it had stays as the clip's own
    val n = if (keys.isEmpty() && here != null) c.withStaticLook(here.look).copy(keyframes = keys, crop = lastCrop(here.crop, c.crop)) else c.copy(keyframes = keys)
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = n }) }
}

/** The picked clip's placement, one undo step. With keyframes it changes the keyframe under the playhead (or adds
 *  one there), like iOS; without, the clip's own placement. */
fun EditorModel.setTransform(change: (cz.krechler.bombocut.model.ClipTransform) -> cz.krechler.bombocut.model.ClipTransform) {
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val n = if (c.keyframes.isEmpty()) {
        val t = change(c.transform)
        if (t == c.transform) return
        c.copy(transform = t)
    } else {
        val s = selectedSource ?: return
        val here = keyframeHere
        val look = here?.look ?: c.look(s)
        val t = change(look.transform)
        if (t == look.transform) return
        val k = (here ?: c.keyAt(s)).copy(look = look.copy(transform = t))
        c.copy(keyframes = (c.keyframes.filter { it.id != k.id } + k).sortedBy { it.t })
    }
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = n }) }
}

@Composable
fun TransformSheet(model: EditorModel) {
    val i = model.selectedIndex ?: return
    val c = model.project.clips[i]
    val shown = if (c.keyframes.isEmpty()) c.transform else c.look(model.selectedSource ?: c.inPoint).transform
    var t by remember(c.id, shown) { mutableStateOf(shown) }
    // the diamond: a keyframe here (lime while the playhead sits on one), how many the clip has
    val here = model.keyframeHere != null
    Row(Modifier.clickable { model.toggleKeyframe() }, verticalAlignment = Alignment.CenterVertically) {
        Text(loc(if (here) "Delete keyframe" else "Add keyframe"), color = Color.White, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
        if (c.keyframes.isNotEmpty()) Text("${c.keyframes.size}", color = Theme.muted, fontWeight = FontWeight.Bold,
                                           modifier = Modifier.padding(end = 10.dp))
        Box(Modifier.size(40.dp).clickable { model.toggleKeyframe() }, contentAlignment = Alignment.Center) {
            Box(Modifier.size(18.dp).graphicsLayer { rotationZ = 45f }
                .background(if (here) Theme.accent else Color.Transparent)
                .border(2.dp, if (here) Theme.accent else Color.White))
        }
    }
    @Composable
    fun row(title: String, text: String, value: Double, range: ClosedFloatingPointRange<Double>,
            set: (cz.krechler.bombocut.model.ClipTransform, Double) -> cz.krechler.bombocut.model.ClipTransform,
            zero: (cz.krechler.bombocut.model.ClipTransform) -> cz.krechler.bombocut.model.ClipTransform) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            // the value in its own box, lime when keyframed here (iOS TransformSheet)
            val keyed = model.keyframeHere != null
            Text(text, color = if (keyed) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp,
                 textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.background(if (keyed) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
                     .clickable { model.setTransform(zero) }.widthIn(min = 58.dp).padding(horizontal = 6.dp, vertical = 5.dp))
        }
        androidx.compose.runtime.CompositionLocalProvider(LocalSliderKeyed provides (model.keyframeHere != null)) {
            SliderReset({ model.setTransform(zero) }) { BSlider(value, range, { v -> t = set(t, v) }, { model.setTransform { t } }) }
        }
    }
    Text(loc("Position"), color = Color.White, fontWeight = FontWeight.Black)
    row("X", "${Math.round(t.x * 100)} %", t.x * 100, -100.0..100.0, { tr, v -> tr.copy(x = v / 100) }, { it.copy(x = 0.0) })
    row("Y", "${Math.round(t.y * 100)} %", t.y * 100, -100.0..100.0, { tr, v -> tr.copy(y = v / 100) }, { it.copy(y = 0.0) })
    // scale on a log slider (10 % ... 500 %, even steps for zooming in and out)
    row("Scale", "${Math.round(t.scale * 100)} %", kotlin.math.log2(maxOf(t.scale, 0.01)), kotlin.math.log2(0.1)..kotlin.math.log2(5.0),
        { tr, v -> tr.copy(scale = Math.pow(2.0, v)) }, { it.copy(scale = 1.0) })
    row("Rotation", "${Math.round(Math.toDegrees(t.rotation))}°", Math.toDegrees(t.rotation), -180.0..180.0,
        { tr, v -> tr.copy(rotation = Math.toRadians(v)) }, { it.copy(rotation = 0.0) })
    // a value tapped goes back to its start; Reset sets everything back
    Text(loc("Reset"), color = Color.White, fontWeight = FontWeight.Bold,
         modifier = Modifier.background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
             .clickable { model.resetTransform() }.padding(horizontal = 14.dp, vertical = 8.dp))
    // its placement on clips of the other kinds, layers and Stacks (iOS 1.5 24)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.transform)
}

// MARK: Transitions between clips (iOS openTransitionForSelection, setCutTransition, MotionBlurSheet's cut page)

/** The picked clip's or Stack's clips on the timeline (first, last index). */
val EditorModel.transitionRange: IntRange?
    get() {
        selectedStack?.let { st -> return project.stackRange(st) }
        return selectedIndex?.let { it..it }
    }

/** The cut the Transition panel shows: into the picked clip (or Stack) at its start, out of it at its end; null at
 *  the start or end of the video (then its own way in from black or out to black). */
val EditorModel.transitionCutForSelection: Int?
    get() {
        val r = transitionRange ?: return null
        return if (transitionAtStart) (r.first - 1).takeIf { it >= 0 } else r.last.takeIf { it + 1 < project.clips.size }
    }

/** Opens the Transition panel the way iOS does: a clip at its end (the last clip at its start), a Stack at its start. */
fun EditorModel.openTransitionForSelection() {
    transitionEdge = null
    val r = transitionRange ?: return
    transitionAtStart = selectedStack != null || r.last + 1 >= project.clips.size && r.first > 0
}

/**
 * The round button on a cut (nothing selected, iOS quickTransition, 1.5 10): nothing is added (the panel opens on None
 * until one is picked), the Transition panel is on that cut: clip k + 1 picked at its start, the playhead in the
 * middle of the transition.
 */
fun EditorModel.quickTransition(cut: Int) {
    if (cut < 0 || cut + 1 >= project.clips.size) return
    // iOS 1.5 10: the panel opens on None, nothing is added until a transition is picked
    selectedOverlayID = null; selectedAudioID = null; selectedCue = null; selectedStackID = null
    selectedClipID = project.clips[cut + 1].id
    transitionAtStart = true
    transitionEdge = null
    currentTime = project.cutButtonTime(cut)
}

/**
 * Half a button on the video's start or end (iOS 19 quickEdgeTransition): a fade from / to black when there is no way
 * in / out yet (one undo step), then the Transition panel on that edge with only the ways that work against black.
 */
fun EditorModel.quickEdgeTransition(start: Boolean) {
    val owner = project.edgeOwner(start) ?: return
    // iOS 1.5 10: the panel opens on None, nothing is added until a transition is picked
    selectedOverlayID = null; selectedAudioID = null; selectedCue = null; selectedClipID = null; selectedStackID = null
    when (owner) {
        is cz.krechler.bombocut.model.EdgeOwner.OfClip -> selectedClipID = project.clips[owner.index].id
        is cz.krechler.bombocut.model.EdgeOwner.OfStack -> selectedStackID = project.stacks[owner.index].id
    }
    transitionAtStart = start
    transitionEdge = start
    transitionRange?.let { r ->
        val starts = project.clipStarts
        currentTime = if (start) starts[r.first] else maxOf(starts[r.first], starts[r.last] + project.clips[r.last].duration - 1.0 / 30)
    }
}

/** Nothing picked, dragged or being picked: the cuts get their round transition buttons (iOS showCutButtons). */
val EditorModel.showCutButtons: Boolean get() =
    selectedClipID == null && selectedStackID == null && selectedOverlayID == null && selectedAudioID == null &&
        selectedCue == null && stackPick == null && captionPick == null && applyPick == null && captionTrackPick == null &&
        trackPick == null && pinPick == null && stackTrackPick == null

/** The picked clip's or Stack's own way in / out (iOS setClipAnim), one undo step. */
fun EditorModel.setClipAnim(a: cz.krechler.bombocut.model.AnimPair) {
    if (selectedStack != null) { changeStack { it.copy(anim = a) }; return }
    val i = selectedIndex ?: return
    if (project.clips[i].anim == a) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(anim = a) }) }
}

/** Longest transition at cut k (iOS maxCutDuration): under half of each clip, plus the footage past their ends. */
fun EditorModel.maxCutDuration(k: Int): Double {
    if (k < 0 || k + 1 >= project.clips.size) return 0.5
    val a = project.clips[k]; val b = project.clips[k + 1]
    val capA = a.duration * 0.45; val capB = b.duration * 0.45
    val most = minOf(capB + minOf(b.headHandle, capA), capA + minOf(a.tailHandle, capB))
    return maxOf(0.1, maxOf(minOf(capA, capB), most))
}

/** The transition at cut k (between clip k and k + 1); None takes it away. One undo step. */
fun EditorModel.setCutTransition(k: Int, kind: cz.krechler.bombocut.model.MotionAnim) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val old = project.clips[k + 1].cut
    mutate { p ->
        val cut = if (kind == cz.krechler.bombocut.model.MotionAnim.none) null else {
            // a smooth cut is a few frames; the others start at half a second
            var d = old?.duration ?: cz.krechler.bombocut.model.Defaults.transitionLength
            if (kind == cz.krechler.bombocut.model.MotionAnim.smooth && old?.kind != kind) d = 0.2
            if (kind != cz.krechler.bombocut.model.MotionAnim.smooth && old?.kind == cz.krechler.bombocut.model.MotionAnim.smooth) d = cz.krechler.bombocut.model.Defaults.transitionLength
            (old ?: cz.krechler.bombocut.model.CutTransition()).copy(kind = kind, duration = d, handles = true, style = null)
        }
        p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = cut) })
    }
}

/** A transition look at cut k (iOS setCutStyle): a fade with the look over it, its factory settings. */
fun EditorModel.setCutStyle(k: Int, kind: cz.krechler.bombocut.model.CutStyleKind) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val old = project.clips[k + 1].cut
    if (old?.style?.kind == kind) return
    var d = old?.duration ?: cz.krechler.bombocut.model.Defaults.transitionLength
    if (old?.kind == cz.krechler.bombocut.model.MotionAnim.smooth) d = cz.krechler.bombocut.model.Defaults.transitionLength
    val cut = cz.krechler.bombocut.model.CutTransition(kind = cz.krechler.bombocut.model.MotionAnim.fade, duration = d, handles = true,
                                                      style = cz.krechler.bombocut.model.CutStyle.factory(kind))
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = cut) }) }
}

fun EditorModel.setCutDuration(k: Int, d: Double) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val old = project.clips[k + 1].cut ?: return
    if (old.duration == d) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = old.copy(duration = d, handles = true)) }) }
}

@Composable
fun TransitionSheet(model: EditorModel) {
    val r = model.transitionRange ?: return
    val stack = model.selectedStack
    // iOS 1.4 ClipAnimSheet: no Start / End switch; the cut the panel was opened on (the round button on a cut
    // opens that cut), else the clip's own way in and out
    // opened from a half button on the video's start or end: only that way in / out, against black (iOS 19 edgeEditor)
    model.transitionEdge?.let { e ->
        val n = model.project.clips.size
        if (if (e) r.first == 0 else r.last == n - 1) {
            val anim = stack?.anim ?: model.project.clips[r.first].anim
            val length = stack?.let { model.project.stackTime(it)?.let { t -> t.second - t.first } } ?: model.project.clips[r.first].duration
            Text(loc(if (e) "In" else "Out"), color = Color.White, fontWeight = FontWeight.Black)
            Text(loc(if (e) "From black" else "To black"), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
            AnimEditor(anim, length, { model.setClipAnim(it) }, only = e, preview = { model.previewEdge(it) })
            return
        }
    }
    val k = model.transitionCutForSelection
    var adjusting by remember(k, model.selectedClipID, model.selectedStackID) { mutableStateOf(false) }
    if (k != null) CutEditor(model, k, title = stack == null, adjusting = adjusting) { adjusting = it }
    // a Stack's own ways in and out; a single clip's way in from black and out to black
    if ((stack != null && !adjusting) || (stack == null && k == null)) {
        val anim = stack?.anim ?: model.project.clips[r.first].anim
        val length = stack?.let { model.project.stackTime(it)?.let { t -> t.second - t.first } } ?: model.project.clips[r.first].duration
        if (stack != null) {
            if (k == null) Text(loc("Transition"), color = Color.White, fontWeight = FontWeight.Black)
            Text(loc("The stack's own way in and out").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        } else Text(loc("Transition"), color = Color.White, fontWeight = FontWeight.Black)
        AnimEditor(anim, length, { model.setClipAnim(it) }, preview = { model.previewClipAnim() })
        if (stack == null) ApplyAllRow(model, ApplyKind.animation)
        CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.anim)
    }
}

/**
 * A library tile (iOS LibraryTile, transitions and effects): the name, tap picks it; with details, a Fine-tune
 * button under it that picks it and opens them. iOS plays a little picture of it; Android shows the name.
 */
@Composable
fun LibraryTile(title: String, selected: Boolean, modifier: Modifier = Modifier, pick: () -> Unit, adjust: (() -> Unit)? = null, badge: Int? = null,
                /** iOS 1.4 31: the heart (favorites), held or tapped; null: no heart (None). */
                liked: Boolean? = null, toggleLike: (() -> Unit)? = null) {
    val shape = androidx.compose.foundation.shape.RoundedCornerShape(12.dp)
    Column(modifier.background(Theme.panel2, shape).border(2.5.dp, if (selected) Theme.accent else Color.Transparent, shape).padding(6.dp),
           horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Box(Modifier.fillMaxWidth().height(52.dp).background(Color.White.copy(alpha = 0.05f), androidx.compose.foundation.shape.RoundedCornerShape(8.dp))
                .then(if (toggleLike != null) Modifier.androidx_combinedClickable(pick, toggleLike) else Modifier.clickable(onClick = pick)), contentAlignment = Alignment.Center) {
            Text(loc(title), color = if (selected) Theme.accent else Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp, maxLines = 2,
                 textAlign = androidx.compose.ui.text.style.TextAlign.Center, modifier = Modifier.padding(horizontal = 4.dp))
            if (liked != null && toggleLike != null)
                Text(if (liked) "\u2665\uFE0E" else "\u2661\uFE0E", color = if (liked) Theme.accent else Color.White.copy(alpha = 0.45f), fontSize = 13.sp,
                     modifier = Modifier.align(Alignment.TopStart).clickable(onClick = toggleLike).padding(horizontal = 5.dp, vertical = 2.dp))
            // iOS 1.5 13: with two or more effects on, each shows its number in the order
            if (badge != null) Text("$badge", color = Color.Black, fontWeight = FontWeight.Black, fontSize = 11.sp,
                textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                modifier = Modifier.align(Alignment.TopEnd).padding(3.dp).size(18.dp).background(Theme.accent, androidx.compose.foundation.shape.CircleShape))
        }
        if (adjust != null) {
            Text(loc("Fine-tune"), color = if (selected) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 11.sp, maxLines = 1,
                 textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.fillMaxWidth().height(26.dp).background(if (selected) Theme.accent else Color.White.copy(alpha = 0.08f), androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable(onClick = adjust).padding(top = 5.dp))
        } else Spacer(Modifier.height(26.dp))
    }
}

/** A grid of library tiles, `columns` across (iOS Device.grid(3)). */
@Composable
fun <T> LibraryGrid(items: List<T>, columns: Int = 3, tile: @Composable (T, Modifier) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (row in items.chunked(columns)) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (it in row) tile(it, Modifier.weight(1f))
            repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
        }
    }
}

/** The top of a details page (iOS AdjustHeader): back to the library and the name of what is adjusted. */
@Composable
fun AdjustHeader(title: String, back: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("\u2039", color = Color.White, fontWeight = FontWeight.Black, fontSize = 22.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
             modifier = Modifier.size(36.dp).background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50)).clickable(onClick = back))
        Text(loc(title), color = Color.White, fontWeight = FontWeight.Black)
    }
}

/** The transition at cut k between two clips (iOS cutEditor): Length on top, the library, or a look's details. */
@Composable
private fun CutEditor(model: EditorModel, k: Int, title: Boolean, adjusting: Boolean, setAdjusting: (Boolean) -> Unit) {
    val cut = model.project.clips[k + 1].cut
    val style = cut?.style
    val current = cut?.kind ?: cz.krechler.bombocut.model.MotionAnim.none
    if (adjusting && style != null) {
        AdjustHeader(style.kind.title) { setAdjusting(false) }
        // the look's own settings (iOS CutStyleControls)
        CutStyleControls(style) { n -> model.setCutStyleSettings(k, n) }
        return
    }
    if (adjusting && cut != null && cut.moves) {
        // a zoom, slide or pop (iOS TRANS-00 cutEditor): how snappy the move is and its motion blur
        AdjustHeader(if (current == cz.krechler.bombocut.model.MotionAnim.fade) "Crossfade" else current.title) { setAdjusting(false) }
        CutMotionSlider("Snappiness", cut.snapAmount, 0.0..1.0, { "${Math.round(it * 100)}" }, cz.krechler.bombocut.model.CutTransition.defaultSnap) {
            model.setCutMotion(k, snap = it)
        }
        CutMotionSlider("Motion blur", cut.shutterAngle, 0.0..360.0, { "${Math.round(it)}°" }, cz.krechler.bombocut.model.CutTransition.defaultShutter) {
            model.setCutMotion(k, shutter = Math.round(it).toDouble())
        }
        return
    }
    if (title) Text(loc("Transition"), color = Color.White, fontWeight = FontWeight.Black)
    if (cut != null) {
        val maxLen = model.maxCutDuration(k)
        val range = if (current == cz.krechler.bombocut.model.MotionAnim.smooth && style == null) 0.04..maxOf(0.08, minOf(0.6, maxLen))
                    else 0.1..maxOf(0.2, minOf(3.0, maxLen))
        var len by remember(k, cut.duration) { mutableStateOf(cut.duration) }
        Row {
            Text(loc("Length"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(cz.krechler.bombocut.app.fmt("%.1f s", len), color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(len.coerceIn(range), range, { len = it }, { model.setCutDuration(k, len) })
    }
    // the plain kinds (the moving ones with Fine-tune for snappiness and motion blur), then the 1.4 looks
    // Favorites, All and the categories on top (iOS 1.4 31); None always first
    val items = transitionTiles.filter { it != cz.krechler.bombocut.model.MotionAnim.none }
    LibraryShelfView(cz.krechler.bombocut.model.LibraryShelf.Library.transitions,
                     cz.krechler.bombocut.model.LibraryShelf.used(cz.krechler.bombocut.model.LibraryShelf.transitionCategories, items.map { cz.krechler.bombocut.model.LibraryShelf.transitionCategories(it) }),
                     "No favorites yet. Tap the heart on a transition (or hold it) to keep it here, in every project.") { shelf, favorites, toggle ->
    val shown = listOf<Any>(cz.krechler.bombocut.model.MotionAnim.none) + cz.krechler.bombocut.model.LibraryShelf.filter(items, shelf, favorites,
        { cz.krechler.bombocut.model.LibraryShelf.transitionID(it) }, { cz.krechler.bombocut.model.LibraryShelf.transitionCategories(it) })
    LibraryGrid(shown) { t, mod ->
        val fid = cz.krechler.bombocut.model.LibraryShelf.transitionID(t)
        val like = if (t == cz.krechler.bombocut.model.MotionAnim.none) null else fid in favorites
        val heart: (() -> Unit)? = if (like == null) null else { { toggle(fid) } }
        when (t) {
            is cz.krechler.bombocut.model.MotionAnim ->
                LibraryTile(if (t == cz.krechler.bombocut.model.MotionAnim.fade) "Crossfade" else t.title, model.transitionTileOn(k, t),
                            mod, pick = { model.setCutTransition(k, t) },
                            adjust = if (cz.krechler.bombocut.model.CutTransition(kind = t).moves) {
                                { if (!model.transitionTileOn(k, t)) model.setCutTransition(k, t); setAdjusting(true) }
                            } else null, liked = like, toggleLike = heart)
            is cz.krechler.bombocut.model.CutStyleKind ->
                LibraryTile(t.title, model.transitionTileOn(k, t), mod, pick = { model.setCutStyle(k, t) },
                            adjust = { model.setCutStyle(k, t); setAdjusting(true) }, liked = like, toggleLike = heart)
        }
    }
    }
    // iOS 25b: the same transition on every cut, or on the cuts picked in the timeline
    if (cut != null && model.project.clips.size > 2) {
        val close = LocalClosePanel.current
        Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            Text(loc("All cuts"), color = Color.White, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.weight(1f).background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { model.applyCutToAll(k) }.padding(vertical = 10.dp))
            Text(loc("Pick cuts"), color = Color.White, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.weight(1f).background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { model.startCutPick(k); close() }.padding(vertical = 10.dp))
        }
    }
}

/** The transition at cut k, ready for other cuts: a cut is the clip after it (the first clip has no cut in front). */
private fun EditorModel.cutPick(k: Int): ApplyPick? {
    val src = project.clips.getOrNull(k + 1) ?: return null
    val c = src.cut ?: return null
    return ApplyPick(src.id, emptySet(), copy = { it.copy(cut = c) }, can = { it != project.clips.firstOrNull()?.id },
                     hintText = "Tap the cuts between clips", cuts = true)
}

/**
 * Pick cuts (iOS 1.4.1): taps on the dashed boxes at the cuts choose them, each gets the transition at cut k (look and
 * length included). ✓ applies.
 */
fun EditorModel.startCutPick(k: Int) { cutPick(k)?.let { applyPick = it } }

/** A Fine-tune slider of a move with its value and a tap on the value to go back to `reset` (iOS motionSlider). */
@Composable
private fun CutMotionSlider(label: String, value: Double, range: ClosedFloatingPointRange<Double>, text: (Double) -> String, reset: Double,
                            done: (Double) -> Unit) {
    var v by remember(label, value) { mutableStateOf(value) }
    Row {
        Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text(text(v), color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.clickable { v = reset; done(reset) })
    }
    SliderReset({ v = reset; done(reset) }) { BSlider(v.coerceIn(range), range, { v = it }, { done(v) }) }
}

/** Snappiness or motion blur of the move at cut k (iOS cutMotionChanged). */
fun EditorModel.setCutMotion(k: Int, snap: Double? = null, shutter: Double? = null) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val old = project.clips[k + 1].cut ?: return
    val n = old.copy(snap = snap ?: old.snap, shutter = shutter ?: old.shutter)
    if (n == old) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = n) }) }
}

/** The transition at cut k on every cut (iOS applyCutToAll). */
fun EditorModel.applyCutToAll(k: Int): ApplyOutcome? = cutPick(k)?.let { runApply(everyone(it)) }

/** The transition library in order (iOS cutEditor): the plain kinds, then the looks (only those have Fine-tune here). */
val transitionTiles: List<Any> get() = cz.krechler.bombocut.model.MotionAnim.transitions + cz.krechler.bombocut.model.CutStyleKind.offered

/** Whether tile `t` (a MotionAnim or a CutStyleKind) is the transition at cut k (a plain cut: None). */
fun EditorModel.transitionTileOn(k: Int, t: Any): Boolean {
    val cut = project.clips.getOrNull(k + 1)?.cut
    return when (t) {
        is cz.krechler.bombocut.model.CutStyleKind -> cut?.style?.kind == t
        is cz.krechler.bombocut.model.MotionAnim -> if (cut == null) t == cz.krechler.bombocut.model.MotionAnim.none else cut.style == null && cut.kind == t
        else -> false
    }
}

// MARK: Guides (iOS GuidesSheet, compact): any mix of guides, and a frame for another shape

@Composable
fun GuidesSheet(on: Set<cz.krechler.bombocut.model.FrameGuide>, set: (Set<cz.krechler.bombocut.model.FrameGuide>) -> Unit,
                frame: cz.krechler.bombocut.model.GuideFrame, setFrame: (cz.krechler.bombocut.model.GuideFrame) -> Unit) {
    @Composable
    fun pill(label: String, lit: Boolean, tap: () -> Unit) {
        Text(loc(label), color = if (lit) Color.Black else Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(if (lit) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                 .clickable(onClick = tap).padding(horizontal = 14.dp, vertical = 8.dp))
    }
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    Text(loc("Guides"), color = Color.White, fontWeight = FontWeight.Black)
    androidx.compose.foundation.layout.FlowRow(horizontalArrangement = gap, verticalArrangement = gap) {
        for (g in cz.krechler.bombocut.model.FrameGuide.entries) pill(g.title, g in on) { set(if (g in on) on - g else on + g) }
    }
    Text(loc("Frame for"), color = Theme.muted, fontWeight = FontWeight.Bold)
    androidx.compose.foundation.layout.FlowRow(horizontalArrangement = gap, verticalArrangement = gap) {
        for (f in cz.krechler.bombocut.model.GuideFrame.entries) pill(f.title, f == frame) { setFrame(f) }
    }
}

// MARK: Project BPM (iOS 1.4 BeatsSheet tempo page + TempoActions, compact)

fun EditorModel.setTempo(t: cz.krechler.bombocut.model.ProjectTempo?) {
    if (project.tempo == t) return
    mutate { it.copy(tempo = t) }
}

@Composable
fun TempoSheet(model: EditorModel) {
    val t = model.project.tempo ?: cz.krechler.bombocut.model.ProjectTempo.make(120.0, on = false)
    val tap = remember { cz.krechler.bombocut.model.TapTempo() }
    @Composable
    fun pill(label: String, lit: Boolean = false, tapIt: () -> Unit) {
        Text(label, color = if (lit) Color.Black else Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(if (lit) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                 .clickable(onClick = tapIt).padding(horizontal = 14.dp, vertical = 8.dp))
    }
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text("BPM", color = Color.White, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
        // the grid and the snapping on / off (the numbers stay)
        pill(loc(if (t.on) "On" else "Off"), t.on) { model.setTempo(t.copy(on = !t.on)) }
    }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = gap) {
        pill("-") { model.setTempo(cz.krechler.bombocut.model.ProjectTempo.make(Math.round(t.bpm) - 1.0, t.offset, t.beatsPerBar, true, t.note)) }
        Text(cz.krechler.bombocut.app.Fmt.g(Math.round(t.bpm * 10) / 10.0), color = Color.White, fontWeight = FontWeight.Black, fontSize = 28.sp)
        pill("+") { model.setTempo(cz.krechler.bombocut.model.ProjectTempo.make(Math.round(t.bpm) + 1.0, t.offset, t.beatsPerBar, true, t.note)) }
        androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
        // tap on the beat: the tempo from the taps' spacing
        pill(loc("Tap")) {
            tap.tap(System.nanoTime() / 1e9)?.let { b ->
                model.setTempo(cz.krechler.bombocut.model.ProjectTempo.make(Math.round(b * 10) / 10.0, t.offset, t.beatsPerBar, true, t.note))
            }
        }
    }
    Row(horizontalArrangement = gap) {
        // the first beat where the playhead is (kept as the bar nearest the start: the same grid)
        pill(loc("First beat here")) {
            model.setTempo(t.copy(on = true, offset = cz.krechler.bombocut.model.ProjectTempo.tidyOffset(model.currentTime, t.bpm, t.beatsPerBar)))
        }
    }
    Row(horizontalArrangement = gap, verticalAlignment = Alignment.CenterVertically) {
        for (n in listOf(2, 3, 4, 6)) pill("$n/4", t.beatsPerBar == n) { model.setTempo(t.copy(beatsPerBar = n)) }
    }
}

// MARK: Background (iOS BackgroundSheet): the color of the empty space around and behind the clips

fun EditorModel.setBackground(rgb: List<Double>?) {
    val v = rgb?.takeIf { it != listOf(0.0, 0.0, 0.0) }
    if (project.background == v) return
    mutate { it.copy(background = v) }
}

@Composable
fun BackgroundSheet(model: EditorModel) {
    val cur = model.project.background ?: listOf(0.0, 0.0, 0.0)
    Text(loc("Background"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp)
    Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
    // a few colors (iOS: the same swatches as everywhere, any color from the bubble)
    Swatches(cz.krechler.bombocut.model.RGBA(cur[0], cur[1], cur[2])) { c -> model.setBackground(listOf(c.r, c.g, c.b)) }
    Text(loc("Shows wherever no clip covers the frame: borders, moved or smaller clips, and behind transitions."), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
}

/** What the filter tiles show (iOS filterSourceFrame): a file and its time (null: a picture), for a clip, a picture
 *  or video layer, or a Stack (the clip under the playhead). */
fun EditorModel.filterSource(): Pair<String, Double?>? {
    val now = currentTime
    val under = project.clipStarts.indexOfLast { it <= now }.takeIf { it >= 0 }
    selectedOverlay?.let { o ->
        when (val k = o.kind) {
            is cz.krechler.bombocut.model.OverlayKind.Image -> return k.file to null
            is cz.krechler.bombocut.model.OverlayKind.Video -> return k.file to o.sourceTime(now)
            // what it changes: the clip under the playhead (iOS)
            cz.krechler.bombocut.model.OverlayKind.Adjustment -> {}
            else -> return null
        }
    }
    val i = selectedIndex ?: (if (selectedStackID != null || selectedOverlay?.kind is cz.krechler.bombocut.model.OverlayKind.Adjustment) under else null) ?: return null
    val c = project.clips.getOrNull(i) ?: return null
    if (c.stack != null && c.stack.isNotEmpty() && c.mediaFile.isEmpty()) return null
    if (c.still) return c.mediaFile to 0.0   // a picture clip is a short video of it (StillVideo)
    val local = (now - project.clipStarts[i]).coerceIn(0.0, maxOf(0.0, c.duration - 0.01))
    return c.mediaFile to c.retime.source(local)
}

/** A small frame (about 240 px) of a video at `time`, or of a picture (time null). */
fun filterFrame(file: String, time: Double?): android.graphics.Bitmap? = runCatching {
    val path = cz.krechler.bombocut.model.Paths.mediaFile(file).path
    if (time == null) {
        val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeFile(path, o)
        var sample = 1
        while (maxOf(o.outWidth, o.outHeight) / (sample * 2) >= 240) sample *= 2
        android.graphics.BitmapFactory.decodeFile(path, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })
            ?.copy(android.graphics.Bitmap.Config.ARGB_8888, false)
    } else {
        val r = android.media.MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            r.getScaledFrameAtTime((time * 1_000_000).toLong(), android.media.MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 240, 240)
                ?.copy(android.graphics.Bitmap.Config.ARGB_8888, false)
        } finally { r.release() }
    }
}.getOrNull()

// MARK: Filters (iOS FiltersSheet, compact): the built-in looks, after Adjust, with their strength

@Composable
fun FiltersSheet(model: EditorModel) {
    if (!model.hasFilterTarget) return
    val cur = model.editedFilter
    // the picked thing's picture at the playhead, small, for the tiles (iOS filterSourceFrame)
    // read when the selection changes, not on every playhead tick (iOS .task(id: the selection))
    val source = remember(model.selectedClipID, model.selectedStackID, model.selectedOverlayID) { model.filterSource() }
    val frame by androidx.compose.runtime.produceState<android.graphics.Bitmap?>(null, source) {
        value = source?.let { (file, time) -> kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { filterFrame(file, time) } }
    }
    Text(loc("Filters"), color = Color.White, fontWeight = FontWeight.Black)
    // iOS grid: 3 across the whole width, each look on a panel card, the picked one a lime card
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxWidth()) {
        val tileW = (maxWidth - 18.dp) / 3   // a hair under a third, so rounding never wraps the third tile
        @Composable
        fun card(name: String, id: String?, lit: Boolean) {
            // the picture through the look (iOS), else a small warm-to-cool strip through it
            val tile by androidx.compose.runtime.produceState<android.graphics.Bitmap?>(null, frame, id) {
                value = frame?.let { f -> kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
                    if (id == null) f else runCatching { cz.krechler.bombocut.engine.LookLut.picture(f, cz.krechler.bombocut.model.Effects(), cz.krechler.bombocut.model.LookFilter(id)) ?: f }.getOrNull()
                } }
            }
            Column(Modifier.width(tileW).background(if (lit) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
                    .clickable { model.setFilter(id?.let { cz.krechler.bombocut.model.LookFilter(it, strength = cur?.strength ?: 1.0) }) }
                    .padding(5.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                val pic = tile
                val sq = Modifier.fillMaxWidth().aspectRatio(1f).clip(androidx.compose.foundation.shape.RoundedCornerShape(9.dp))
                if (pic != null) androidx.compose.foundation.Image(pic.asImageBitmap(), null, contentScale = androidx.compose.ui.layout.ContentScale.Crop, modifier = sq)
                else androidx.compose.foundation.Canvas(sq) {
                    val steps = 12
                    for (k in 0 until steps) {
                        val u = k / (steps - 1.0)
                        val src = doubleArrayOf(0.85 - 0.6 * u, 0.55, 0.3 + 0.6 * u)
                        val c = if (id == null) src else cz.krechler.bombocut.model.LUTLibrary.cube(id)?.apply(src) ?: cz.krechler.bombocut.model.FilterLooks.apply(id, src)
                        drawRect(Color(c[0].toFloat().coerceIn(0f, 1f), c[1].toFloat().coerceIn(0f, 1f), c[2].toFloat().coerceIn(0f, 1f)),
                                 androidx.compose.ui.geometry.Offset(size.width * k / steps, 0f),
                                 androidx.compose.ui.geometry.Size(size.width / steps + 1, size.height))
                    }
                }
                Text(loc(name), color = if (lit) Color.Black else Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1,
                     overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.padding(top = 5.dp))
            }
        }
        Column(verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
            androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp),
                verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
                card("None", null, cur == null)
                for (f in cz.krechler.bombocut.model.FilterLibrary.builtIn) card(f.name, f.id, cur?.id == f.id)
            }
            // the Apple Log looks (for log footage), pictures too (iOS gallery tab Log)
            Text(loc("Apple Log"), color = Theme.muted, fontWeight = FontWeight.Bold)
            androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp),
                verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
                for (f in cz.krechler.bombocut.model.LUTLibrary.appleLog) card(f.name, f.id, cur?.id == f.id)
            }
        }
    }
    // your own looks, saved from Adjust (iOS Mine): a copy of the look travels with the clip
    cz.krechler.bombocut.model.MyFilterStore.version
    val saved = cz.krechler.bombocut.model.MyFilterStore.load()
    if (saved.isNotEmpty()) {
        Text(loc("Mine"), color = Theme.muted, fontWeight = FontWeight.Bold)
        androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp),
            verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
            for (f in saved) {
                val on = cur?.id == f.id
                Text(f.name, color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                     modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                         .clickable { model.setFilter(cz.krechler.bombocut.model.LookFilter(f.id, strength = cur?.strength ?: 1.0, own = f)) }
                         .padding(horizontal = 12.dp, vertical = 7.dp))
            }
        }
    }
    val context = androidx.compose.ui.platform.LocalContext.current
    var mine by remember { mutableStateOf(cz.krechler.bombocut.model.LUTLibrary.files()) }
    val pickLut = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        val name = runCatching {
            context.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
        }.getOrNull() ?: "LUT.cube"
        val text = runCatching { context.contentResolver.openInputStream(uri)?.use { it.bufferedReader().readText() } }.getOrNull()
        val added = text?.let { cz.krechler.bombocut.model.LUTLibrary.add(name, it) }
        if (added == null) android.widget.Toast.makeText(context, loc("This file isn't a LUT."), android.widget.Toast.LENGTH_SHORT).show()
        else { mine = cz.krechler.bombocut.model.LUTLibrary.files(); model.setFilter(cz.krechler.bombocut.model.LookFilter(cz.krechler.bombocut.model.LUTLibrary.lutID(added))) }
    }
    Text(loc("My LUTs"), color = Theme.muted, fontWeight = FontWeight.Bold)
    androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp),
        verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for (file in mine) {
            val id = cz.krechler.bombocut.model.LUTLibrary.lutID(file)
            val on = cur?.id == id
            Text(cz.krechler.bombocut.model.LUTLibrary.title(file), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { model.setFilter(cz.krechler.bombocut.model.LookFilter(id, strength = cur?.strength ?: 1.0)) }
                     .padding(horizontal = 12.dp, vertical = 7.dp))
        }
        Text("+ " + loc("Add LUT"), color = Theme.accent, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                 .clickable { pickLut.launch(arrayOf("*/*")) }.padding(horizontal = 12.dp, vertical = 7.dp))
    }
    // the filter's own menu (iOS FilterAdjustMenu): strength, your saved filter's sliders or the film effects it comes with
    if (cur != null) FilterAdjust(model, cur)
    // a filter is on, or none is and something else has one: then Apply to takes it off there (iOS 1.4.1)
    if (cur != null || model.othersHaveFilter) ApplyAllRow(model, ApplyKind.filter)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.filter)
}

// MARK: In / out animation of a text or layer (iOS AnimEditor in OverlaySheet's Transition tab)

@Composable
fun AnimEditor(anim: cz.krechler.bombocut.model.AnimPair, maxLength: Double, set: (cz.krechler.bombocut.model.AnimPair) -> Unit,
               choices: List<cz.krechler.bombocut.model.MotionAnim> = cz.krechler.bombocut.model.MotionAnim.animations,
               /** true: only the way in, false: only the way out (iOS AnimEditor `only`), null: both. */
               only: Boolean? = null,
               /** Plays the animation once after a pick or a length change (iOS AnimEditor preview); true: the way in. */
               preview: ((Boolean) -> Unit)? = null) {
    @Composable
    fun row(title: String, current: cz.krechler.bombocut.model.MotionAnim, duration: Double,
            pick: (cz.krechler.bombocut.model.MotionAnim) -> Unit, dur: (Double) -> Unit) {
        val isIn = title == "In"
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            if (current != cz.krechler.bombocut.model.MotionAnim.none) Text(cz.krechler.bombocut.app.fmt("%.1fs", duration), color = Color.White, fontWeight = FontWeight.Bold)
        }
        Row(Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()),
            horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
            for (a in choices) {
                val on = current == a
                Box(Modifier.size(72.dp, 48.dp).background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
                        .clickable { pick(a); preview?.invoke(isIn) }, contentAlignment = Alignment.Center) {
                    Text(loc(a.title), color = if (on) Color.Black else Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold,
                         maxLines = 2, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                }
            }
        }
        if (current != cz.krechler.bombocut.model.MotionAnim.none) {
            var d by remember(duration) { mutableStateOf(duration) }
            BSlider(d, 0.1..maxOf(0.2, minOf(2.0, maxLength / 2)), { d = it }, { dur(d); preview?.invoke(isIn) })
        }
    }
    if (only != false) row("In", anim.inAnim, anim.inDur, { set(anim.copy(inAnim = it)) }, { set(anim.copy(inDur = it)) })
    if (only != true) row("Out", anim.outAnim, anim.outDur, { set(anim.copy(outAnim = it)) }, { set(anim.copy(outDur = it)) })
}

@Composable
fun LayerAnimSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    Text(loc("Transition"), color = Color.White, fontWeight = FontWeight.Black)
    AnimEditor(o.anim, o.duration, { a -> model.changeOverlay(o.id) { it.copy(anim = a) } }, preview = { model.previewOverlayAnim() })
}


// MARK: Crop (iOS CropSheet's Crop tab; iOS drags the lime edges on the preview, Android uses sliders)

/** A finger's path on the preview (canvas parts, 0..1 from the top left) as the picked clip's, Stack's or layer's drawn
 *  crop: mapped onto its own picture under the playhead, thinned out. One undo step. */
fun EditorModel.drawCropCurve(path: List<Pair<Double, Double>>) {
    cropDraw = false
    val inv = cropMap?.let { cz.krechler.bombocut.model.ClipMap.inverse(it) } ?: return
    val pts = cz.krechler.bombocut.model.CropCurve.thinned(path.map { (x, y) -> cz.krechler.bombocut.model.ClipMap.apply(inv, x - 0.5, y - 0.5) })
    if (pts.size >= 3) setCrop { it.copy(kind = cz.krechler.bombocut.model.CropKind.curve, points = pts) }
}

/** From the cropped picture (0..1 from its top left) to the canvas (fractions from the middle, y down) under the
 *  playhead, mirror included; null while the playhead is off it. */
val EditorModel.cropMap: DoubleArray?
    get() {
        val m = selectedStack?.let { st -> stackLocal ?: return null; pictureMap { x, y -> stackPoint(st, x, y) } }
            ?: cropLayer?.let { o ->
                if (currentTime < o.start - 0.01 || currentTime >= o.end) return null
                pictureMap { x, y -> layerPoint(o, x, y) }
            }
            ?: selectedIndex?.let { cz.krechler.bombocut.model.ClipMap.map(project.clips[it], selectedSource ?: return null, project.canvas.aspect) }
            ?: return null
        val c = editedCrop ?: return m
        return cz.krechler.bombocut.model.ClipMap.times(m, doubleArrayOf(if (c.flipX) -1.0 else 1.0, 0.0, if (c.flipX) 1.0 else 0.0,
                                                                          0.0, if (c.flipY) -1.0 else 1.0, if (c.flipY) 1.0 else 0.0))
    }

/** The map whose inverse is `back` (a canvas spot 0..1 to the picture's), both plain moves, turns and zooms. */
private fun pictureMap(back: (Double, Double) -> Pair<Double, Double>): DoubleArray? {
    val o = back(0.5, 0.5); val x = back(1.5, 0.5); val y = back(0.5, 1.5)
    return cz.krechler.bombocut.model.ClipMap.inverse(doubleArrayOf(x.first - o.first, y.first - o.first, o.first,
                                                                     x.second - o.second, y.second - o.second, o.second))
}

/** The picked picture or video layer, when Crop works on it (iOS: a layer's own crop). */
val EditorModel.cropLayer: cz.krechler.bombocut.model.Overlay? get() = selectedOverlay?.takeIf { it.isMedia }

/** The crop the controls show: the picked layer's or clip's. */
val EditorModel.editedCrop: cz.krechler.bombocut.model.CropRect?
    get() = editedCrop(project)

/** The same in `p` (the project, or the change under the finger); with keyframes the crop at the playhead. */
fun EditorModel.editedCrop(p: cz.krechler.bombocut.model.Project): cz.krechler.bombocut.model.CropRect? {
    selectedStack?.let { s -> return p.stacks.firstOrNull { it.id == s.id }?.cropAt(stackLocal ?: 0.0) }
    cropLayer?.let { o -> return p.overlays.firstOrNull { it.id == o.id }?.cropAt(currentTime) }
    return selectedIndex?.let { p.clips.getOrNull(it)?.let { c -> c.cropAt(selectedSource ?: c.inPoint) } }
}

/** A canvas spot (0..1 from the top left) on layer `o`'s own picture (0..1), through where it shows at the playhead. */
fun EditorModel.layerPoint(o: cz.krechler.bombocut.model.Overlay, x: Double, y: Double): Pair<Double, Double> {
    val A = project.canvas.aspect
    val (tr, _) = project.drawnPose(o, currentTime)
    val (bw, bh) = o.baseFraction(A)
    val dx = (x - 0.5 - tr.x) * A; val dy = y - 0.5 - tr.y
    val c = kotlin.math.cos(-tr.rotation); val s = kotlin.math.sin(-tr.rotation)
    val k = maxOf(tr.scale, 1e-6)
    val lx = (c * dx - s * dy) / k; val ly = (s * dx + c * dy) / k
    return lx / (bw * A) + 0.5 to ly / bh + 0.5
}

/** A canvas spot (0..1 from the top left) on Stack `st`'s own picture (the canvas before its placement). */
fun EditorModel.stackPoint(st: cz.krechler.bombocut.model.ClipStack, x: Double, y: Double): Pair<Double, Double> {
    val A = project.canvas.aspect
    val tr = st.look(stackLocal ?: 0.0).transform
    val dx = (x - 0.5 - tr.x) * A; val dy = y - 0.5 - tr.y
    val c = kotlin.math.cos(-tr.rotation); val s = kotlin.math.sin(-tr.rotation)
    val k = maxOf(tr.scale, 1e-6)
    return (c * dx - s * dy) / k / A + 0.5 to (s * dx + c * dy) / k + 0.5
}

/** A crop change in `p` on what is picked, at the playhead (with keyframes: on the keyframe there, or a new one). */
fun EditorModel.cropChanged(p: cz.krechler.bombocut.model.Project,
                            change: (cz.krechler.bombocut.model.CropRect) -> cz.krechler.bombocut.model.CropRect): cz.krechler.bombocut.model.Project {
    // a Stack: the crop of its whole picture (iOS stack.crop)
    selectedStack?.let { s -> val l = stackLocal ?: 0.0; return p.copy(stacks = p.stacks.map { if (it.id == s.id) it.editCrop(l, change) else it }) }
    cropLayer?.let { o -> return p.copy(overlays = p.overlays.map { if (it.id == o.id) it.editCrop(currentTime, change) else it }) }
    val i = selectedIndex ?: return p
    return p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].editCrop(selectedSource ?: it[i].inPoint, change) })
}

fun EditorModel.setCrop(change: (cz.krechler.bombocut.model.CropRect) -> cz.krechler.bombocut.model.CropRect) {
    val now = editedCrop ?: cz.krechler.bombocut.model.CropRect()
    if (change(now) == now) return
    mutate { p -> cropChanged(p, change) }
}

/** Crop, its own tool (iOS 1.4 3d01d79b: the Transform panel on the crop alone): a clip's, a Stack's or a layer's. */
@Composable
fun CropSheet(model: EditorModel, seek: (Double) -> Unit = {}, keyAdded: () -> Unit = {}) {
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Crop"), color = Color.White, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
        KeyBar(model, seek, keyAdded)
    }
    CropControls(model)
    // Apply to: other clips, or other pictures and videos (a layer's crop), keyframes and all (iOS 1.4.1)
    if (model.selectedStack == null) { if (model.cropLayer != null) LayerApplyRow(model, LayerApply.crop) else if (model.selectedIndex != null) ApplyAllRow(model, ApplyKind.crop) }
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.crop)
}

@Composable
fun CropControls(model: EditorModel) {
    if (model.selectedIndex == null && model.cropLayer == null && model.selectedStack == null) return
    val c = model.editedCrop(model.shown) ?: cz.krechler.bombocut.model.CropRect()
    @Composable
    fun pill(label: String, on: Boolean, tap: () -> Unit) {
        Text(loc(label), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                 .clickable(onClick = tap).padding(horizontal = 14.dp, vertical = 8.dp))
    }
    @Composable
    fun slider(label: String, value: Double, range: ClosedFloatingPointRange<Double>, set: (cz.krechler.bombocut.model.CropRect, Double) -> cz.krechler.bombocut.model.CropRect) {
        var v by remember(label, value) { mutableStateOf(value) }
        Row {
            Text(if (label.length == 1) label else loc(label), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text("${Math.round(v * 100)} %", color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(v, range, { v = it }, { model.setCrop { cr -> set(cr, v) } })
    }
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    Row(horizontalArrangement = gap) {
        pill("Rectangle", c.kind == cz.krechler.bombocut.model.CropKind.rect) { model.setCrop { it.copy(kind = cz.krechler.bombocut.model.CropKind.rect) } }
        pill("Ellipse", c.kind == cz.krechler.bombocut.model.CropKind.ellipse) { model.setCrop { it.copy(kind = cz.krechler.bombocut.model.CropKind.ellipse) } }
        // a drawn shape (iOS Curve): draw it with a finger on the preview
        pill("Curve", c.kind == cz.krechler.bombocut.model.CropKind.curve) {
            if (c.kind == cz.krechler.bombocut.model.CropKind.curve && c.points.size >= 3) model.setCrop { it } else model.cropDraw = true
        }
    }
    if (c.kind == cz.krechler.bombocut.model.CropKind.curve) {
        // the line between the points (iOS 26 CropSheet.lineTab): Choppy straight with sharp corners, Smooth rounded
        Row(horizontalArrangement = gap) {
            pill("Choppy", c.choppy) { model.setCrop { it.copy(choppy = true) } }
            pill("Smooth", !c.choppy) { model.setCrop { it.copy(choppy = false) } }
        }
        slider("Feather", c.feather, 0.0..1.0) { cr, v -> cr.copy(feather = v) }
        Row(horizontalArrangement = gap) {
            pill("Invert", c.invert) { model.setCrop { it.copy(invert = !it.invert) } }
            pill("Draw again", false) { model.cropDraw = true }
        }
    } else if (c.kind == cz.krechler.bombocut.model.CropKind.ellipse) {
        val e = c.ellipse(9.0 / 16)
        slider("Size", e.ry.coerceIn(0.05, 0.7), 0.05..0.7) { cr, v -> val k = v / maxOf(e.ry, 1e-6); cr.copy(ellipse = e.copy(rx = e.rx * k, ry = v)) }
        slider("Feather", c.feather, 0.0..1.0) { cr, v -> cr.copy(feather = v) }
        Row(horizontalArrangement = gap) { pill("Invert", c.invert) { model.setCrop { it.copy(invert = !it.invert) } } }
    } else {
        // the four edges (iOS: the lime handles on the preview)
        slider("←", c.left, 0.0..0.95) { cr, v -> cr.copy(left = minOf(v, 1 - cr.right - CropDrag.gap)) }
        slider("→", c.right, 0.0..0.95) { cr, v -> cr.copy(right = minOf(v, 1 - cr.left - CropDrag.gap)) }
        slider("↑", c.top, 0.0..0.95) { cr, v -> cr.copy(top = minOf(v, 1 - cr.bottom - CropDrag.gap)) }
        slider("↓", c.bottom, 0.0..0.95) { cr, v -> cr.copy(bottom = minOf(v, 1 - cr.top - CropDrag.gap)) }
        slider("Rounded corners", c.radius, 0.0..1.0) { cr, v -> cr.copy(radius = v) }
        slider("Softness", c.softness, 0.0..1.0) { cr, v -> cr.copy(softness = v) }
    }
    Text(loc("Mirror"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(horizontalArrangement = gap) {
        pill("↔", c.flipX) { model.setCrop { it.copy(flipX = !it.flipX) } }
        pill("↕", c.flipY) { model.setCrop { it.copy(flipY = !it.flipY) } }
    }
}

// MARK: Effects (iOS FXSheet, iOS 1.5 13): effects stack. A tap puts an effect on top of the others, a tap on one that
// is on takes it off; with two or more each tile shows its number and Order changes the order. Settings behind Fine-tune.

/** What the Effects panel works on: the picked text, picture or video layer (iOS 1.4.1), else the picked clip. */
val EditorModel.fxLayer: cz.krechler.bombocut.model.Overlay? get() = selectedOverlay
/** iOS 1.5 24: a Stack takes the whole frame effects and the shadows on its picture. */
val EditorModel.fxStack: cz.krechler.bombocut.model.ClipStack? get() = if (selectedOverlay == null) selectedStack else null
val EditorModel.canFX: Boolean get() = selectedOverlay != null || selectedStack != null || selectedIndex != null
/** Every effect on the picked clip or layer, in order. */
val EditorModel.editedFXs: List<cz.krechler.bombocut.model.ClipFX>
    get() = if (selectedOverlay != null) fxLayer?.fxs ?: emptyList() else fxStack?.fxs ?: selectedIndex?.let { project.clips[it].fxs } ?: emptyList()
val EditorModel.editedFX: cz.krechler.bombocut.model.ClipFX? get() = editedFXs.firstOrNull()

/** The whole stack, one undo step. */
fun EditorModel.setFXs(all: List<cz.krechler.bombocut.model.ClipFX>) {
    selectedOverlay?.let { o ->
        val fit = all.filter { it.kind.fits(o) }
        if (fit != o.fxs) changeOverlay(o.id) { it.withFXs(fit) }
        return
    }
    fxStack?.let { st ->
        val fit = all.filter { it.kind.fitsStack }
        if (fit != st.fxs) changeStack { it.withFXs(fit) }
        return
    }
    val i = selectedIndex ?: return
    if (project.clips[i].fxs == all) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].withFXs(all) }) }
}

/** One effect changed in the stack (its kind stays), remembered for next time (iOS FXMemory). */
fun EditorModel.setFX(fx: cz.krechler.bombocut.model.ClipFX) {
    val all = editedFXs
    val j = all.indexOfFirst { it.kind == fx.kind }
    if (j < 0) return
    setFXs(all.toMutableList().also { it[j] = fx })
    fx.remember()
}

/** A tap on a tile: on top of the others, or off when it is on; a short note when it doesn't go well with the rest. */
fun EditorModel.toggleFX(kind: cz.krechler.bombocut.model.FXKind) {
    val all = editedFXs.toMutableList()
    val j = all.indexOfFirst { it.kind == kind }
    if (j >= 0) { all.removeAt(j); setFXs(all); return }
    fxLayer?.let { if (!kind.fits(it)) return }
    fxStack?.let { if (!kind.fitsStack) return }
    val before = cz.krechler.bombocut.model.FXStack.warning(all)
    all.add(cz.krechler.bombocut.model.ClipFX.remembered(kind))
    cz.krechler.bombocut.model.FXStack.warning(all)?.let { if (it != before) toast(loc(it)) }
    setFXs(all)
}

@Composable
fun FXSheet(model: EditorModel) {
    if (!model.canFX) return
    val on = model.editedFXs
    val layer = model.fxLayer
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    var focus by remember(model.selectedClipID, model.selectedOverlayID) { mutableStateOf<cz.krechler.bombocut.model.FXKind?>(null) }
    var ordering by remember(model.selectedClipID, model.selectedOverlayID) { mutableStateOf(false) }
    val fx = focus?.let { k -> on.firstOrNull { it.kind == k } }
    if (ordering && on.size > 1) { FXOrderList(model, on) { ordering = false }; return }
    if (fx == null) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Effects"), color = Color.White, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
            if (on.size > 1) Text(loc("Order").uppercase(), color = Color.White, fontWeight = FontWeight.Black, fontSize = 12.sp,
                modifier = Modifier.background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(8.dp))
                    .clickable { ordering = true }.padding(horizontal = 12.dp, vertical = 6.dp))
        }
        val stack = model.fxStack
        val offered = cz.krechler.bombocut.model.LibraryShelf.fxLibrary.filter { if (layer != null) it.fits(layer) else if (stack != null) it.fitsStack else true }
        // Favorites, All and the categories on top (iOS 1.4 31)
        LibraryShelfView(cz.krechler.bombocut.model.LibraryShelf.Library.effects,
                         cz.krechler.bombocut.model.LibraryShelf.used(cz.krechler.bombocut.model.LibraryShelf.fxCategories, offered.map { cz.krechler.bombocut.model.LibraryShelf.categories(it) }),
                         "No favorites yet. Tap the heart on an effect (or hold it) to keep it here, in every project.") { shelf, favorites, toggle ->
            val kinds = cz.krechler.bombocut.model.LibraryShelf.filter(offered, shelf, favorites, { cz.krechler.bombocut.model.LibraryShelf.favoriteID(it) },
                                                                      { cz.krechler.bombocut.model.LibraryShelf.categories(it) })
            LibraryGrid(kinds) { k, mod ->
                val n = on.indexOfFirst { it.kind == k }.takeIf { it >= 0 }
                val fid = cz.krechler.bombocut.model.LibraryShelf.favoriteID(k)
                LibraryTile(k.title, n != null, mod, pick = { model.toggleFX(k) },
                            adjust = { if (n == null) model.toggleFX(k); focus = k }, badge = if (on.size > 1) n?.plus(1) else null,
                            liked = fid in favorites, toggleLike = { toggle(fid) })
            }
        }
        cz.krechler.bombocut.model.FXStack.warning(on)?.let { WarningNote(it) }
        FXApplyRow(model)
        return
    }
    AdjustHeader(fx.kind.title) { focus = null }
    FXSettings(model, fx, layer)
    Row(horizontalArrangement = gap) {
        FXPill("Reset", false) { model.setFX(cz.krechler.bombocut.model.ClipFX.factory(fx.kind)) }
        FXPill("Remove", false) { model.toggleFX(fx.kind); focus = null }
    }
    FXApplyRow(model)
}

/** A short orange note (iOS warningNote). */
@Composable
fun WarningNote(text: String) {
    Text(loc(text), color = Color(0xFFFF9F0A), fontWeight = FontWeight.Bold, fontSize = 12.sp,
         modifier = Modifier.fillMaxWidth().background(Color(0xFFFF9F0A).copy(alpha = 0.12f), androidx.compose.foundation.shape.RoundedCornerShape(10.dp)).padding(10.dp))
}

@Composable
fun FXPill(label: String, on: Boolean, tap: () -> Unit) {
    Text(loc(label), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
         modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
             .clickable(onClick = tap).padding(horizontal = 14.dp, vertical = 8.dp))
}

@Composable
fun FXSlider(label: String, value: Double, range: ClosedFloatingPointRange<Double> = 0.0..1.0, degrees: Boolean = false, shown: ((Double) -> String)? = null, set: (Double) -> Unit) {
    var v by remember(label, value) { mutableStateOf(value) }
    Row {
        Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text(shown?.invoke(v) ?: if (degrees) "${Math.round(v)}°" else "${Math.round(v * 100)}", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(v.coerceIn(range), range, { v = it }, { set(v) })
}

/** A gray line under an effect's settings. */
@Composable
fun FXNote(text: String) = Text(loc(text), color = Theme.muted, fontSize = 12.sp)

/** One on / off setting with what it does under its name (iOS OnOffRow). */
@Composable
fun FXSwitch(title: String, subtitle: String?, on: Boolean, set: (Boolean) -> Unit) {
    Row(Modifier.fillMaxWidth().clickable { set(!on) }, verticalAlignment = Alignment.CenterVertically) {
        androidx.compose.foundation.layout.Column(Modifier.weight(1f)) {
            Text(loc(title), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp)
            if (subtitle != null) Text(loc(subtitle), color = Theme.muted, fontSize = 12.sp)
        }
        androidx.compose.material3.Switch(on, { set(it) }, colors = androidx.compose.material3.SwitchDefaults.colors(
            checkedThumbColor = Color.Black, checkedTrackColor = Theme.accent, uncheckedTrackColor = Theme.panel2, uncheckedThumbColor = Color.White))
    }
}

/** The Order list (iOS FXOrderList): the top one goes on last, on top of the others; arrows move, minus takes off. */
@Composable
private fun FXOrderList(model: EditorModel, on: List<cz.krechler.bombocut.model.ClipFX>, done: () -> Unit) {
    AdjustHeader("Order", done)
    Text(loc("Use the arrows to change the order. The top one goes on last, on top of the others."), color = Theme.muted, fontSize = 12.sp)
    val shown = on.reversed()
    for ((i, f) in shown.withIndex()) {
        val n = on.size - i
        Row(Modifier.fillMaxWidth().background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(10.dp)).padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text("$n", color = Color.Black, fontWeight = FontWeight.Black, fontSize = 12.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.size(22.dp).background(Theme.accent, androidx.compose.foundation.shape.CircleShape))
            Text(loc(f.kind.title), color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            fun move(to: Int) { val l = shown.toMutableList(); val x = l.removeAt(i); l.add(to, x); model.setFXs(l.reversed()) }
            Text("▲", color = if (i > 0) Color.White else Theme.muted, modifier = Modifier.clickable(enabled = i > 0) { move(i - 1) }.padding(6.dp))
            Text("▼", color = if (i < shown.size - 1) Color.White else Theme.muted, modifier = Modifier.clickable(enabled = i < shown.size - 1) { move(i + 1) }.padding(6.dp))
            Text("−", color = Color(0xFFFF453A), fontWeight = FontWeight.Black, fontSize = 18.sp,
                 modifier = Modifier.clickable { model.setFXs(on.filter { it.kind != f.kind }) }.padding(6.dp))
        }
    }
    Text(loc("The order changes how the picture looks mix (VHS, Dadcam) and the two shadows. Censor, Camera Shake, Stop Motion and Slow Shutter always work at their own step."),
         color = Theme.muted, fontSize = 12.sp)
    cz.krechler.bombocut.model.FXStack.warning(on)?.let { WarningNote(it) }
}

/** One effect's settings (iOS FXSheet.settings). */
@Composable
private fun FXSettings(model: EditorModel, fx: cz.krechler.bombocut.model.ClipFX, layer: cz.krechler.bombocut.model.Overlay?) {
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    @Composable
    fun rates(fps: Double, set: (Double) -> Unit) {
        Text(loc("Frame rate"), color = Theme.muted, fontWeight = FontWeight.Bold)
        Row(horizontalArrangement = gap) {
            for (r in cz.krechler.bombocut.model.StopMotionFX.rates) FXPill("${r.toInt()} fps", kotlin.math.abs(fps - r) < 0.01) { set(r) }
        }
    }
    @Composable fun label(t: String) = Text(loc(t), color = Theme.muted, fontWeight = FontWeight.Bold)
    when (fx.kind) {
        cz.krechler.bombocut.model.FXKind.cameraShake -> {
            val s = fx.shakeSettings
            Row(horizontalArrangement = gap) {
                for (st in cz.krechler.bombocut.model.ShakeStyle.entries) FXPill(st.title, s.style == st) { model.setFX(fx.copy(shake = s.copy(style = st))) }
            }
            FXSlider("Intensity", s.intensity) { model.setFX(fx.copy(shake = s.copy(intensity = it))) }
            FXSlider("Speed", s.frequency) { model.setFX(fx.copy(shake = s.copy(frequency = it))) }
            FXSlider("Rotation", s.rotation) { model.setFX(fx.copy(shake = s.copy(rotation = it))) }
            FXSlider("Motion blur", s.shutter, 0.0..360.0, degrees = true) { model.setFX(fx.copy(shake = s.copy(shutter = Math.round(it).toDouble()))) }
            Row(horizontalArrangement = gap) {
                FXPill("Shuffle", false) { model.setFX(fx.copy(shake = s.copy(seed = s.seed + 1))) }
                if (layer == null) FXPill("Hide edges", s.autoZoom) { model.setFX(fx.copy(shake = s.copy(autoZoom = !s.autoZoom))) }
            }
        }
        cz.krechler.bombocut.model.FXKind.censor, cz.krechler.bombocut.model.FXKind.censorBar -> CensorSettings(model, fx, layer)
        cz.krechler.bombocut.model.FXKind.vhs -> {
            val v = fx.vhsSettings
            FXSlider("Intensity", v.intensity) { model.setFX(fx.copy(vhs = v.copy(intensity = it))) }
            FXSlider("Softness", v.softness) { model.setFX(fx.copy(vhs = v.copy(softness = it))) }
            FXSlider("Color bleed", v.bleed) { model.setFX(fx.copy(vhs = v.copy(bleed = it))) }
            FXSlider("Jitter", v.jitter) { model.setFX(fx.copy(vhs = v.copy(jitter = it))) }
            FXSlider("Noise", v.noise) { model.setFX(fx.copy(vhs = v.copy(noise = it))) }
            FXSlider("Dropouts", v.dropouts) { model.setFX(fx.copy(vhs = v.copy(dropouts = it))) }
            FXSlider("Scanlines", v.scanlines) { model.setFX(fx.copy(vhs = v.copy(scanlines = it))) }
            FXSwitch("Tracking band", "The noisy, torn strip near the bottom of the picture", v.tracking) { model.setFX(fx.copy(vhs = v.copy(tracking = it))) }
            if (v.tracking) FXSlider("Tracking", v.trackingAmount) { model.setFX(fx.copy(vhs = v.copy(trackingAmount = it))) }
            FXSwitch("Torn bottom", "The noisy strip at the very bottom, like a VCR's head switching", v.bottomNoise) { model.setFX(fx.copy(vhs = v.copy(bottomNoise = it))) }
            FXSwitch("Dark edges", "Ragged black edges left and right, like a tape on a TV", v.edges) { model.setFX(fx.copy(vhs = v.copy(edges = it))) }
            label("Screen text")
            Row(horizontalArrangement = gap) {
                for (t in cz.krechler.bombocut.model.VHSText.entries) FXPill(t.title, v.text == t) { model.setFX(fx.copy(vhs = v.copy(text = t))) }
            }
            FXSwitch("Clock", "When the clip was shot, under SP, like 3:48 PM", v.time) { model.setFX(fx.copy(vhs = v.copy(time = it))) }
            FXSwitch("Date stamp", "The day the clip was shot, bottom right, like a camcorder", v.date) { model.setFX(fx.copy(vhs = v.copy(date = it))) }
            FXSwitch("Timecode", "A running timecode in a black box", v.timecode) { model.setFX(fx.copy(vhs = v.copy(timecode = it))) }
        }
        cz.krechler.bombocut.model.FXKind.dropShadow -> {
            val sh = fx.shadowSettings
            label("Color")
            Swatches(sh.color) { c -> model.setFX(fx.copy(shadow = sh.copy(color = c))) }
            FXSlider("Shadow opacity", sh.opacity) { model.setFX(fx.copy(shadow = sh.copy(opacity = it))) }
            FXSlider("Shadow blur", sh.blur) { model.setFX(fx.copy(shadow = sh.copy(blur = it))) }
            FXSlider("Shadow distance", sh.distance) { model.setFX(fx.copy(shadow = sh.copy(distance = it))) }
            FXSlider("Shadow angle", sh.angle, 0.0..360.0, degrees = true) { model.setFX(fx.copy(shadow = sh.copy(angle = Math.round(it).toDouble()))) }
        }
        cz.krechler.bombocut.model.FXKind.contactShadow -> {
            val c = fx.contactSettings
            Row(horizontalArrangement = gap) {
                FXPill("In front", !c.behind) { model.setFX(fx.copy(contact = c.copy(behind = false))) }
                FXPill("Behind", c.behind) { model.setFX(fx.copy(contact = c.copy(behind = true))) }
            }
            FXSlider("Shadow angle", c.angle, -75.0..75.0, degrees = true) { model.setFX(fx.copy(contact = c.copy(angle = Math.round(it).toDouble()))) }
            FXSlider("Shadow length", c.length) { model.setFX(fx.copy(contact = c.copy(length = it))) }
            FXSlider("Shadow opacity", c.opacity) { model.setFX(fx.copy(contact = c.copy(opacity = it))) }
            FXSlider("Shadow blur", c.blur) { model.setFX(fx.copy(contact = c.copy(blur = it))) }
            FXSlider("Shadow fade", c.fade) { model.setFX(fx.copy(contact = c.copy(fade = it))) }
        }
        cz.krechler.bombocut.model.FXKind.stopMotion -> {
            val m = fx.stopMotionSettings
            rates(m.fps) { model.setFX(fx.copy(stopMotion = m.copy(fps = it))) }
        }
        cz.krechler.bombocut.model.FXKind.slowShutter -> {
            val m = fx.slowShutterSettings
            rates(m.fps) { model.setFX(fx.copy(slowShutter = m.copy(fps = it))) }
            FXSlider("Exposure", m.shutter, 0.1..1.0) { model.setFX(fx.copy(slowShutter = m.copy(shutter = it))) }
        }
        cz.krechler.bombocut.model.FXKind.dadcam -> {
            val d = fx.dadcamSettings
            FXSlider("Strength", d.strength) { model.setFX(fx.copy(dadcam = d.copy(strength = it))) }
            // iOS 1.5 18: one slider that snaps to 144p / 240p / 360p / 480p / 576p / 720p
            val steps = cz.krechler.bombocut.model.DadcamResolution.entries
            FXSlider("Resolution", d.resolution.step.toDouble(), 0.0..(steps.size - 1).toDouble(),
                     shown = { cz.krechler.bombocut.model.DadcamResolution.snapped(it).title }) {
                model.setFX(fx.copy(dadcam = d.copy(resolution = cz.krechler.bombocut.model.DadcamResolution.snapped(it))))
            }
            FXSlider("Glow", d.glow) { model.setFX(fx.copy(dadcam = d.copy(glow = it))) }
            FXSlider("Stars", d.stars) { model.setFX(fx.copy(dadcam = d.copy(stars = it))) }
            FXSlider("Lens dirt", d.dirt) { model.setFX(fx.copy(dadcam = d.copy(dirt = it))) }
            FXSlider("Sharpening", d.sharpen) { model.setFX(fx.copy(dadcam = d.copy(sharpen = it))) }
            label("Color")
            Row(horizontalArrangement = gap) {
                for (c in cz.krechler.bombocut.model.DadcamColor.entries) FXPill(c.title, d.color == c) { model.setFX(fx.copy(dadcam = d.copy(color = c))) }
            }
        }
        cz.krechler.bombocut.model.FXKind.lowQuality -> {
            val q = fx.lowQualitySettings
            FXSlider("Pixelation", q.pixelation) { model.setFX(fx.copy(lowQuality = q.copy(pixelation = it))) }
            FXSlider("Color loss", q.colorLoss) { model.setFX(fx.copy(lowQuality = q.copy(colorLoss = it))) }
            FXSlider("Sharpness loss", q.blur) { model.setFX(fx.copy(lowQuality = q.copy(blur = it))) }
            FXSlider("Sharpening", q.sharpen) { model.setFX(fx.copy(lowQuality = q.copy(sharpen = it))) }
            FXSlider("Noise", q.noise) { model.setFX(fx.copy(lowQuality = q.copy(noise = it))) }
        }
        cz.krechler.bombocut.model.FXKind.lensBlur -> {
            val l = fx.lensSettings
            FXSlider("Amount", l.amount) { model.setFX(fx.copy(lens = l.copy(amount = it))) }
            label("Blades")
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (b in cz.krechler.bombocut.model.BokehBlades.entries) FXPill(b.title, l.blades == b) { model.setFX(fx.copy(lens = l.copy(blades = b))) }
            }
            FXSlider("Imperfections", l.imperfections) { model.setFX(fx.copy(lens = l.copy(imperfections = it))) }
            FXSlider("Highlights", l.highlights) { model.setFX(fx.copy(lens = l.copy(highlights = it))) }
            BokehSubjectRow(l.useSubject, l.subject, { model.setFX(fx.copy(lens = l.copy(useSubject = it))) }) { model.setFX(fx.copy(lens = l.copy(subject = it))) }
        }
        cz.krechler.bombocut.model.FXKind.helios -> {
            val h = fx.heliosSettings
            FXSlider("Amount", h.amount) { model.setFX(fx.copy(helios = h.copy(amount = it))) }
            FXSlider("Swirl", h.swirl) { model.setFX(fx.copy(helios = h.copy(swirl = it))) }
            FXSlider("Sharp area", h.sharpArea) { model.setFX(fx.copy(helios = h.copy(sharpArea = it))) }
            FXSlider("Highlights", h.highlights) { model.setFX(fx.copy(helios = h.copy(highlights = it))) }
            BokehSubjectRow(h.useSubject, h.subject, { model.setFX(fx.copy(helios = h.copy(useSubject = it))) }) { model.setFX(fx.copy(helios = h.copy(subject = it))) }
        }
        cz.krechler.bombocut.model.FXKind.gaussianBlur -> {
            FXSlider("Amount", fx.gaussianSettings.amount) { model.setFX(fx.copy(gaussian = cz.krechler.bombocut.model.GaussianBlurFX(it))) }
            FXNote("Softens the whole picture. On a GIF, a cut-out or a text its edge blurs too.")
        }
        cz.krechler.bombocut.model.FXKind.invertColor -> {
            val v = fx.invertSettings
            label("Channels")
            Row(horizontalArrangement = gap) {
                FXPill("R", v.red) { model.setFX(fx.copy(invert = v.copy(red = !v.red))) }
                FXPill("G", v.green) { model.setFX(fx.copy(invert = v.copy(green = !v.green))) }
                FXPill("B", v.blue) { model.setFX(fx.copy(invert = v.copy(blue = !v.blue))) }
            }
            FXNote("Turns the colors to their negative. Switch R, G or B off to keep that channel as it is. On a GIF, a cut-out or a text the see-through parts stay see-through.")
        }
        cz.krechler.bombocut.model.FXKind.wiggle -> {
            val w = fx.wiggleSettings
            FXSlider("Amount", w.amount) { model.setFX(fx.copy(wiggle = w.copy(amount = it))) }
            FXSlider("Size", w.size) { model.setFX(fx.copy(wiggle = w.copy(size = it))) }
            FXSlider("Speed", w.speed) { model.setFX(fx.copy(wiggle = w.copy(speed = it))) }
            FXNote("Moves the picture a little with a living noise, like a hand drawn frame. Size goes from a fine shimmer to big slow waves, Speed 0 holds a still warp. On a GIF, a cut-out or a text the edge wobbles too.")
        }
    }
}

@Composable
private fun BokehSubjectRow(use: Boolean, subject: cz.krechler.bombocut.model.BokehSubject, setUse: (Boolean) -> Unit, setSubject: (cz.krechler.bombocut.model.BokehSubject) -> Unit) {
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    Row(horizontalArrangement = gap) { FXPill("Use subject", use) { setUse(!use) } }
    if (use) Row(horizontalArrangement = gap) {
        for (k in cz.krechler.bombocut.model.BokehSubject.entries) FXPill(k.title, subject == k) { setSubject(k) }
    }
}

/** Apply to (iOS ApplyRow .fx / .overlayFX): the effects with their settings on other clips, or the layers that take them. */
@Composable
private fun FXApplyRow(model: EditorModel) {
    if (model.editedFXs.isEmpty()) return
    if (model.fxStack == null && model.fxLayer?.isAdjustment != true) {
        if (model.fxLayer != null) LayerApplyRow(model, LayerApply.fx) else ApplyAllRow(model, ApplyKind.fx)
    }
    // effects onto any kind that takes them (iOS 1.5 24: a clip's effects onto an adjustment layer, a Stack...)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.fx)
}

// MARK: Slip (iOS startSlip / slipDrag): the footage slides inside the clip or sound, same place, same length.
// iOS drags anywhere on the timeline; Android uses a slider in a small panel.

val EditorModel.canSlip: Boolean
    get() {
        selectedAudio?.let { return it.sourceDuration - it.duration * it.speed > 0.05 }
        // a video layer (iOS: Slip on a video overlay)
        selectedOverlay?.let { o -> return slipRoom(o) > 0.05 }
        val i = selectedIndex ?: return false
        val c = project.clips[i]
        return !c.still && c.sourceDuration - (c.outPoint - c.inPoint) > 0.05
    }

/** How far a video layer's footage can slide (0 for other layers and curved speed). */
fun slipRoom(o: cz.krechler.bombocut.model.Overlay): Double {
    val v = o.kind as? cz.krechler.bombocut.model.OverlayKind.Video ?: return 0.0
    if (o.isCurved) return 0.0
    return maxOf(0.0, v.sourceDuration - o.duration * o.speed)
}

/** The picked clip's footage starts at source second `newIn` (keyframes stay on their footage); one undo step. */
fun EditorModel.slipTo(newIn: Double) {
    selectedOverlay?.let { o ->
        val v = o.kind as? cz.krechler.bombocut.model.OverlayKind.Video ?: return
        val n = newIn.coerceIn(0.0, slipRoom(o))
        if (kotlin.math.abs(n - v.inPoint) > 1e-6) changeOverlay(o.id) { it.copy(kind = v.copy(inPoint = n)) }
        return
    }
    selectedAudio?.let { a ->
        val most = maxOf(0.0, a.sourceDuration - a.duration * a.speed)
        changeAudio(a.id) { it.copy(inPoint = newIn.coerceIn(0.0, most)) }
        return
    }
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val len = c.outPoint - c.inPoint
    val n = newIn.coerceIn(0.0, maxOf(0.0, c.sourceDuration - len))
    val shift = n - c.inPoint
    if (kotlin.math.abs(shift) < 1e-6) return
    mutate { p ->
        p.copy(clips = p.clips.toMutableList().also {
            it[i] = c.copy(inPoint = n, outPoint = n + len, keyframes = c.keyframes.map { k -> k.copy(t = k.t + shift) })
        })
    }
}

@Composable
fun SlipSheet(model: EditorModel) {
    val a = model.selectedAudio
    val i = model.selectedIndex
    val (inPoint, most) = when {
        a != null -> a.inPoint to maxOf(0.0, a.sourceDuration - a.duration * a.speed)
        model.selectedOverlay != null -> model.selectedOverlay!!.let { o -> ((o.kind as? cz.krechler.bombocut.model.OverlayKind.Video)?.inPoint ?: return) to slipRoom(o) }
        i != null -> model.project.clips[i].let { c -> c.inPoint to maxOf(0.0, c.sourceDuration - (c.outPoint - c.inPoint)) }
        else -> return
    }
    var v by remember(inPoint) { mutableStateOf(inPoint) }
    Row {
        Text(loc("Slip"), color = Color.White, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
        Text(cz.krechler.bombocut.app.fmt("%.1f s", v), color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(v, 0.0..maxOf(most, 0.01), { v = it }, { model.slipTo(v) })
}


fun EditorModel.setCutStyleSettings(k: Int, st: cz.krechler.bombocut.model.CutStyle) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val cut = project.clips[k + 1].cut ?: return
    if (cut.style == st) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = cut.copy(style = st)) }) }
}

@Composable
fun CutStyleControls(st: cz.krechler.bombocut.model.CutStyle, set: (cz.krechler.bombocut.model.CutStyle) -> Unit) {
    @Composable
    fun slider(label: String, value: Double, range: ClosedFloatingPointRange<Double> = 0.0..1.0, degrees: Boolean = false, done: (Double) -> Unit) {
        var v by remember(label, value) { mutableStateOf(value) }
        Row {
            Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(if (degrees) "${Math.round(v)}°" else "${Math.round(v * 100)}", color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(v.coerceIn(range), range, { v = it }, { done(v) })
    }
    @Composable
    fun pill(label: String, on: Boolean, tap: () -> Unit) {
        Text(loc(label), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                 .clickable(onClick = tap).padding(horizontal = 12.dp, vertical = 7.dp))
    }
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    when (st.kind) {
        cz.krechler.bombocut.model.CutStyleKind.flash -> {
            val f = st.flashSettings
            Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
            Swatches(f.color) { c -> set(st.copy(flash = f.copy(color = c))) }
            slider("Intensity", f.intensity) { set(st.copy(flash = f.copy(intensity = it))) }
            slider("Glow", f.glow) { set(st.copy(flash = f.copy(glow = it))) }
        }
        cz.krechler.bombocut.model.CutStyleKind.shake -> {
            val sh = st.shakeSettings
            slider("Intensity", sh.intensity) { set(st.copy(shake = sh.copy(intensity = it))) }
            slider("Speed", sh.frequency) { set(st.copy(shake = sh.copy(frequency = it))) }
            slider("Rotation", sh.rotation) { set(st.copy(shake = sh.copy(rotation = it))) }
            Row(horizontalArrangement = gap) { pill("Shuffle", false) { set(st.copy(shake = sh.copy(seed = sh.seed + 1))) } }
        }
        cz.krechler.bombocut.model.CutStyleKind.lightLeak -> {
            val l = st.leakSettings
            Row(horizontalArrangement = gap) { for (pal in cz.krechler.bombocut.model.LeakPalette.entries) pill(pal.title, l.palette == pal) { set(st.copy(leak = l.copy(palette = pal))) } }
            slider("Intensity", l.intensity) { set(st.copy(leak = l.copy(intensity = it))) }
            slider("Speed", l.speed) { set(st.copy(leak = l.copy(speed = it))) }
            Row(horizontalArrangement = gap) { pill("Shuffle", false) { set(st.copy(leak = l.copy(seed = l.seed + 1))) } }
        }
        cz.krechler.bombocut.model.CutStyleKind.glitch -> {
            val g = st.glitchSettings
            slider("Block size", g.blockSize) { set(st.copy(glitch = g.copy(blockSize = it))) }
            slider("Randomness", g.randomness) { set(st.copy(glitch = g.copy(randomness = it))) }
            slider("RGB split", g.rgbSplit) { set(st.copy(glitch = g.copy(rgbSplit = it))) }
            Row(horizontalArrangement = gap) {
                pill("Flash", g.flash) { set(st.copy(glitch = g.copy(flash = !g.flash))) }
                pill("Shuffle", false) { set(st.copy(glitch = g.copy(seed = g.seed + 1))) }
            }
        }
        cz.krechler.bombocut.model.CutStyleKind.flashMask -> {
            // iOS CutStyleControls.flashMask: whose silhouette, its color and glow, how long it holds, the flash
            val f = st.flashMaskSettings
            Row(horizontalArrangement = gap) {
                for (k in cz.krechler.bombocut.model.SubjectMask.Kind.offered) pill(k.title, f.subject == k) { set(st.copy(flashMask = f.copy(subject = k))) }
            }
            Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
            Swatches(f.color) { c -> set(st.copy(flashMask = f.copy(color = c))) }
            slider("Glow", f.glow) { set(st.copy(flashMask = f.copy(glow = it))) }
            slider("Mask hold", f.hold, 0.2..0.85) { set(st.copy(flashMask = f.copy(hold = it))) }
            slider("Mask fade in", f.fadeIn) { set(st.copy(flashMask = f.copy(fadeIn = it))) }
            Row(horizontalArrangement = gap) { pill("Pop in", f.pop) { set(st.copy(flashMask = f.copy(pop = !f.pop))) } }
            slider("Flash", f.flash) { set(st.copy(flashMask = f.copy(flash = it))) }
            slider("Flash length", f.flashLength, 0.1..1.0) { set(st.copy(flashMask = f.copy(flashLength = it))) }
        }
        cz.krechler.bombocut.model.CutStyleKind.invertFrame -> {
            // iOS CutStyleControls.invert: how long the negative shows, its soft edges, a tint
            val t = st.invertSettings
            slider("Negative length", t.hold, 0.15..1.0) { set(st.copy(invert = t.copy(hold = it))) }
            slider("Softness", t.soft) { set(st.copy(invert = t.copy(soft = it))) }
            Text(loc("Tint"), color = Theme.muted, fontWeight = FontWeight.Bold)
            Swatches(t.tint) { c -> set(st.copy(invert = t.copy(tint = c, tintAmount = if (t.tintAmount < 0.05) 0.5 else t.tintAmount))) }
            slider("Tint amount", t.tintAmount) { set(st.copy(invert = t.copy(tintAmount = it))) }
        }
        cz.krechler.bombocut.model.CutStyleKind.subjectSlideUp, cz.krechler.bombocut.model.CutStyleKind.subjectSlideDown,
        cz.krechler.bombocut.model.CutStyleKind.subjectSlideLeft, cz.krechler.bombocut.model.CutStyleKind.subjectSlideRight -> {
            // iOS CutStyleControls.slideIn: whose shape, timing, snappiness, motion blur (each direction is a transition of its own)
            val sl = st.slideInSettings
            Row(horizontalArrangement = gap) {
                for (kk in cz.krechler.bombocut.model.SubjectMask.Kind.offered) pill(kk.title, sl.subject == kk) { set(st.copy(slideIn = sl.copy(subject = kk))) }
            }
            slider("Slide time", sl.slide, 0.3..0.9) { set(st.copy(slideIn = sl.copy(slide = it))) }
            slider("Snappiness", sl.snap) { set(st.copy(slideIn = sl.copy(snap = it))) }
            slider("Motion blur", sl.shutter, 0.0..360.0, degrees = true) { set(st.copy(slideIn = sl.copy(shutter = Math.round(it).toDouble()))) }
        }
    }
    Row(horizontalArrangement = gap) { pill("Reset", false) { set(cz.krechler.bombocut.model.CutStyle.factory(st.kind)) } }
}

/** Tap picks, holding it keeps it in Favorites (iOS 1.4 31). */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
fun Modifier.androidx_combinedClickable(tap: () -> Unit, hold: () -> Unit): Modifier =
    this.then(Modifier.combinedClickable(onClick = tap, onLongClick = hold))
