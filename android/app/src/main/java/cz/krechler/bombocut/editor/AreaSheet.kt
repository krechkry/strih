// Ported from Bombocut/Editor/AdjustAreaSheet.swift and Preview.swift areaFrame (iOS 1.5.2 28): Area on an adjustment
// layer. Its Adjust, Filters and Effects show only in a rectangle or an ellipse drawn on the preview (moved, sized and
// turned there, with keyframes and Track like a layer's placement), or on the people / the main subject found in the
// frame under it. The model: AdjustArea.kt, the drawing: StageLayers.kt.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.CenterFocusWeak
import androidx.compose.material.icons.filled.Portrait
import androidx.compose.material.icons.filled.Rectangle
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.graphics.vector.PathBuilder
import androidx.compose.ui.graphics.vector.path
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.AdjustArea
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.PinPath
import cz.krechler.bombocut.model.corners
import cz.krechler.bombocut.model.hasDrawnArea
import cz.krechler.bombocut.model.startDrawnArea
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.sin

/** The selected adjustment layer (null: something else is selected). */
val EditorModel.selectedAdjustment: Overlay? get() = selectedOverlay?.takeIf { it.isAdjustment }

/** Whole frame (null), a drawn rectangle / ellipse, people or the main subject. One undo step. A first drawn area starts
 *  as a box half the canvas big in the middle. */
fun EditorModel.setAreaShape(shape: AdjustArea.Shape?) {
    val o = selectedAdjustment ?: return
    changeOverlay(o.id) {
        if (shape == null) it.copy(area = null)
        else it.copy(area = (it.area ?: AdjustArea()).copy(shape = shape)).let { n -> if (shape.drawn) n.startDrawnArea() else n }
    }
}

/** The area's settings: one undo step, or a change under the finger inside `tryLive`. */
fun EditorModel.changeArea(change: (AdjustArea) -> AdjustArea) {
    val o = selectedAdjustment ?: return
    changeOverlay(o.id) { it.copy(area = change(it.area ?: return@changeOverlay it)) }
}

/** The area dragged on the preview to `shown` (where it should show at the playhead): its own placement is that minus
 *  what Track adds; the keyframe at the playhead takes it when it has keyframes (a new one if none is there). */
fun EditorModel.moveArea(shown: ClipTransform) {
    val o = selectedAdjustment?.takeIf { it.hasDrawnArea } ?: return
    val now = currentTime; val aspect = project.canvas.aspect
    val own = (if (o.pin == null) null else PinPath.cached(o, project, aspect))?.remove(shown, now, aspect) ?: shown
    changeOverlay(o.id) { it.changePose(now) { _, opacity -> own to opacity } }
}

/** Back to a box half the canvas big in the middle, upright (at the playhead's keyframe when it has keyframes). */
fun EditorModel.resetAreaPlace() {
    val o = selectedAdjustment?.takeIf { it.hasDrawnArea } ?: return
    changeOverlay(o.id) { it.changePose(currentTime) { _, opacity -> ClipTransform(scale = AdjustArea.startScale) to opacity } }
}

// MARK: Dragging

object AreaDrag {
    /** The smallest side a corner makes, in canvas points. */
    const val least = 12.0

    /** `g` with its corner `k` (0...3 from the top left, clockwise) under the finger at x, y on a canvas w x h: the
     *  opposite corner stays where it was, the area keeps its turn. */
    fun corner(g: ClipTransform, k: Int, x: Double, y: Double, w: Double, h: Double): ClipTransform {
        val (ox, oy) = g.corners(w, h, w, h)[(k + 2) % 4]
        val dx = x - ox; val dy = y - oy
        val c = cos(-g.rotation); val s = sin(-g.rotation)
        val z = maxOf(abs(g.scale), 0.01)
        return g.copy(stretchX = maxOf(abs(dx * c - dy * s), least) / (w * z), stretchY = maxOf(abs(dx * s + dy * c), least) / (h * z),
                      x = (ox + dx / 2 - w / 2) / w, y = (oy + dy / 2 - h / 2) / h)
    }

    /** All of it moved by dx, dy. */
    fun moved(g: ClipTransform, dx: Double, dy: Double, w: Double, h: Double): ClipTransform = g.copy(x = g.x + dx / w, y = g.y + dy / h)
}

/** The drawn area on the preview while the Area panel is open (iOS areaFrame): drag inside to move it, a corner to size
 *  it (the opposite corner stays). Where it shows at the playhead (keyframes, Track). */
@Composable
fun AreaEditor(model: EditorModel) {
    val p = model.shown
    val o = p.overlays.firstOrNull { it.id == model.selectedOverlayID }?.takeIf { it.hasDrawnArea && it.showsAt(model.currentTime) } ?: return
    val t = p.pinnedTransform(o, model.currentTime)
    val now by rememberUpdatedState(t)
    val ellipse = o.area?.shape == AdjustArea.Shape.ellipse
    /** The corner held (null: all of it) and the area as it was. */
    class Grab(val corner: Int?, val was: ClipTransform)
    Canvas(Modifier.fillMaxSize().pointerInput(Unit) {
        val w = size.width.toDouble(); val h = size.height.toDouble()
        var last: ClipTransform? = null
        holdAndDrag(grab = { at ->
            val cs = now.corners(w, h, w, h).map { Offset(it.first.toFloat(), it.second.toFloat()) }
            val k = FrameTools.corner(cs, at, 23.dp.toPx())
            if (k != null || FrameTools.holds(cs, at)) Grab(k, now) else null
        }, drag = { g, from, to ->
            val n = if (g.corner == null) AreaDrag.moved(g.was, (to.x - from.x).toDouble(), (to.y - from.y).toDouble(), w, h)
                    else AreaDrag.corner(g.was, g.corner, to.x.toDouble(), to.y.toDouble(), w, h)
            last = n
            model.tryLive { model.moveArea(n) }
        }, done = { model.tryEnded(); last?.let { model.moveArea(it) }; last = null })
    }) {
        val w = size.width.toDouble(); val h = size.height.toDouble()
        val box = t.corners(w, h, w, h).map { Offset(it.first.toFloat(), it.second.toFloat()) }
        val ring = if (!ellipse) null else Place.onCanvas(t, w, h, w, h).let { m ->
            (0 until 64).map { k -> val a = k * PI / 32; m.apply(Pt(cos(a) * w / 2, sin(a) * h / 2)).let { Offset(it.x.toFloat(), it.y.toFloat()) } }
        }
        toolFrame(box, ring, Theme.accent)
    }
}

// MARK: Panel

/** The Area panel of an adjustment layer. */
@Composable
fun AreaSheet(model: EditorModel) {
    Text(loc("Area"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp)
    val o = model.selectedAdjustment ?: return
    val a = o.area
    val all = listOf<AdjustArea.Shape?>(null) + AdjustArea.Shape.entries
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (row in all.chunked(3)) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (s in row) {
                val on = s == a?.shape; val ink = if (on) Color.Black else Color.White
                Column(Modifier.weight(1f).height(58.dp).clip(RoundedCornerShape(14.dp)).background(if (on) Theme.accent else Theme.panel2)
                           .clickable { model.setAreaShape(s) }.semantics { selected = on }.padding(horizontal = 4.dp),
                       horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterVertically)) {
                    Icon(s?.icon ?: Icons.Filled.Rectangle, null, tint = ink, modifier = Modifier.size(20.dp))
                    FitText(loc(s?.title ?: "Whole frame"), ink, 12.sp, FontWeight.Bold)
                }
            }
            repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
        }
    }
    if (a == null) {
        FXNote("Whole frame: the layer changes everything under it. Pick a shape to change only a part of the picture.")
        return
    }
    FXNote(when {
        a.shape.drawn -> "Drag the area on the picture to move it, a corner to size it. Without this panel open, two fingers also turn it."
        a.shape == AdjustArea.Shape.people -> "Finds the people in the picture under the layer, frame by frame."
        else -> "Finds the main subject in the picture under the layer, frame by frame."
    })
    SliderReset({ model.changeArea { it.copy(feather = AdjustArea().feather) } }) {
        FXSlider("Soft edge", a.feather) { v -> model.changeArea { it.copy(feather = v) } }
    }
    OnOffRow("Invert area", "Changes everything except the area", a.invert) { on -> model.changeArea { it.copy(invert = on) } }
    if (a.shape.drawn) {
        PanelNote("Keyframes: the diamond above the timeline keeps the area's place, size and the opacity at the playhead. Track makes the area follow a point of the video under it.")
        FXButton("Center the area", Icons.Filled.RestartAlt) { model.resetAreaPlace() }
    }
}

// MARK: Icons

/** The shape's icon, also on the tool (iOS rectangle.dashed, circle.dashed, person.crop.rectangle, viewfinder). */
val AdjustArea.Shape.icon: ImageVector
    get() = when (this) {
        AdjustArea.Shape.rect -> dashedRectangle
        AdjustArea.Shape.ellipse -> dashedCircle
        AdjustArea.Shape.people -> Icons.Filled.Portrait
        AdjustArea.Shape.subject -> Icons.Filled.CenterFocusWeak
    }

private fun dashed(name: String, lines: PathBuilder.() -> Unit): ImageVector = ImageVector.Builder(name, 24.dp, 24.dp, 24f, 24f)
    .path(stroke = SolidColor(Color.White), strokeLineWidth = 2f, strokeLineCap = StrokeCap.Round, pathBuilder = lines).build()

private val dashedRectangle: ImageVector by lazy {
    dashed("DashedRectangle") {
        // the corners, then a dash in the middle of each side
        moveTo(3f, 9f); verticalLineTo(7f); arcToRelative(2f, 2f, 0f, false, true, 2f, -2f); horizontalLineTo(7f)
        moveTo(17f, 5f); horizontalLineTo(19f); arcToRelative(2f, 2f, 0f, false, true, 2f, 2f); verticalLineTo(9f)
        moveTo(21f, 15f); verticalLineTo(17f); arcToRelative(2f, 2f, 0f, false, true, -2f, 2f); horizontalLineTo(17f)
        moveTo(7f, 19f); horizontalLineTo(5f); arcToRelative(2f, 2f, 0f, false, true, -2f, -2f); verticalLineTo(15f)
        moveTo(11f, 5f); horizontalLineTo(13f)
        moveTo(11f, 19f); horizontalLineTo(13f)
    }
}

private val dashedCircle: ImageVector by lazy {
    dashed("DashedCircle") {
        for (k in 0 until 8) {
            val a = k * PI / 4; val b = a + PI / 8
            moveTo((12 + 9 * cos(a)).toFloat(), (12 + 9 * sin(a)).toFloat())
            arcTo(9f, 9f, 0f, false, true, (12 + 9 * cos(b)).toFloat(), (12 + 9 * sin(b)).toFloat())
        }
    }
}
