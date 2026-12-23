// The Crop panel (iOS CropSheet.swift cropTab): Rectangle, Ellipse or Curve, what the fingers do on the preview, and the
// soft edge. Its own tool; the mirror is in Transform. Reset starts the shape being edited over, the others stay.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Crop169
import androidx.compose.material.icons.filled.Draw
import androidx.compose.material.icons.filled.Gesture
import androidx.compose.material.icons.outlined.Circle
import androidx.compose.material.icons.outlined.Pentagon
import androidx.compose.material.icons.outlined.Polyline
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.CopyProp
import cz.krechler.bombocut.model.CropKind
import cz.krechler.bombocut.model.CropRect

/** The shape being edited starts over (the mirror stays, and so do the other shapes) (iOS reset). */
fun CropRect.startedOver(): CropRect = when (kind) {
    CropKind.rect -> CropRect(flipX = flipX, flipY = flipY)
    CropKind.ellipse -> copy(ellipse = null, feather = 0.0, invert = false)
    CropKind.curve -> copy(points = emptyList(), closed = false, feather = 0.0, invert = false)
}

@Composable
fun CropSheet(model: EditorModel, seek: (Double) -> Unit = {}, keyAdded: () -> Unit = {}) {
    if (model.selectedIndex == null && model.cropLayer == null && model.selectedStack == null) return
    val c = model.editedCrop(model.shown) ?: CropRect()
    PanelHeader(0) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Text(loc("Crop"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
            KeyBar(model, seek, keyAdded)
            RoundReset(loc("Reset this tab"), 38) { model.setCrop { it.startedOver() } }
        }
    }
    val gap = Arrangement.spacedBy(6.dp)
    Row(horizontalArrangement = gap) {
        fun kind(k: CropKind) = { if (c.kind != k) model.setCrop { it.copy(kind = k) } }
        TransformChip("Rectangle", c.kind == CropKind.rect, Modifier.weight(1f), Icons.Filled.Crop169, tap = kind(CropKind.rect))
        TransformChip("Ellipse", c.kind == CropKind.ellipse, Modifier.weight(1f), Icons.Outlined.Circle, tap = kind(CropKind.ellipse))
        TransformChip("Curve", c.kind == CropKind.curve, Modifier.weight(1f), Icons.Filled.Gesture, tap = kind(CropKind.curve))
    }
    when (c.kind) {
        CropKind.rect -> {
            PanelNote("Drag the lime edges on the preview, or inside the frame to move it.")
            CropSlider(model, "Softness", c.softness) { cr, v -> cr.copy(softness = v) }
            CropSlider(model, "Rounded corners", c.radius) { cr, v -> cr.copy(radius = v) }
        }
        CropKind.ellipse -> {
            PanelNote("Drag the ellipse to move it, its lime handles or two fingers to size it.")
            ShapeControls(model, c)
        }
        CropKind.curve -> {
            Row(horizontalArrangement = gap) {
                TransformChip("Draw", CurveTool.draws, Modifier.weight(1f), Icons.Filled.Draw) { CurveTool.draws = true }
                TransformChip("Points", !CurveTool.draws, Modifier.weight(1f), Icons.Outlined.Polyline) { CurveTool.draws = false }
            }
            PanelNote(CurveTool.hint(c))
            // the line between the points: Choppy straight with sharp corners, Smooth rounded
            Row(horizontalArrangement = gap) {
                TransformChip("Choppy", c.choppy, Modifier.weight(1f), Icons.Outlined.Pentagon) { model.setCrop { it.copy(choppy = true) } }
                TransformChip("Smooth", !c.choppy, Modifier.weight(1f), Icons.Filled.Gesture) { model.setCrop { it.copy(choppy = false) } }
            }
            ShapeControls(model, c)
        }
    }
    // Apply to: other clips, or other pictures and videos (a layer's crop), keyframes and all (iOS 1.4.1)
    if (model.selectedStack == null) { if (model.cropLayer != null) LayerApplyRow(model, LayerApply.crop) else if (model.selectedIndex != null) ApplyAllRow(model, ApplyKind.crop) }
    CrossCopyRow(model, CopyProp.crop)
}

@Composable
private fun ShapeControls(model: EditorModel, c: CropRect) {
    CropSlider(model, "Feather", c.feather) { cr, v -> cr.copy(feather = v) }
    OnOffRow("Invert", "Keep the outside instead.", c.invert) { v -> model.setCrop { it.copy(invert = v) } }
}

/** 0 to 100, on the picture while it moves; a double tap on it or its number goes back to 0. */
@Composable
private fun CropSlider(model: EditorModel, title: String, value: Double, set: (CropRect, Double) -> CropRect) {
    val reset = { model.setCrop { set(it, 0.0) } }
    Row {
        Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 15.sp, modifier = Modifier.weight(1f))
        Text("${Math.round(value * 100)}", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp, modifier = Modifier.doubleTapNumberReset(reset))
    }
    SliderReset(reset) { BSlider(value, 0.0..1.0, { v -> model.editLive { p -> model.cropChanged(p) { set(it, v) } } }) { model.liveEnded() } }
}
