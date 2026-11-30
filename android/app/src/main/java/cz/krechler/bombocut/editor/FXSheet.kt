// Ported from Bombocut/Editor/FXSheet.swift (iOS 1.4): Effects, one per clip (Camera Shake, Mosaic Blur, VHS
// Overlay), each starting with the settings it was last used with; Reset goes back to the factory ones. Android:
// a slider's change is set (one undo step) when the finger lifts, like Adjust; for clips and video layers.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Block
import androidx.compose.material.icons.filled.GridOn
import androidx.compose.material.icons.filled.Tv
import androidx.compose.material.icons.filled.Vibration
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.CameraShakeFX
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.MosaicFX
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ShakeStyle
import cz.krechler.bombocut.model.VHSFX
import cz.krechler.bombocut.model.VHSText

// MARK: Model actions

/** The selected video layer (video is video wherever it lies), else the selected clip; null: nothing takes an effect. */
private sealed class FXTarget {
    data class ClipAt(val i: Int) : FXTarget()
    data class Layer(val id: java.util.UUID) : FXTarget()
}

private val EditorModel.fxTarget: FXTarget?
    get() {
        val o = selectedOverlay
        if (o != null) return if (o.kind is OverlayKind.Video) FXTarget.Layer(o.id) else null
        return selectedIndex?.let { FXTarget.ClipAt(it) }
    }

/** Something that takes an effect is selected. */
val EditorModel.editsFX: Boolean get() = fxTarget != null

/** The selected clip's (or video layer's) effect. */
val EditorModel.selectedFX: ClipFX?
    get() = when (val t = fxTarget) {
        is FXTarget.ClipAt -> project.clips[t.i].fx
        is FXTarget.Layer -> project.overlays.firstOrNull { it.id == t.id }?.fx
        null -> null
    }

private fun EditorModel.putFX(fx: ClipFX?) {
    when (val t = fxTarget) {
        is FXTarget.ClipAt -> mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[t.i] = it[t.i].copy(fx = fx) }) }
        is FXTarget.Layer -> mutate { p: Project -> p.copy(overlays = p.overlays.map { if (it.id == t.id) it.copy(fx = fx) else it }) }
        null -> {}
    }
}

/** Puts an effect on the selected clip (null: none). One per clip: another one replaces it, with a short note. */
fun EditorModel.setFX(kind: FXKind?) {
    if (fxTarget == null) return
    val old = selectedFX
    if (old?.kind == kind) return
    layerUi.note = if (kind != null && old != null) loc("Only one effect per clip, replacing the previous one") else null
    putFX(kind?.let { ClipFX.remembered(it) })
}

/** A change (a slider let go, a tap): one undo step, remembered for next time. */
fun EditorModel.changeFX(change: (ClipFX) -> ClipFX) {
    val fx = selectedFX ?: return
    val n = change(fx)
    n.remember()
    if (n != fx) putFX(n)
}

/** The effect's factory settings (also what it starts with next time). */
fun EditorModel.resetFX() {
    val fx = selectedFX ?: return
    val fresh = ClipFX.factory(fx.kind)
    fresh.remember()
    if (fresh != fx) putFX(fresh)
}

// MARK: Panel

fun FXKind.icon(): ImageVector = when (this) {
    FXKind.cameraShake -> Icons.Filled.Vibration
    FXKind.mosaic -> Icons.Filled.GridOn
    FXKind.vhs -> Icons.Filled.Tv
}

/** Effects: pick one for the clip (or none), then its settings. */
@Composable
fun FXSheet(model: EditorModel) {
    PanelTitle("Effects")
    if (!model.editsFX) return
    val fx = model.selectedFX
    val tiles: List<Pair<FXKind?, String>> = listOf(null to "None") + FXKind.entries.map { it to it.title }
    tiles.chunked(3).forEach { row ->
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for ((k, title) in row) {
                val on = fx?.kind == k
                Column(Modifier.weight(1f).heightIn(min = 64.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(14.dp))
                           .clickable { model.setFX(k) },
                       horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.Center) {
                    Icon(k?.icon() ?: Icons.Filled.Block, null, tint = if (on) Color.Black else Color.White, modifier = Modifier.size(20.dp))
                    Spacer(Modifier.height(6.dp))
                    Text(loc(title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp,
                         maxLines = 1, textAlign = TextAlign.Center)
                }
            }
            // a short last row keeps the grid's columns
            repeat(3 - row.size) { Spacer(Modifier.weight(1f)) }
        }
    }
    model.layerUi.note?.let { Text(it, color = Theme.accent, fontWeight = FontWeight.SemiBold, fontSize = 13.sp) }
    if (fx != null) {
        when (fx.kind) {
            FXKind.cameraShake -> ShakeControls(model, fx.shakeSettings)
            FXKind.mosaic -> MosaicControls(model, fx.mosaicSettings)
            FXKind.vhs -> VHSControls(model, fx.vhsSettings)
        }
        WideButton("Reset") { model.resetFX() }
    }
    Text(loc("One effect per clip. It starts with the settings you used last."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}

@Composable
private fun Choices(titles: List<String>, current: Int, pick: (Int) -> Unit) {
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        titles.forEachIndexed { k, t -> Pill(loc(t), k == current, Modifier.weight(1f)) { pick(k) } }
    }
}

@Composable
private fun ShakeControls(model: EditorModel, s: CameraShakeFX) {
    fun set(n: CameraShakeFX) = model.changeFX { it.copy(shake = n) }
    Choices(ShakeStyle.entries.map { it.title }, s.style.ordinal) { set(s.copy(style = ShakeStyle.entries[it])) }
    CutSlider("Intensity", s.intensity) { set(s.copy(intensity = it)) }
    CutSlider("Speed", s.frequency) { set(s.copy(frequency = it)) }
    CutSlider("Rotation", s.rotation) { set(s.copy(rotation = it)) }
    CutSlider("Motion blur", s.shutter, 0.0..360.0, degrees = true) { set(s.copy(shutter = Math.round(it).toDouble())) }
    OnOffRow("Hide edges", "Zooms in just enough that the frame's edges never show", s.autoZoom) { set(s.copy(autoZoom = it)) }
    WideButton("Shuffle") { set(s.copy(seed = s.seed + 1)) }
}

@Composable
private fun MosaicControls(model: EditorModel, m: MosaicFX) {
    CutSlider("Block size", m.blockSize) { v -> model.changeFX { it.copy(mosaic = m.copy(blockSize = v)) } }
}

@Composable
private fun VHSControls(model: EditorModel, v: VHSFX) {
    fun set(n: VHSFX) = model.changeFX { it.copy(vhs = n) }
    CutSlider("Intensity", v.intensity) { set(v.copy(intensity = it)) }
    CutSlider("Scanlines", v.scanlines) { set(v.copy(scanlines = it)) }
    CutSlider("Noise", v.noise) { set(v.copy(noise = it)) }
    CutSlider("Jitter", v.jitter) { set(v.copy(jitter = it)) }
    CutSlider("Color bleed", v.bleed) { set(v.copy(bleed = it)) }
    OnOffRow("Tracking band", "The noisy, torn strip near the bottom of the picture", v.tracking) { set(v.copy(tracking = it)) }
    if (v.tracking) CutSlider("Tracking", v.trackingAmount) { set(v.copy(trackingAmount = it)) }
    Text(loc("Screen text"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Choices(VHSText.entries.map { it.title }, v.text.ordinal) { set(v.copy(text = VHSText.entries[it])) }
    OnOffRow("Date stamp", "Today's date in the corner, like a camcorder", v.date) { set(v.copy(date = it)) }
}
