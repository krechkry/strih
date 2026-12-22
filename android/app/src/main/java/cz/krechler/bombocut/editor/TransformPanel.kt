// The Transform panel, ported from Bombocut/Editor/TransformSheet.swift, TransformEdits.swift and ThreeDSheet.swift:
// one panel for a clip, a Stack and a layer. The Transform tab has the mirror, position, scale, stretch, rotation, the
// anchor point and the anamorphic de-squeeze, the 3D tab a trackball and the turn's values. Sliders change the picture
// live, a tap on a number types one; with keyframes everything goes into the keyframe at the playhead (or a new one).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.defaultMinSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Flip
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.LinkOff
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.draw.scale
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.fmt
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.TextRenderer
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CopyProp
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log2
import kotlin.math.pow
import kotlin.math.roundToInt

// MARK: The panel's values (iOS TransformEdits.swift)

/** The Transform panel's tabs; the one used last while the app runs opens again. */
enum class TransformTab { Transform, ThreeD; companion object { var last by mutableStateOf(Transform) } }

private const val aFrame = 1.0 / 30

/** The picked clip's source time at the playhead, held inside the clip (iOS sourceTime). */
private fun EditorModel.placeSource(c: Clip, start: Double): Double = c.retime.source((currentTime - start).coerceIn(0.0, c.duration))

private fun EditorModel.placeLocal(p: Project, s: ClipStack): Double {
    val (a, b) = p.stackTime(s) ?: return 0.0
    return (currentTime - a).coerceIn(0.0, maxOf(0.0, b - a))
}

/** The placement and opacity the Transform panel shows in `p`: the picked Stack's, layer's or clip's at the playhead. */
fun EditorModel.placeIn(p: Project): Pair<ClipTransform, Double>? {
    selectedStackID?.let { id -> return p.stacks.firstOrNull { it.id == id }?.let { s -> s.look(placeLocal(p, s)).let { it.transform to it.opacity } } }
    selectedOverlayID?.let { id -> return p.overlays.firstOrNull { it.id == id }?.takeIf { !it.isAdjustment }?.pose(currentTime) }
    val i = p.clips.indexOfFirst { it.id == selectedClipID }.takeIf { it >= 0 } ?: return null
    return p.clips[i].look(placeSource(p.clips[i], p.clipStarts[i])).let { it.transform to it.opacity }
}

/** The change under the finger included. */
val EditorModel.editedTransform: ClipTransform? get() = placeIn(shown)?.first

private fun Clip.placed(src: Double, change: (ClipTransform, Double) -> Pair<ClipTransform, Double>): Clip {
    if (keyframes.isEmpty()) { val (t, o) = change(transform, opacity); return copy(transform = t, opacity = o) }
    val k = keyframes.firstOrNull { abs(it.t - src) < aFrame } ?: keyAt(src)
    val (t, o) = change(k.look.transform, k.look.opacity)
    return copy(keyframes = (keyframes.filter { it.id != k.id } + k.copy(look = k.look.copy(transform = t, opacity = o))).sortedBy { it.t })
}

private fun ClipStack.placed(local: Double, change: (ClipTransform, Double) -> Pair<ClipTransform, Double>): ClipStack {
    if (keyframes.isEmpty()) { val (t, o) = change(transform, opacity); return copy(transform = t, opacity = o) }
    val k = keyframes.firstOrNull { abs(it.t - local) < aFrame } ?: keyAt(local)
    val (t, o) = change(k.look.transform, k.look.opacity)
    return copy(keyframes = (keyframes.filter { it.id != k.id } + k.copy(look = k.look.copy(transform = t, opacity = o))).sortedBy { it.t })
}

/** `p` with the picked thing's placement and opacity changed: the fixed ones, or the keyframe at the playhead. */
fun EditorModel.placed(p: Project, change: (ClipTransform, Double) -> Pair<ClipTransform, Double>): Project {
    val tidy = { t: ClipTransform, o: Double -> change(t, o).let { (a, b) -> Place.tidy(a) to b } }
    selectedStackID?.let { id -> return p.copy(stacks = p.stacks.map { if (it.id == id) it.placed(placeLocal(p, it), tidy) else it }) }
    selectedOverlayID?.let { id -> return p.copy(overlays = p.overlays.map { if (it.id == id && !it.isAdjustment) it.changePose(currentTime, tidy) else it }) }
    val i = p.clips.indexOfFirst { it.id == selectedClipID }.takeIf { it >= 0 } ?: return p
    return p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].placed(placeSource(it[i], p.clipStarts[i]), tidy) })
}

/** Live change under a finger (iOS editTransform); `liveEnded` makes it one undo step. */
fun EditorModel.editPlace(change: (ClipTransform) -> ClipTransform) = editLive { p -> placed(p) { t, o -> change(t) to o } }

/** One change as one undo step (a typed value, a reset, a chip). */
fun EditorModel.setPlace(change: (ClipTransform) -> ClipTransform) {
    val n = placed(project) { t, o -> change(t) to o }
    if (n != project) mutate { n }
}

/** The picture's size on a canvas w x h before its scale: the clip fitted or filled, the layer at its base size, the
 *  Stack's whole canvas (iOS transformBase). */
fun EditorModel.placeBase(w: Double, h: Double): Pair<Double, Double> {
    val p = shown
    if (selectedStackID != null) return w to h
    selectedOverlay?.let { o -> return layerBase(p.overlays.firstOrNull { it.id == o.id } ?: o, p.canvas.aspect).let { (a, b) -> a * w to b * h } }
    val c = p.clips.firstOrNull { it.id == selectedClipID } ?: return w to h
    return c.baseFraction(p.canvas.aspect).let { (a, b) -> a * w to b * h }
}

/** Only proportions matter to the panel's math (iOS unitCanvas). */
val EditorModel.unitCanvas: Pair<Double, Double> get() = 1000 * maxOf(project.canvas.aspect, 0.01) to 1000.0

/** The anchor moved (fractions of the picture from its middle), the picture staying put. */
fun EditorModel.anchorMoved(t: ClipTransform, ax: Double, ay: Double): ClipTransform {
    val (w, h) = unitCanvas
    val (bw, bh) = placeBase(w, h)
    return Place.withAnchor(t, ax, ay, bw, bh, w, h)
}

/** Fill on a picture or video layer (iOS fillOverlay): in the middle, upright, just big enough to cover the frame. */
fun EditorModel.fillOverlay() {
    val o = selectedOverlay?.takeIf { it.isMedia } ?: return
    if (currentTime < o.start || currentTime >= o.end) currentTime = o.start + 0.01
    val (bw, bh) = o.baseFraction(project.canvas.aspect)
    setPlace { ClipTransform(scale = maxOf(1 / maxOf(bw, 1e-6), 1 / maxOf(bh, 1e-6))) }
}

/** The de-squeeze of the picked clip or picture / video layer (null: nothing it applies to). */
val EditorModel.editedDesqueeze: Double?
    get() {
        if (selectedStackID != null) return null
        selectedOverlay?.let { o -> return if (o.isMedia) o.desqueeze ?: 1.0 else null }
        return selectedIndex?.let { project.clips[it].desqueeze ?: 1.0 }
    }

/** Anamorphic footage shown as wide as it was shot: the picture's shape becomes `d` times wider (one undo step). */
fun EditorModel.setDesqueeze(d: Double) {
    val new = d.takeIf { abs(it - 1) >= 0.001 }
    selectedOverlay?.let { o ->
        if (!o.isMedia || o.desqueeze == new) return
        val native = (o.aspect ?: 1.0) / (o.desqueeze ?: 1.0)
        changeOverlay(o.id) { it.copy(desqueeze = new, aspect = native * (new ?: 1.0)) }
        return
    }
    if (selectedStackID != null) return
    val c = selectedIndex?.let { project.clips[it] } ?: return
    if (c.desqueeze == new) return
    val native = (c.aspect ?: project.canvas.aspect) / (c.desqueeze ?: 1.0)
    mutate { p -> p.copy(clips = p.clips.map { if (it.id == c.id) it.copy(desqueeze = new, aspect = native * (new ?: 1.0)) else it }) }
}

/** What is picked shows at the playhead (the crosshair and the fingers only work then). */
val EditorModel.placeOnScreen: Boolean
    get() {
        selectedStack?.let { s -> val (a, b) = project.stackTime(s) ?: return false; return currentTime >= a - 0.01 && currentTime < b + 0.01 }
        selectedOverlay?.let { o -> return currentTime >= o.start - 0.01 && currentTime < o.end + 0.01 }
        return selectedSource != null
    }

private val textSizes = LinkedHashMap<Triple<String, cz.krechler.bombocut.model.CaptionStyle, Int>, Pair<Double, Double>>()

/** A layer's size before its transform as fractions of the canvas; a text's own block (iOS baseSize). */
fun layerBase(o: Overlay, aspect: Double): Pair<Double, Double> {
    val text = (o.kind as? OverlayKind.Text)?.text ?: return o.baseFraction(aspect)
    val h = if (aspect < 1) (720 / aspect).roundToInt() else 720
    val w = if (aspect < 1) 720 else (720 * aspect).roundToInt()
    return textSizes.getOrPut(Triple(text, o.style, (aspect * 10_000).roundToInt())) {
        if (textSizes.size > 24) textSizes.remove(textSizes.keys.first())
        val b = runCatching { TextRenderer.render(text, o.style, w, h, wrap = true) }.getOrNull() ?: return@getOrPut 0.2 to 0.06
        b.width.toDouble() / w to b.height.toDouble() / h
    }
}

// MARK: Typing a value (iOS TransformTyping)

class TransformTyping(val title: String, val unit: String, val value: Double, val note: String = "", val commit: (Double) -> Unit) {
    companion object {
        fun number(s: String): Double? =
            s.replace(',', '.').replace("%", "").replace("°", "").replace("×", "").trim().toDoubleOrNull()?.takeIf { it.isFinite() }
        fun text(v: Double): String = if (abs(v - Math.round(v)) < 0.05) "${Math.round(v)}" else fmt("%.1f", v)
    }
}

/** The dialog with a number field a tapped value opens. */
@Composable
fun TypeNumber(t: TransformTyping, close: () -> Unit) {
    val start = TransformTyping.text(t.value)
    var draft by remember(t) { mutableStateOf(TextFieldValue(start, TextRange(0, start.length))) }
    val focus = remember { FocusRequester() }
    fun done() { TransformTyping.number(draft.text)?.let(t.commit); close() }
    AlertDialog(onDismissRequest = close, containerColor = Theme.panel2,
        title = { Text(loc(t.title), color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp) },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                if (t.note.isNotEmpty()) PanelNote(t.note)
                OutlinedTextField(draft, { draft = it }, singleLine = true, modifier = Modifier.fillMaxWidth().focusRequester(focus),
                    suffix = { if (t.unit.isNotEmpty()) Text(t.unit) },
                    keyboardOptions = KeyboardOptions(keyboardType = KeyboardType.Text, imeAction = ImeAction.Done),
                    keyboardActions = KeyboardActions(onDone = { done() }))
            }
            LaunchedEffect(Unit) { runCatching { focus.requestFocus() } }
        },
        confirmButton = { TextButton(::done) { Text(loc("Done"), color = Theme.accent, fontWeight = FontWeight.Bold) } },
        dismissButton = { TextButton(close) { Text(loc("Cancel"), color = Color.White) } })
}

// MARK: Shared rows (iOS TransformSheet.swift)

/** One value: its name, the number (tap it to type one), a reset and a slider. */
@Composable
fun TransformRow(title: String, text: String, keyed: Boolean, slider: Double, range: ClosedFloatingPointRange<Double>,
                 changed: (Double) -> Unit, ended: () -> Unit, type: () -> Unit, reset: () -> Unit) {
    val haptic = LocalHapticFeedback.current
    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(if (title.length == 1) title else loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1,
                 overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            NumberBubble(text, keyed, loc(title), type)
            RoundReset(loc("Reset")) { reset(); haptic.performHapticFeedback(HapticFeedbackType.ContextClick) }
        }
        CompositionLocalProvider(LocalSliderKeyed provides keyed) { SliderReset(reset) { BSlider(slider, range, changed, ended) } }
    }
}

/** A value in its box, lime when keyframed at the playhead; a tap types it. */
@Composable
fun NumberBubble(text: String, keyed: Boolean = false, label: String = "", type: () -> Unit) =
    Box(Modifier.background(if (keyed) Theme.accent else Theme.panel2, RoundedCornerShape(12.dp)).clickable(onClick = type)
            .defaultMinSize(minWidth = 58.dp, minHeight = 30.dp).padding(horizontal = 6.dp)
            .semantics { if (label.isNotEmpty()) contentDescription = "$label $text" }, contentAlignment = Alignment.Center) {
        Text(text, color = if (keyed) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1)
    }

/** The reset arrow turns the other way than Material's refresh (iOS arrow.counterclockwise). */
@Composable
fun RoundReset(label: String, size: Int = 30, tap: () -> Unit) =
    Box(Modifier.size(size.dp).background(Theme.panel2, CircleShape).clickable(onClick = tap)
            .semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
        Icon(Icons.Filled.Refresh, null, tint = Color.White.copy(alpha = 0.75f), modifier = Modifier.size((size * 0.53f).dp).scale(-1f, 1f))
    }

/** A capsule chip as wide as its share of the row, lime when on. */
@Composable
fun TransformChip(title: String, on: Boolean, modifier: Modifier = Modifier, icon: ImageVector? = null, turned: Boolean = false, tap: () -> Unit) {
    val haptic = LocalHapticFeedback.current
    Row(modifier.height(36.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
            .clickable { haptic.performHapticFeedback(HapticFeedbackType.SegmentTick); tap() }.padding(horizontal = 8.dp),
        horizontalArrangement = Arrangement.Center, verticalAlignment = Alignment.CenterVertically) {
        icon?.let { Icon(it, null, tint = if (on) Color.Black else Color.White, modifier = Modifier.padding(end = 6.dp).size(16.dp).rotate(if (turned) 90f else 0f)) }
        Text(loc(title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
private fun Heading(title: String) = Text(loc(title), color = Color.White, fontWeight = FontWeight.Black, fontSize = 15.sp)

@Composable
fun PanelNote(text: String) = Text(loc(text), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, lineHeight = 17.sp)

// MARK: The panel

@Composable
fun TransformPanel(model: EditorModel, seek: (Double) -> Unit) {
    if (model.editedTransform == null) return
    val tab = TransformTab.last
    PanelHeader(0) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TransformChip("Transform", tab == TransformTab.Transform) { TransformTab.last = TransformTab.Transform }
            TransformChip("3D", tab == TransformTab.ThreeD) { TransformTab.last = TransformTab.ThreeD }
            Spacer(Modifier.weight(1f))
            RoundReset(loc("Reset this tab"), 38) { model.setPlace(if (tab == TransformTab.Transform) Place::flatReset else Place::turnReset) }
        }
    }
    Row(verticalAlignment = Alignment.CenterVertically) { KeyBar(model, seek) }
    var typing by remember { mutableStateOf<TransformTyping?>(null) }
    typing?.let { TypeNumber(it) { typing = null } }
    if (tab == TransformTab.Transform) TransformTabView(model) { typing = it } else ThreeDTabView(model) { typing = it }
}

@Composable
private fun TransformTabView(model: EditorModel, ask: (TransformTyping) -> Unit) {
    val (t, opacity) = model.placeIn(model.shown) ?: return
    val keyed = model.anyKeyframeHere
    val ended = { model.liveEnded() }
    fun label(v: Double, unit: String) = TransformTyping.text(v) + " " + unit

    @Composable
    fun row(title: String, shown: Double, unit: String, range: ClosedFloatingPointRange<Double>, set: (Double, ClipTransform) -> ClipTransform) =
        TransformRow(title, label(shown, unit), keyed, shown, range, changed = { v -> model.editPlace { set(v, it) } }, ended = ended,
                     type = { ask(TransformTyping(title, unit, shown) { v -> model.setPlace { set(v, it) } }) },
                     reset = { model.setPlace { set(0.0, it) } })

    // Fill: a picture or video layer just covers the frame (iOS 1.5 26)
    val layer = model.selectedOverlay
    // the mirror lives with the crop: pictures, videos, clips and Stacks (not texts)
    if (layer == null || layer.isMedia) {
        val c = model.editedCrop(model.shown) ?: CropRect()
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Heading("Mirror")
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                TransformChip("Horizontal", c.flipX, Modifier.weight(1f), Icons.Filled.Flip) { model.setCrop { it.copy(flipX = !it.flipX) } }
                TransformChip("Vertical", c.flipY, Modifier.weight(1f), Icons.Filled.Flip, turned = true) { model.setCrop { it.copy(flipY = !it.flipY) } }
            }
        }
    }
    Heading("Position")
    row("X", t.x * 100, "%", -100.0..100.0) { v, tr -> tr.copy(x = v / 100) }
    row("Y", t.y * 100, "%", -100.0..100.0) { v, tr -> tr.copy(y = v / 100) }
    // scale on a log slider (10 % ... 500 %, even steps for zooming in and out)
    TransformRow("Scale", label(t.scale * 100, "%"), keyed, log2(maxOf(t.scale, 0.01)), log2(0.1)..log2(5.0),
                 changed = { v -> model.editPlace { it.copy(scale = 2.0.pow(v)) } }, ended = ended,
                 type = { ask(TransformTyping("Scale", "%", t.scale * 100) { v -> model.setPlace { it.copy(scale = (v / 100).coerceIn(0.05, 20.0)) } }) },
                 reset = { model.setPlace { it.copy(scale = 1.0) } })
    StretchRows(model, t, keyed, ask)
    row("Rotation", Math.toDegrees(t.rotation), "°", -180.0..180.0) { v, tr -> tr.copy(rotation = Math.toRadians(v)) }
    // the pivot, from the picture's middle (-50 % ... 50 % = its edges); moving it never moves the picture
    Heading("Anchor point")
    val ax = t.anchorX ?: 0.0; val ay = t.anchorY ?: 0.0
    TransformRow("X", label(ax * 100, "%"), keyed, ax * 100, -50.0..50.0,
                 changed = { v -> model.editPlace { model.anchorMoved(it, v / 100, it.anchorY ?: 0.0) } }, ended = ended,
                 type = { ask(TransformTyping("Anchor point", "%", ax * 100) { v -> model.setPlace { model.anchorMoved(it, v / 100, it.anchorY ?: 0.0) } }) },
                 reset = { model.setPlace { model.anchorMoved(it, 0.0, it.anchorY ?: 0.0) } })
    TransformRow("Y", label(ay * 100, "%"), keyed, ay * 100, -50.0..50.0,
                 changed = { v -> model.editPlace { model.anchorMoved(it, it.anchorX ?: 0.0, v / 100) } }, ended = ended,
                 type = { ask(TransformTyping("Anchor point", "%", ay * 100) { v -> model.setPlace { model.anchorMoved(it, it.anchorX ?: 0.0, v / 100) } }) },
                 reset = { model.setPlace { model.anchorMoved(it, it.anchorX ?: 0.0, 0.0) } })
    model.editedDesqueeze?.let { d ->
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Heading("Anamorphic de-squeeze")
            for (part in listOf(1.0, 1.33, 1.5, 1.55, 1.8, 2.0).chunked(3)) Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (f in part) TransformChip(if (f == 1.0) "Off" else (if (f == 2.0) "2" else "$f") + "×", abs(d - f) < 0.001, Modifier.weight(1f)) { model.setDesqueeze(f) }
            }
        }
    }
    PanelNote("Drag the crosshair on the preview to move the anchor point. Scale, rotation and the 3D turns go around it.")
    // a layer's opacity (Android keeps it here too, iOS has it in Composite)
    if (layer != null) {
        fun fade(v: Double) = model.placed(model.project) { tr, _ -> tr to v.coerceIn(0.0, 1.0) }.let { n -> if (n != model.project) model.mutate { n } }
        TransformRow("Opacity", label(opacity * 100, "%"), keyed, opacity * 100, 0.0..100.0,
                     changed = { v -> model.editLive { p -> model.placed(p) { tr, _ -> tr to v / 100 } } }, ended = ended,
                     type = { ask(TransformTyping("Opacity", "%", opacity * 100) { v -> fade(v / 100) }) }, reset = { fade(1.0) })
    }
    // the same placement on others: layers, clips and Stacks (iOS 1.5 24)
    if (layer != null) LayerApplyRow(model, LayerApply.transform)
    CrossCopyRow(model, CopyProp.transform)
}

/** Stretch X and Y (20 % ... 500 %, log sliders). Linked: the other side follows by the same factor. */
@Composable
private fun StretchRows(model: EditorModel, t: ClipTransform, keyed: Boolean, ask: (TransformTyping) -> Unit) {
    val context = LocalContext.current
    val store = remember { cz.krechler.bombocut.app.PrefsSettings(context) }
    var linked by remember { mutableStateOf(store.bool("stretchLinked") ?: false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Heading("Stretch")
        Spacer(Modifier.weight(1f))
        TransformChip("Link X and Y", linked, icon = if (linked) Icons.Filled.Link else Icons.Filled.LinkOff) { linked = !linked; store.set("stretchLinked", linked) }
    }
    fun apply(v: Double, tr: ClipTransform, x: Boolean): ClipTransform {
        val n = v.coerceIn(0.05, 20.0)
        val k = if (linked) n / maxOf(if (x) tr.sx else tr.sy, 0.0001) else 1.0
        return if (x) tr.copy(stretchX = n, stretchY = (tr.sy * k).coerceIn(0.05, 20.0)) else tr.copy(stretchY = n, stretchX = (tr.sx * k).coerceIn(0.05, 20.0))
    }
    for (x in listOf(true, false)) {
        val title = if (x) "Stretch X" else "Stretch Y"
        val v = if (x) t.sx else t.sy
        TransformRow(title, TransformTyping.text(v * 100) + " %", keyed, log2(maxOf(v, 0.01)), log2(0.2)..log2(5.0),
                     changed = { s -> model.editPlace { apply(2.0.pow(s), it, x) } }, ended = { model.liveEnded() },
                     type = { ask(TransformTyping(title, "%", v * 100) { n -> model.setPlace { apply(n / 100, it, x) } }) },
                     reset = { model.setPlace { it.copy(stretchX = if (x || linked) null else it.stretchX, stretchY = if (!x || linked) null else it.stretchY) } })
    }
}

// MARK: 3D tab (iOS ThreeDSheet.swift)

@Composable
private fun ThreeDTabView(model: EditorModel, ask: (TransformTyping) -> Unit) {
    val t = model.editedTransform ?: return
    val keyed = model.anyKeyframeHere
    val ended = { model.liveEnded() }
    Box(Modifier.fillMaxWidth(), contentAlignment = Alignment.Center) {
        Trackball(t, changed = { r -> model.editPlace { it.copy(tiltX = r.tiltX, tiltY = r.tiltY, roll = r.roll) } }, ended = ended)
    }
    PanelNote("One finger rolls the ball, two fingers twist it around Z. It locks to an axis when you move straight.")

    /** An angle in degrees (the slider covers one turn each way; typed values can be any number of turns). */
    @Composable
    fun angle(title: String, v: Double, set: (Double, ClipTransform) -> ClipTransform) {
        val deg = Math.toDegrees(v)
        TransformRow(title, TransformTyping.text(deg) + " °", keyed, deg.coerceIn(-360.0, 360.0), -360.0..360.0,
                     changed = { d -> model.editPlace { set(d * PI / 180, it) } }, ended = ended,
                     type = { ask(TransformTyping(title, "°", deg) { d -> model.setPlace { set(d * PI / 180, it) } }) },
                     reset = { model.setPlace { set(0.0, it) } })
    }
    @Composable
    fun percent(title: String, v: Double, range: ClosedFloatingPointRange<Double>, neutral: Double, set: (Double, ClipTransform) -> ClipTransform) =
        TransformRow(title, TransformTyping.text(v) + " %", keyed, v, range,
                     changed = { n -> model.editPlace { set(n, it) } }, ended = ended,
                     type = { ask(TransformTyping(title, "%", v) { n -> model.setPlace { set(n.coerceIn(range.start, range.endInclusive), it) } }) },
                     reset = { model.setPlace { set(neutral, it) } })
    angle("Tilt X", t.tiltX ?: 0.0) { v, tr -> tr.copy(tiltX = v) }
    angle("Tilt Y", t.tiltY ?: 0.0) { v, tr -> tr.copy(tiltY = v) }
    angle("Rotate Z", t.roll ?: 0.0) { v, tr -> tr.copy(roll = v) }
    percent("Perspective", (t.perspective ?: 0.5) * 100, 0.0..100.0, 50.0) { v, tr -> tr.copy(perspective = v / 100) }
    percent("Depth", (t.depth ?: 0.0) * 100, -200.0..50.0, 0.0) { v, tr -> tr.copy(depth = v / 100) }
    OnOffRow("Back side", "Past a quarter turn the back shows, mirrored like a card.", t.hideBack != true) { on -> model.setPlace { it.copy(hideBack = !on) } }
    SpinTriggerPill(model)
}
