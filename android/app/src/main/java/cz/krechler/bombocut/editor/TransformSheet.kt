// Ported from Bombocut/Editor/CropSheet.swift + TransformSheet.swift (the Transform and Crop tabs for a main-track
// clip), Sheets.swift (CanvasSheet, BackgroundSheet) and the Fill tool of EditorView.swift.
// Android: the values commit when the finger lifts (one undo step, the preview shows it then); the keyframe
// buttons sit in the panel (iOS: the diamond beside the time); the crop rectangle and ellipse have sliders (iOS:
// drag them on the preview). Not yet: the 3D tab and Spin, the drawn curve crop, typing a value, Apply to, the
// crosshair for the anchor on the preview, Stacks and layers in this panel.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowLeft
import androidx.compose.material.icons.automirrored.filled.KeyboardArrowRight
import androidx.compose.material.icons.filled.Link
import androidx.compose.material.icons.filled.OpenInFull
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Canvas
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CropKind
import cz.krechler.bombocut.model.CropRect
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.log2
import kotlin.math.pow
import kotlin.math.roundToInt

/** The Transform panel's tabs (iOS TransformTab, without 3D yet). */
enum class TransformTab { transform, crop }

/** The tab used last while the app runs (the panel opens on it). */
private var lastTransformTab = TransformTab.transform

/** Linked stretch (iOS @AppStorage "stretchLinked"; here for the app's run). */
private var stretchLinkedMemory = false

/** iOS TransformTyping.text: whole numbers plain, else one decimal. */
private fun num(v: Double): String = Fmt.swiftRounded(v).let { r -> if (abs(v - r) < 0.05) "${r.toLong()}" else Fmt.cFixed(v, 1) }

@Composable
fun TransformSheet(model: EditorModel, scrub: (Double) -> Unit) {
    if (model.selectedStack == null && model.transformLayer == null && (model.selectedOverlayID != null || model.selectedIndex == null)) return
    // the preview shows what the panel works on
    LaunchedEffect(model.selectedClipID, model.selectedOverlayID, model.selectedStackID) { model.playheadIntoSelected(scrub) }
    val crops = model.cropsSelected
    var tab by remember { mutableStateOf(lastTransformTab) }
    val c = model.editedCrop ?: CropRect()
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        PanelTab("Transform", tab == TransformTab.transform) { tab = TransformTab.transform; lastTransformTab = tab }
        if (crops) PanelTab("Crop", tab == TransformTab.crop) { tab = TransformTab.crop; lastTransformTab = tab }
        Spacer(Modifier.weight(1f))
        RoundIcon(Icons.Filled.RestartAlt, "Reset this tab") { resetTab(model, c, tab) }
    }
    KeyframeRow(model, scrub)
    when (if (crops) tab else TransformTab.transform) {
        TransformTab.transform -> TransformTabView(model)
        TransformTab.crop -> CropTab(model, c)
    }
}

/** Reset: what the tab shows goes back (Transform: the flat placement, Crop: the shape being edited). The mirror stays. */
private fun resetTab(model: EditorModel, c: CropRect, tab: TransformTab) {
    when (tab) {
        TransformTab.transform -> model.setTransform { t ->
            ClipTransform(tiltX = t.tiltX, tiltY = t.tiltY, roll = t.roll, perspective = t.perspective, depth = t.depth, hideBack = t.hideBack)
        }
        TransformTab.crop -> when (c.kind) {
            CropKind.rect -> model.setCrop(CropRect(flipX = c.flipX, flipY = c.flipY))
            CropKind.ellipse -> model.setCropShape(c.copy(ellipse = null, feather = 0.0, invert = false))
            CropKind.curve -> model.setCropShape(c.copy(points = emptyList(), feather = 0.0, invert = false))
        }
    }
}

/** Previous keyframe, add / delete one at the playhead, next keyframe (iOS: the diamond by the time and the arrows). */
@Composable
private fun KeyframeRow(model: EditorModel, scrub: (Double) -> Unit) {
    val here = model.transformKeyed
    val prev = model.keyframeStep(-1)
    val next = model.keyframeStep(1)
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        RoundIcon(Icons.AutoMirrored.Filled.KeyboardArrowLeft, "Previous keyframe", enabled = prev != null) { prev?.let(scrub) }
        Row(
            Modifier.weight(1f).heightIn(min = 40.dp)
                .background(if (here) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                .clickable { model.toggleKeyframe() }.padding(horizontal = 14.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.Center,
        ) {
            Text(if (here) "◆" else "◇", color = if (here) Color.Black else Color.White, fontSize = 16.sp, fontWeight = FontWeight.Black)
            Spacer(Modifier.width(8.dp))
            Text(loc(if (here) "Delete keyframe" else "Add keyframe"), color = if (here) Color.Black else Color.White,
                 fontWeight = FontWeight.Bold, maxLines = 1)
        }
        RoundIcon(Icons.AutoMirrored.Filled.KeyboardArrowRight, "Next keyframe", enabled = next != null) { next?.let(scrub) }
    }
}

// MARK: Transform tab

@Composable
private fun TransformTabView(model: EditorModel) {
    val t = model.editedTransform ?: ClipTransform()
    val keyed = model.transformKeyed
    val c = model.editedCrop ?: CropRect()
    if (model.cropsSelected) {
        Heading("Mirror")
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Chip("Horizontal", c.flipX, Modifier.weight(1f)) { model.setCropShape(c.copy(flipX = !c.flipX)) }
            Chip("Vertical", c.flipY, Modifier.weight(1f)) { model.setCropShape(c.copy(flipY = !c.flipY)) }
        }
    }
    Heading("Position")
    ValueRow("X", t.x * 100, "%", -100.0..100.0, keyed, { model.setTransform { tr -> tr.copy(x = 0.0) } }) { v -> model.setTransform { it.copy(x = v / 100) } }
    ValueRow("Y", t.y * 100, "%", -100.0..100.0, keyed, { model.setTransform { tr -> tr.copy(y = 0.0) } }) { v -> model.setTransform { it.copy(y = v / 100) } }
    // Scale on a log slider (10 % ... 500 %, even steps for zooming in and out)
    LogRow("Scale", t.scale, 0.1..5.0, keyed, { model.setTransform { it.copy(scale = 1.0) } }) { v -> model.setTransform { it.copy(scale = v) } }
    StretchRows(model, t, keyed)
    ValueRow("Rotation", t.rotation * 180 / PI, "°", -180.0..180.0, keyed, { model.setTransform { it.copy(rotation = 0.0) } }) { v ->
        model.setTransform { it.copy(rotation = v * PI / 180) }
    }
    // the pivot, from the picture's middle (-50 % ... 50 % = its edges); moving it never moves the picture
    Heading("Anchor point")
    ValueRow("X", t.anchorX * 100, "%", -50.0..50.0, keyed, { model.setAnchor(0.0, t.anchorY) }) { v -> model.setAnchor(v / 100, t.anchorY) }
    ValueRow("Y", t.anchorY * 100, "%", -50.0..50.0, keyed, { model.setAnchor(t.anchorX, 0.0) }) { v -> model.setAnchor(t.anchorX, v / 100) }
    model.editedDesqueeze?.let { d ->
        // anamorphic footage (squeezed in camera by the lens) shown as wide as it was shot
        Heading("Anamorphic de-squeeze")
        val factors = listOf(1.0, 1.33, 1.5, 1.55, 1.8, 2.0)
        for (row in factors.chunked(3)) {
            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                for (f in row) Chip(if (f == 1.0) "Off" else Fmt.g(f) + "×", abs(d - f) < 0.001, Modifier.weight(1f), translate = f == 1.0) {
                    model.setDesqueeze(f)
                }
            }
        }
    }
}

@Composable
private fun StretchRows(model: EditorModel, t: ClipTransform, keyed: Boolean) {
    var linked by remember { mutableStateOf(stretchLinkedMemory) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Stretch"), color = Color.White, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
        Row(
            Modifier.background(if (linked) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                .clickable { linked = !linked; stretchLinkedMemory = linked }.padding(horizontal = 11.dp, vertical = 5.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Icon(Icons.Filled.Link, null, tint = if (linked) Color.Black else Color.White, modifier = Modifier.size(14.dp))
            Spacer(Modifier.width(5.dp))
            Text(loc("Link X and Y"), color = if (linked) Color.Black else Color.White, fontSize = 12.sp, fontWeight = FontWeight.Black)
        }
    }
    // squeeze / stretch one side (20 % ... 500 %); linked: the other side follows by the same factor
    fun stretched(n0: Double, x: Boolean, tr: ClipTransform): ClipTransform {
        val n = n0.coerceIn(0.05, 20.0)
        val old = if (x) tr.stretchX else tr.stretchY
        var out = if (x) tr.copy(stretchX = n) else tr.copy(stretchY = n)
        if (linked) {
            val k = n / maxOf(old, 0.0001)
            out = if (x) out.copy(stretchY = (out.stretchY * k).coerceIn(0.05, 20.0)) else out.copy(stretchX = (out.stretchX * k).coerceIn(0.05, 20.0))
        }
        return out
    }
    for (x in listOf(true, false)) {
        LogRow(if (x) "Stretch X" else "Stretch Y", if (x) t.stretchX else t.stretchY, 0.2..5.0, keyed,
               { model.setTransform { tr -> if (linked) tr.copy(stretchX = 1.0, stretchY = 1.0) else if (x) tr.copy(stretchX = 1.0) else tr.copy(stretchY = 1.0) } }) { v ->
            model.setTransform { stretched(v, x, it) }
        }
    }
}

// MARK: Crop tab

@Composable
private fun CropTab(model: EditorModel, c: CropRect) {
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Chip("Rectangle", c.kind == CropKind.rect, Modifier.weight(1f)) { if (c.kind != CropKind.rect) model.setCropShape(c.copy(kind = CropKind.rect)) }
        Chip("Ellipse", c.kind == CropKind.ellipse, Modifier.weight(1f)) { if (c.kind != CropKind.ellipse) model.setCropShape(c.copy(kind = CropKind.ellipse)) }
    }
    when (c.kind) {
        CropKind.rect -> {
            // the sides (iOS drags the lime edges on the preview); each side leaves at least 5 % of the picture
            Fraction("Left", c.left, 0.0..maxOf(0.05, 0.95 - c.right)) { v -> model.setCrop(c.copy(left = v)) }
            Fraction("Right", c.right, 0.0..maxOf(0.05, 0.95 - c.left)) { v -> model.setCrop(c.copy(right = v)) }
            Fraction("Top", c.top, 0.0..maxOf(0.05, 0.95 - c.bottom)) { v -> model.setCrop(c.copy(top = v)) }
            Fraction("Bottom", c.bottom, 0.0..maxOf(0.05, 0.95 - c.top)) { v -> model.setCrop(c.copy(bottom = v)) }
            Fraction("Softness", c.softness) { v -> model.setCrop(c.copy(softness = v)) }
            Fraction("Rounded corners", c.radius) { v -> model.setCrop(c.copy(radius = v)) }
        }
        CropKind.ellipse -> {
            val aspect = model.transformLayer?.aspect ?: model.selectedIndex?.let { model.project.clips[it].aspect } ?: model.project.canvas.aspect
            val e = c.ellipse(aspect)
            Heading("Position")
            Fraction("X", e.cx) { v -> model.setCropShape(c.copy(ellipse = e.copy(cx = v))) }
            Fraction("Y", e.cy) { v -> model.setCropShape(c.copy(ellipse = e.copy(cy = v))) }
            Heading("Size")
            Fraction("Width", e.rx, 0.02..1.0) { v -> model.setCropShape(c.copy(ellipse = e.copy(rx = v))) }
            Fraction("Height", e.ry, 0.02..1.0) { v -> model.setCropShape(c.copy(ellipse = e.copy(ry = v))) }
            Fraction("Feather", c.feather) { v -> model.setCropShape(c.copy(feather = v)) }
            OnOffRow("Invert", "Keep the outside instead.", c.invert) { v -> model.setCropShape(c.copy(invert = v)) }
        }
        CropKind.curve -> {
            Text(loc("This curve crop was drawn on the iPhone. It is kept, but Android doesn't show it yet."),
                 color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        }
    }
}

// MARK: Rows and chips (TransformRow, TransformChip)

@Composable
private fun Heading(title: String) {
    Text(loc(title), color = Color.White, fontWeight = FontWeight.Black)
}

/** One value: its name, the number (lime on a keyframe), a reset, and a slider; commits when the finger lifts. */
@Composable
private fun ValueRow(title: String, shown: Double, unit: String, range: ClosedFloatingPointRange<Double>, keyed: Boolean,
                     reset: () -> Unit, set: (Double) -> Unit) {
    var v by remember(title, unit, shown) { mutableStateOf(shown) }
    ValueHead(title, num(v) + " " + unit, keyed, reset)
    BSlider(v.coerceIn(range.start, range.endInclusive), range, { v = it }, { set(v) })
}

/** A scale on a log slider (shown in %). */
@Composable
private fun LogRow(title: String, value: Double, range: ClosedFloatingPointRange<Double>, keyed: Boolean,
                   reset: () -> Unit, set: (Double) -> Unit) {
    var s by remember(title, value) { mutableStateOf(log2(maxOf(value, 0.01))) }
    ValueHead(title, num(2.0.pow(s) * 100) + " %", keyed, reset)
    val lo = log2(range.start); val hi = log2(range.endInclusive)
    BSlider(s.coerceIn(lo, hi), lo..hi, { s = it }, { set(2.0.pow(s)) })
}

/** A 0...1 value shown in % (the crop's sliders). */
@Composable
private fun Fraction(title: String, value: Double, range: ClosedFloatingPointRange<Double> = 0.0..1.0, set: (Double) -> Unit) {
    var v by remember(title, value) { mutableStateOf(value) }
    Row {
        Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(v * 100).roundToInt()}", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(v.coerceIn(range.start, range.endInclusive), range, { v = it }, { set(v) })
}

@Composable
private fun ValueHead(title: String, text: String, keyed: Boolean, reset: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, maxLines = 1, modifier = Modifier.weight(1f))
        Text(text, color = if (keyed) Color.Black else Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
             modifier = Modifier.widthIn(min = 58.dp).background(if (keyed) Theme.accent else Theme.panel2, RoundedCornerShape(12.dp))
                 .padding(horizontal = 6.dp, vertical = 5.dp))
        RoundIcon(Icons.Filled.RestartAlt, "Reset", dim = 30, onClick = reset)
    }
}

/** A capsule chip like the rest of the app's chips (lime when on). */
@Composable
private fun Chip(title: String, on: Boolean, modifier: Modifier = Modifier, translate: Boolean = true, onClick: () -> Unit) {
    Box(modifier.heightIn(min = 36.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50)).clickable(onClick = onClick)
            .padding(horizontal = 8.dp), contentAlignment = Alignment.Center) {
        Text(if (translate) loc(title) else title, color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, maxLines = 1)
    }
}

@Composable
private fun PanelTab(title: String, on: Boolean, onClick: () -> Unit) {
    Box(Modifier.height(36.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50)).clickable(onClick = onClick)
            .padding(horizontal = 13.dp), contentAlignment = Alignment.Center) {
        Text(loc(title), color = if (on) Color.Black else Color.White, fontWeight = if (on) FontWeight.Black else FontWeight.Bold)
    }
}

@Composable
private fun RoundIcon(icon: androidx.compose.ui.graphics.vector.ImageVector, label: String, dim: Int = 36, enabled: Boolean = true,
                      onClick: () -> Unit) {
    Box(Modifier.size(dim.dp).background(Theme.panel2, CircleShape).clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center) {
        Icon(icon, loc(label), tint = Color.White.copy(alpha = if (enabled) 0.85f else 0.3f), modifier = Modifier.size((dim * 0.5f).dp))
    }
}

// MARK: The Fill tool (iOS: Fill, hold for Fill all clips / Fit all clips)

@OptIn(ExperimentalFoundationApi::class)
@Composable
fun FillTool(model: EditorModel, act: ToolActions) {
    var menu by remember { mutableStateOf(false) }
    Box {
        Column(
            Modifier.width(66.dp).height(64.dp).combinedClickable(onClick = { act.pause(); model.fitClip(true) }, onLongClick = { menu = true }),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
        ) {
            Icon(Icons.Filled.OpenInFull, null, tint = Color.White, modifier = Modifier.size(22.dp))
            Spacer(Modifier.height(6.dp))
            Text(loc("Fill"), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 2)
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(text = { Text(loc("Fill all clips")) }, onClick = { menu = false; act.pause(); model.fitAll(true) })
            DropdownMenuItem(text = { Text(loc("Fit all clips")) }, onClick = { menu = false; act.pause(); model.fitAll(false) })
        }
    }
}

// MARK: Aspect (CanvasSheet)

private val canvasPresets = listOf(9.0 to 16.0, 4.0 to 5.0, 1.0 to 1.0, 4.0 to 3.0, 16.0 to 9.0, 2.39 to 1.0)

/** One row of shapes. Tap one and the project takes it. */
@Composable
fun CanvasSheet(model: EditorModel) {
    Row(Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((w, h) in canvasPresets) {
            val canvas = Canvas(ratioW = w, ratioH = h)
            val on = abs(model.project.canvas.aspect - w / h) < 0.005
            Column(
                Modifier.weight(1f).heightIn(min = 74.dp)
                    .background(if (on) Theme.accent.copy(alpha = 0.1f) else Theme.panel2, RoundedCornerShape(12.dp))
                    .clickable { if (!on) model.setCanvas(canvas) }.padding(vertical = 10.dp),
                horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(7.dp),
            ) {
                Box(Modifier.size(30.dp), contentAlignment = Alignment.Center) {
                    val wide = w / h >= 1
                    Box(
                        (if (wide) Modifier.width(30.dp) else Modifier.height(30.dp)).aspectRatio((w / h).toFloat())
                            .background(if (on) Theme.accent.copy(alpha = 0.25f) else Color.Transparent, RoundedCornerShape(3.dp))
                            .border(2.dp, if (on) Theme.accent else Color.White.copy(alpha = 0.8f), RoundedCornerShape(3.dp)),
                    )
                }
                Text(canvas.label, color = if (on) Theme.accent else Color.White, fontSize = 13.sp, fontWeight = FontWeight.Black, maxLines = 1)
            }
        }
    }
}

// MARK: Background (BackgroundSheet)

/** The quick colors (iOS ColorControl's swatches): black first, it is the default. */
private val backgroundSwatches = listOf(
    listOf(0.0, 0.0, 0.0), listOf(1.0, 1.0, 1.0), listOf(0.894, 1.0, 0.353), listOf(1.0, 0.84, 0.0),
    listOf(1.0, 0.27, 0.23), listOf(0.04, 0.52, 1.0), listOf(1.0, 0.18, 0.57), listOf(0.5, 0.5, 0.5),
)

/** The empty space around and behind the clips: a few colors, or any color (hue, saturation, brightness). */
@Composable
fun BackgroundSheet(model: EditorModel) {
    val cur = model.project.background ?: listOf(0.0, 0.0, 0.0)
    Text(loc("Background"), color = Color.White, fontSize = 20.sp, fontWeight = FontWeight.Black)
    Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        for (c in backgroundSwatches) {
            val on = c.indices.all { abs(c[it] - cur[it]) < 0.01 }
            Box(
                Modifier.size(32.dp)
                    .background(Color(c[0].toFloat(), c[1].toFloat(), c[2].toFloat()), CircleShape)
                    .border(if (on) 3.dp else 1.dp, if (on) Theme.accent else Color.White.copy(alpha = 0.2f), CircleShape)
                    .clickable { model.setBackground(c) },
            )
        }
    }
    val hsv = remember(cur) {
        FloatArray(3).also {
            android.graphics.Color.RGBToHSV((cur[0] * 255).roundToInt(), (cur[1] * 255).roundToInt(), (cur[2] * 255).roundToInt(), it)
        }
    }
    var hue by remember(cur) { mutableStateOf(hsv[0].toDouble()) }
    var sat by remember(cur) { mutableStateOf(hsv[1].toDouble()) }
    var bri by remember(cur) { mutableStateOf(hsv[2].toDouble()) }
    fun commit() {
        val c = android.graphics.Color.HSVToColor(floatArrayOf(hue.toFloat(), sat.toFloat(), bri.toFloat()))
        model.setBackground(listOf(android.graphics.Color.red(c) / 255.0, android.graphics.Color.green(c) / 255.0, android.graphics.Color.blue(c) / 255.0))
    }
    Text(loc("Hue"), color = Theme.muted, fontWeight = FontWeight.Bold)
    BSlider(hue, 0.0..360.0, { hue = it }, { commit() })
    Text(loc("Saturation"), color = Theme.muted, fontWeight = FontWeight.Bold)
    BSlider(sat, 0.0..1.0, { sat = it }, { commit() })
    Text(loc("Brightness"), color = Theme.muted, fontWeight = FontWeight.Bold)
    BSlider(bri, 0.0..1.0, { bri = it }, { commit() })
    Text(loc("Shows wherever no clip covers the frame: borders, moved or smaller clips, and behind transitions."),
         color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
}

/** A picture or video in an upper track: Fill; hold for Fit and the same for every layer (iOS 1.4 layerMediaTools). */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
@Composable
fun LayerFillTool(model: EditorModel, act: ToolActions) {
    var menu by remember { mutableStateOf(false) }
    Box {
        Column(
            Modifier.width(66.dp).height(64.dp).combinedClickable(onClick = { act.pause(); model.fitOverlay(true, act.scrub) }, onLongClick = { menu = true }),
            horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center,
        ) {
            Icon(Icons.Filled.OpenInFull, null, tint = Color.White, modifier = Modifier.size(22.dp))
            Spacer(Modifier.height(6.dp))
            Text(loc("Fill"), color = Color.White, fontSize = 11.sp, fontWeight = FontWeight.SemiBold, textAlign = TextAlign.Center, maxLines = 2)
        }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false }) {
            DropdownMenuItem(text = { Text(loc("Fit")) }, onClick = { menu = false; act.pause(); model.fitOverlay(false, act.scrub) })
            DropdownMenuItem(text = { Text(loc("Fill all layers")) }, onClick = { menu = false; act.pause(); model.fitAllOverlays(true) })
            DropdownMenuItem(text = { Text(loc("Fit all layers")) }, onClick = { menu = false; act.pause(); model.fitAllOverlays(false) })
        }
    }
}
