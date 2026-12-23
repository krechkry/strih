// Port of Bombocut/Editor/AdjustSheet.swift (iOS 1.4): Basic, Advanced (curves, HSL) and Effects tabs, Reset (tap:
// this tab, hold: all), Save as filter, Apply to. Works on a clip, a picture / video / adjustment layer or a Stack;
// with keyframes a change goes into the keyframe under the playhead (AdjustEdits.kt). The preview follows the finger.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.model.LookParam
import cz.krechler.bombocut.model.LookTab
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.HSLBand
import cz.krechler.bombocut.model.ToneCurve
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.ui.Alignment
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import kotlin.math.abs

/** The adjusted look (kept for the Save as filter menu and older callers). */
val EditorModel.adjustedLook: Pair<Any, Look>?
    get() {
        if (!hasAdjustTarget) return null
        val id: Any = selectedStackID ?: selectedOverlayID ?: selectedClipID ?: return null
        return id to adjustLook()
    }

/** Save as filter (iOS saveLookAsFilter): the adjusted look becomes one of your own filters (Filters > Mine),
 *  shared by all projects. `sliders`: what stays movable in the filter. Null when nothing is changed. */
fun EditorModel.saveLookAsFilter(name: String, sliders: List<LookParam>): cz.krechler.bombocut.model.MyFilter? {
    val (_, look) = adjustedLook ?: return null
    val e = cz.krechler.bombocut.model.MyFilter.look(look.effects)
    if (cz.krechler.bombocut.model.MyFilter.changed(e).isEmpty() && !e.hasCurves && !e.hasHSL) return null
    val f = cz.krechler.bombocut.model.MyFilter("my:" + java.util.UUID.randomUUID().toString().uppercase(), name, e, sliders.map { it.name })
    cz.krechler.bombocut.model.MyFilterStore.add(f)
    return f
}

/** What the hint under the tabs says: the whole clip / layer / Stack, or the keyframe a change goes into. */
private fun EditorModel.adjustHint(): String {
    val at = cz.krechler.bombocut.app.Fmt.time(currentTime)
    selectedStack?.let { st ->
        if (st.keyframes.isEmpty()) return loc("Whole stack")
        val l = stackLocal ?: 0.0
        return if (st.keyframes.any { abs(it.t - l) < 0.025 }) loc("Editing keyframe at %@").replace("%@", at)
               else loc("Change adds a keyframe at %@").replace("%@", at)
    }
    selectedOverlay?.let { o ->
        if (o.keys.isEmpty()) return loc("Whole layer")
        return if (o.keyIndex(currentTime) != null) loc("Opacity: keyframe at %@").replace("%@", at)
               else loc("Effects: whole layer · opacity: keyframes")
    }
    val i = selectedIndex ?: return ""
    val c = project.clips[i]
    if (c.keyframes.isEmpty()) return loc("Whole clip")
    return if (keyframeHere != null) loc("Editing keyframe at %@").replace("%@", at) else loc("Change adds a keyframe at %@").replace("%@", at)
}

@Composable
private fun Pill(title: String, on: Boolean, onColor: Color = Theme.accent, modifier: Modifier = Modifier, action: () -> Unit) {
    Text(loc(title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
         modifier = modifier.background(if (on) onColor else Theme.panel2, RoundedCornerShape(50))
             .clickable(onClick = action).padding(horizontal = 13.dp, vertical = 7.dp))
}

@Composable
fun AdjustSheet(model: EditorModel) {
    if (!model.hasAdjustTarget) return
    val look = model.adjustLook()
    var tab by remember { mutableStateOf(AdjustPrefs.tab) }
    var saving by remember(model.selectedClipID, model.selectedOverlayID, model.selectedStackID) { mutableStateOf(false) }
    var resetMenu by remember { mutableStateOf(false) }
    // Basic / Advanced / Effects (iOS tabs), Reset on the right (tap: this tab; hold: all of them)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for ((k, t) in listOf("Basic", "Advanced", "Effects").withIndex()) Pill(t, tab == k,
            modifier = Modifier.helperAnchor(HelperAnchor.panelAdjustTab(k)).helperAnchor(HelperAnchor.panelAdjustIn(k), on = tab == k)) { tab = k; AdjustPrefs.tab = k }
        Spacer(Modifier.weight(1f))
        Box {
            Text("↺", color = Color.White.copy(alpha = 0.8f), fontWeight = FontWeight.Black, fontSize = 18.sp,
                 modifier = Modifier.background(Theme.panel2, CircleShape)
                     .combinedClickable(onLongClick = { resetMenu = true }) { model.resetLookTabs(listOf(LookTab.entries[tab])) }
                     .padding(horizontal = 11.dp, vertical = 5.dp))
            androidx.compose.material3.DropdownMenu(resetMenu, { resetMenu = false }) {
                androidx.compose.material3.DropdownMenuItem({ Text(loc("Reset all adjustments"), color = Color(0xFFFF453A)) }, {
                    resetMenu = false; model.resetLookTabs(LookTab.entries)
                })
            }
        }
    }
    // the hint (whole clip, or the keyframe a change goes into), Save as filter on the right (dimmed while nothing is changed)
    val any = cz.krechler.bombocut.model.MyFilter.changed(look.effects).isNotEmpty() || look.effects.hasCurves || look.effects.hasHSL
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(model.adjustHint(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, maxLines = 1, modifier = Modifier.weight(1f))
        if (model.selectedOverlay?.isAdjustment != true)
            Text(loc("Save as filter"), color = Color.White.copy(alpha = if (any) 0.9f else 0.35f), fontWeight = FontWeight.Black, fontSize = 13.sp,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable(enabled = any) { saving = true }
                     .padding(horizontal = 11.dp, vertical = 6.dp))
    }
    if (model.selectedOverlay?.isAdjustment == true)
        Text(loc("Changes everything under it while it plays."), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
    if (saving) { SaveFilterMenu(model, cz.krechler.bombocut.model.MyFilter.look(look.effects)) { saving = false }; return }
    when (tab) {
        1 -> Column(Modifier.helperAnchor(HelperAnchor.panelAdjustAdvanced), verticalArrangement = Arrangement.spacedBy(16.dp)) { AdvancedAdjust(model, look.effects) }
        else -> {
            val params = if (tab == 0) LookParam.basic
                         else LookParam.effects.flatMap { listOf(it) + if (it.get(look) > 0.001) it.subParams else emptyList() }
            // Bombo: iOS has a row of chips and one slider, here it's a list (its "pick one" fits the effects)
            for ((n, p) in params.withIndex()) LookSlider(model, p, look, Modifier.helperAnchor(HelperAnchor.panelAdjustSlider, on = n == 0)
                .helperAnchor(HelperAnchor.panelAdjustParams, on = tab == 2, part = true))
        }
    }
    // Apply to (iOS ApplyRow .adjust / .overlayAdjust; not on a Stack)
    if (model.selectedStack == null && model.selectedOverlay != null) LayerApplyRow(model, LayerApply.adjust)
    else if (model.selectedStack == null && model.adjustApplyCount > 1) {
        Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(loc(if (model.selectedOverlay != null) "All overlays" else "All clips"), color = Color.White, fontWeight = FontWeight.Bold,
                 textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.weight(1f).background(Theme.panel2, RoundedCornerShape(50)).clickable { model.applyAdjustAll() }
                     .padding(vertical = 10.dp))
            if (model.selectedOverlay == null) PickClipsButton(model) {
                val i = model.selectedIndex
                if (i != null) model.applyPick = model.adjustPick()
                i != null
            }
        }
    }
    // onto any other kind that takes it (iOS 1.5 24)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.adjust)
}

/** Remembers the open tab and the Curves / HSL choice while the app runs (iOS @AppStorage adjustTab / adjustAdvanced). */
object AdjustPrefs { var tab = 0; var advanced = 0 }

/** One value: its name and number (double tap the number: back to neutral), the slider live under the finger. */
@Composable
private fun LookSlider(model: EditorModel, p: LookParam, look: Look, modifier: Modifier = Modifier) {
    val v = p.get(look)
    val sub = p !in LookParam.basic && p !in LookParam.effects
    val neutral = abs(v - p.neutral) < 0.005
    val keyed = model.selectedIndex?.let { i -> model.selectedSource?.let { src -> AdjustMath.isKeyed(model.project.clips[i], src, p) } } == true
    Column(modifier.padding(start = if (sub) 16.dp else 0.dp)) {
        Row {
            Text(loc(if (sub) p.subTitle else p.title), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = if (sub) 13.sp else 14.sp,
                 modifier = Modifier.weight(1f))
            // keyframed here: the value on a lime capsule (iOS keyedValue)
            Text(p.display(v), color = if (keyed) Color.Black else if (neutral) Theme.muted else if (sub) Color.White else Theme.accent, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (keyed) Theme.accent else Color.Transparent, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .padding(horizontal = if (keyed) 8.dp else 0.dp, vertical = if (keyed) 1.dp else 0.dp)
                     .combinedClickable(onDoubleClick = { model.resetParam(p) }) {})
        }
        androidx.compose.runtime.CompositionLocalProvider(LocalSliderKeyed provides keyed) {
        SliderReset({ model.resetParam(p) }) {
        LiveSlider(model, v, p.range) { nv ->
            // a little stop at neutral, like iOS
            val x = if (abs(nv - p.neutral) < 0.03 * (p.range.endInclusive - p.range.start) / 2) p.neutral else nv
            model.editLook { p.set(it, x) }
        }
        }
        }
    }
}

/** A slider whose changes show in the preview while the finger moves, one undo step when it lifts. */
@Composable
private fun LiveSlider(model: EditorModel, v: Double, range: ClosedFloatingPointRange<Double>, color: Color = Theme.accent, change: (Double) -> Unit) {
    var down by remember { mutableStateOf(false) }
    RoundSlider(
        value = v.toFloat(),
        onValueChange = { if (!down) { down = true; model.lookEditBegan() }; change(it.toDouble()) },
        onValueChangeFinished = { down = false; model.lookEditEnded() },
        valueRange = range.start.toFloat()..range.endInclusive.toFloat(),
        color = color,
    )
}

// MARK: Advanced (iOS AdvancedAdjust): curves for all channels or red / green / blue, and HSL per color band

private val channelColors = listOf(Color.White, Color(1f, 0.32f, 0.3f), Color(0.3f, 0.9f, 0.4f), Color(0.35f, 0.55f, 1f))

private fun curveOf(e: Effects, c: Int) = when (c) { 1 -> e.curveR; 2 -> e.curveG; 3 -> e.curveB; else -> e.curve }
private fun withCurve(e: Effects, c: Int, v: List<Double>) = when (c) {
    1 -> e.copy(curveR = v); 2 -> e.copy(curveG = v); 3 -> e.copy(curveB = v); else -> e.copy(curve = v)
}

@Composable
private fun AdvancedAdjust(model: EditorModel, e: Effects) {
    var mode by remember { mutableStateOf(AdjustPrefs.advanced) }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Pill("Curves", mode == 0, Color.White) { mode = 0; AdjustPrefs.advanced = 0 }
        Pill("HSL", mode == 1, Color.White) { mode = 1; AdjustPrefs.advanced = 1 }
    }
    if (mode == 0) Curves(model, e) else Hsl(model, e)
}

@Composable
private fun Curves(model: EditorModel, e: Effects) {
    var channel by remember { mutableStateOf(0) }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        for (c in 0..3) {
            val changed = curveOf(e, c) != Effects.flatCurve
            Box(Modifier.size(34.dp).border(2.5.dp, if (channel == c) Theme.accent else Color.Transparent, CircleShape)
                    .clickable { channel = c }.padding(4.dp).background(channelColors[c], CircleShape)) {
                if (changed && channel != c) Box(Modifier.size(8.dp).align(Alignment.TopEnd).background(Theme.accent, CircleShape))
            }
        }
        Spacer(Modifier.weight(1f))
        Text("↺ " + loc("Reset curve"), color = Color.White.copy(alpha = 0.85f), fontWeight = FontWeight.Bold, fontSize = 13.sp,
             modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable {
                 model.lookEditBegan(); model.editLook { it.copy(effects = withCurve(it.effects, channel, Effects.flatCurve)) }; model.lookEditEnded()
             }.padding(horizontal = 12.dp, vertical = 7.dp))
    }
    CurveGraph(curveOf(e, channel), channelColors[channel],
               began = { model.lookEditBegan() },
               changed = { pts -> model.editLook { it.copy(effects = withCurve(it.effects, channel, pts)) } },
               ended = { model.lookEditEnded() })
    Text(loc("Touch the curve and drag: a point appears under your finger. Drag points anywhere. Double tap to straighten it."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}

private fun swatch(b: HSLBand) = Color.hsv(b.hue.toFloat(), 0.85f, 0.95f)

private fun hslOf(e: Effects, k: Int) = when (k) { 0 -> e.hslHue; 1 -> e.hslSat; else -> e.hslLum }
private fun withHsl(e: Effects, k: Int, band: Int, v: Double): Effects {
    val a = hslOf(e, k).toMutableList().also { it[band] = v }
    return when (k) { 0 -> e.copy(hslHue = a); 1 -> e.copy(hslSat = a); else -> e.copy(hslLum = a) }
}

@Composable
private fun Hsl(model: EditorModel, e: Effects) {
    var band by remember { mutableStateOf(HSLBand.red) }
    Row(Modifier.fillMaxWidth()) {
        for (b in HSLBand.entries) {
            val k = b.ordinal
            val changed = e.hslHue[k] != 0.0 || e.hslSat[k] != 0.0 || e.hslLum[k] != 0.0
            Box(Modifier.weight(1f), contentAlignment = Alignment.Center) {
                Box(Modifier.size(34.dp).border(2.5.dp, if (band == b) Color.White else Color.Transparent, CircleShape)
                        .clickable { band = b }.padding(4.dp).background(swatch(b), CircleShape)) {
                    if (changed && band != b) Box(Modifier.size(8.dp).align(Alignment.TopEnd).background(Theme.accent, CircleShape))
                }
            }
        }
    }
    for ((k, title) in listOf("Hue", "Saturation", "Luminance").withIndex()) {
        val v = hslOf(e, k)[band.ordinal]
        fun reset() { model.lookEditBegan(); model.editLook { it.copy(effects = withHsl(it.effects, k, band.ordinal, 0.0)) }; model.lookEditEnded() }
        Column {
            Row {
                Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 14.sp, modifier = Modifier.weight(1f))
                Text(HslText.format(v), color = if (abs(v) < 0.005) Theme.muted else Theme.accent, fontWeight = FontWeight.Bold,
                     modifier = Modifier.combinedClickable(onDoubleClick = ::reset) {})
            }
            LiveSlider(model, v, -1.0..1.0, swatch(band)) { nv ->
                val x = if (abs(nv) < 0.03) 0.0 else nv
                model.editLook { it.copy(effects = withHsl(it.effects, k, band.ordinal, x)) }
            }
        }
    }
}

/** The number by an HSL slider (iOS: "+12", "-5", "0"). */
object HslText {
    fun format(v: Double): String { val n = Math.round(v * 100).toInt(); return if (v > 0.005) "+$n" else "$n" }
}

/**
 * Tone curve editor (iOS CurveGraph): starts as two points (black and white corners). A finger on a point moves it,
 * anywhere else adds a point on the line under it and moves that one straight away; points keep their place between
 * their neighbours; a quick double tap straightens the curve; a picked middle point can be deleted.
 */
@Composable
private fun CurveGraph(points: List<Double>, color: Color, began: () -> Unit, changed: (List<Double>) -> Unit, ended: () -> Unit) {
    var work by remember { mutableStateOf<List<Pair<Double, Double>>?>(null) }
    var selected by remember { mutableStateOf<Int?>(null) }
    val latest = androidx.compose.runtime.rememberUpdatedState(points)
    val pts = work ?: ToneCurve.points(points)
    Box(Modifier.fillMaxWidth().height(200.dp).clip(RoundedCornerShape(14.dp)).background(Theme.panel2.copy(alpha = 0.6f))) {
        Canvas(Modifier.fillMaxSize().pointerInput(color) {
            var lastTap: Pair<Long, Offset>? = null
            awaitEachGesture {
                val down = awaitFirstDown()
                down.consume()
                val w = size.width.toFloat(); val h = size.height.toFloat()
                val now = System.currentTimeMillis()
                val tap = lastTap
                if (tap != null && now - tap.first < 320 && (tap.second - down.position).getDistance() < 30 * density) {
                    lastTap = null; selected = null
                    began(); changed(Effects.flatCurve); ended()
                    return@awaitEachGesture
                }
                val p = ToneCurve.points(latest.value).toMutableList()
                val reach = 30 * density
                var k = CurveEdit.nearest(p, down.position.x / w, 1 - down.position.y / h, w, h, reach)
                began()
                if (k == null) {
                    val x = (down.position.x / w).toDouble().coerceIn(0.0, 1.0)
                    val i = CurveEdit.insertAt(p, x)
                    if (i == null) { ended(); lastTap = now to down.position; return@awaitEachGesture }
                    p.add(i, x to ToneCurve.value(latest.value, x))
                    k = i
                    work = p.toList(); changed(ToneCurve.flat(p))
                }
                selected = k
                val start = p[k]
                var moved = false
                while (true) {
                    val ev = awaitPointerEvent()
                    val ch = ev.changes.firstOrNull { it.id == down.id } ?: break
                    if (!ch.pressed) break
                    ch.consume()
                    val d = ch.position - down.position
                    if (d.getDistance() > 4 * density) moved = true
                    val q = (work ?: p).toMutableList()
                    q[k] = CurveEdit.move(q, k, start.first + d.x / w, start.second - d.y / h)
                    work = q; changed(ToneCurve.flat(q))
                }
                ended()
                work = null
                lastTap = if (moved) null else now to down.position
            }
        }) {
            val w = size.width; val h = size.height
            for (k in 1..3) {
                drawLine(Color.White.copy(alpha = 0.08f), Offset(w * k / 4, 0f), Offset(w * k / 4, h))
                drawLine(Color.White.copy(alpha = 0.08f), Offset(0f, h * k / 4), Offset(w, h * k / 4))
            }
            drawLine(Color.White.copy(alpha = 0.15f), Offset(0f, h), Offset(w, 0f),
                     pathEffect = androidx.compose.ui.graphics.PathEffect.dashPathEffect(floatArrayOf(10f, 10f)))
            val line = work?.let { ToneCurve.flat(it) } ?: points
            val path = androidx.compose.ui.graphics.Path()
            for (i in 0..96) {
                val x = i / 96.0
                val o = Offset((w * x).toFloat(), (h * (1 - ToneCurve.value(line, x))).toFloat())
                if (i == 0) path.moveTo(o.x, o.y) else path.lineTo(o.x, o.y)
            }
            drawPath(path, color, style = Stroke(width = 2.5.dp.toPx()))
            for ((k, q) in pts.withIndex()) {
                val c = Offset((w * q.first).toFloat(), (h * (1 - q.second)).toFloat())
                val on = selected == k
                val r = (if (on) 9 else 7).dp.toPx()
                drawCircle(if (on) Theme.accent else Theme.panel2, r, c)
                drawCircle(if (on) Theme.accent else color, r, c, style = Stroke(2.5.dp.toPx()))
            }
        }
        val k = selected
        if (k != null && k > 0 && k < pts.size - 1)
            Text("🗑 " + loc("Delete point"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp,
                 modifier = Modifier.align(Alignment.BottomEnd).padding(8.dp)
                     .background(Color.Red.copy(alpha = 0.85f), RoundedCornerShape(50)).clickable {
                         val q = ToneCurve.points(points).toMutableList()
                         if (k < q.size) q.removeAt(k)
                         selected = null
                         began(); changed(ToneCurve.flat(q)); ended()
                     }.padding(horizontal = 10.dp, vertical = 6.dp))
    }
}

/** The curve editor's geometry (kept apart for tests). */
object CurveEdit {
    /** The point under (x, y) (fractions, y up) within `reach` pixels, nearest first. */
    fun nearest(p: List<Pair<Double, Double>>, x: Float, y: Float, w: Float, h: Float, reach: Float): Int? {
        var best: Pair<Int, Float>? = null
        for ((k, q) in p.withIndex()) {
            val d = kotlin.math.hypot((q.first - x) * w, (q.second - y) * h).toFloat()
            if (d < reach && d < (best?.second ?: Float.MAX_VALUE)) best = k to d
        }
        return best?.first
    }

    /** Where a new point at x goes, null when too close to a neighbour (or outside the ends). */
    fun insertAt(p: List<Pair<Double, Double>>, x: Double): Int? {
        val i = p.indexOfFirst { it.first > x }.let { if (it < 0) p.size else it }
        if (i <= 0 || i >= p.size || x - p[i - 1].first <= 0.02 || p[i].first - x <= 0.02) return null
        return i
    }

    /** Point k moved to (x, y): kept between its neighbours and inside the square. */
    fun move(p: List<Pair<Double, Double>>, k: Int, x: Double, y: Double): Pair<Double, Double> {
        val lo = if (k > 0) p[k - 1].first + 0.01 else 0.0
        val hi = if (k < p.size - 1) p[k + 1].first - 0.01 else 1.0
        return x.coerceIn(lo, hi) to y.coerceIn(0.0, 1.0)
    }
}

/** Save as filter: a name, and which of the changed adjustments keep a slider in the filter (iOS SaveFilterMenu). */
@Composable
private fun SaveFilterMenu(model: EditorModel, look: cz.krechler.bombocut.model.Effects, close: () -> Unit) {
    val changed = cz.krechler.bombocut.model.MyFilter.changed(look)
    val def = loc("My filter %lld").replace("%lld", "${cz.krechler.bombocut.model.MyFilterStore.load().size + 1}")
    var name by remember { mutableStateOf("") }
    var picked by remember { mutableStateOf(setOf<LookParam>()) }
    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(loc("Save as filter"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        Text("✕", color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.clickable(onClick = close).padding(10.dp))
        Text(loc("Save"), color = Color.Black, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.accent, RoundedCornerShape(50)).clickable {
                 model.saveLookAsFilter(name.trim().ifEmpty { def }, changed.filter { it in picked }); close()
             }.padding(horizontal = 14.dp, vertical = 7.dp))
    }
    androidx.compose.material3.OutlinedTextField(name, { name = it }, placeholder = { Text(def) }, singleLine = true,
        modifier = Modifier.fillMaxWidth())
    Text(loc("Editable in Filter").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    for (p in listOf<LookParam?>(null) + changed) {
        val on = p == null || p in picked
        Row(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(12.dp))
                .clickable(enabled = p != null) { p?.let { picked = if (it in picked) picked - it else picked + it } }
                .padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            Text(if (on) "●" else "○", color = if (on) Theme.accent else Color.White.copy(alpha = 0.45f), modifier = Modifier.padding(end = 10.dp))
            Text(loc(p?.title ?: "Strength"), color = Color.White.copy(alpha = if (p == null) 0.45f else 1f), fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(p?.display(p.get(cz.krechler.bombocut.model.Look(effects = look))) ?: "100 %", color = Theme.muted, fontWeight = FontWeight.Bold)
        }
    }
    Text(loc(if (look.hasCurves || look.hasHSL) "Pick what you can still fine-tune when you use this filter. Strength is always there. Curves and HSL go into the filter as they are."
             else "Pick what you can still fine-tune when you use this filter. Strength is always there."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
}
