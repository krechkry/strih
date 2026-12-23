// Ported from Bombocut/Editor/OverlaySheet.swift (blend tab "Composite", speed tab) and EditorModel.editOverlayOpacity /
// setSpeed(overlay) / setOverlayVolume (iOS 1.4): a layer's blend mode and opacity (keyframes follow, like the
// placement), and a video layer's speed and volume.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.Gain
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind

/** Opacity of the picked layer at the playhead: with keyframes it changes (or adds) the one here (iOS changePose). */
fun EditorModel.editOverlayOpacity(v: Double) {
    val id = selectedOverlayID ?: return
    val now = currentTime
    changeOverlay(id) { o -> o.changePose(now) { t, _ -> t to v.coerceIn(0.0, 1.0) } }
}

/** The same under a finger: the video shows it right away, `liveEnded` makes it one undo step. */
fun EditorModel.liveOverlayOpacity(v: Double) {
    val id = selectedOverlayID ?: return
    val now = currentTime
    editLive { p -> p.copy(overlays = p.overlays.map { if (it.id == id) it.changePose(now) { t, _ -> t to v.coerceIn(0.0, 1.0) } else it }) }
}

fun EditorModel.setOverlayBlend(b: BlendMode) {
    val id = selectedOverlayID ?: return
    changeOverlay(id) { it.copy(blend = b) }
}

fun EditorModel.setOverlayVolume(v: Double) {
    val id = selectedOverlayID ?: return
    changeOverlay(id) { it.copy(volume = v.coerceIn(0.0, Gain.max)) }
}

/** A video layer faster or slower (iOS EditorModel.setSpeed(&overlay)): the same footage, so its length changes. */
fun Overlay.withSpeed(v0: Double, timeline: Double): Overlay {
    val kind = kind as? OverlayKind.Video ?: return this
    val v = v0.coerceIn(0.1, 10.0)
    var o = this
    if (o.isCurved) {
        // a constant speed replaces the curve: the footage it plays now stays, at the new speed
        val full = o.sourceTime(o.end) - kind.inPoint
        o = o.copy(speedCurve = null, curveIn = null, curveSpan = null, speed = maxOf(full / maxOf(o.duration, 0.01), 0.05))
    }
    if (kotlin.math.abs(o.speed - v) <= 1e-6) return o
    val ratio = o.speed / v
    val len = maxOf(0.2, minOf(o.duration * ratio, o.maxDuration ?: Double.MAX_VALUE, maxOf(0.2, timeline - o.start)))
    return o.copy(speed = v, duration = len, keys = o.keys.map { it.copy(t = minOf(it.t * ratio, len)) })
}

fun EditorModel.setOverlaySpeed(v: Double) {
    val id = selectedOverlayID ?: return
    changeOverlay(id) { it.withSpeed(v, duration) }
}

@Composable
private fun Pill(label: String, on: Boolean, tap: () -> Unit) {
    Text(label, color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
         modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
             .clickable(onClick = tap).padding(horizontal = 14.dp, vertical = 8.dp))
}

/** Composite (iOS blend tab): the blend mode and the opacity. */
@Composable
fun CompositeSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    // an adjustment layer has no picture of its own to blend: only how much of its change shows
    if (!o.isAdjustment) {
        Text(loc("Blend"), color = Theme.muted, fontWeight = FontWeight.Bold)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (b in BlendMode.entries) Pill(loc(b.title), o.blend == b) { model.setOverlayBlend(b) }
        }
    }
    if (o.kind.isVideo && o.blend != BlendMode.normal)
        Text(loc("Video layers show as Normal on Android for now."), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    val op = (model.shown.overlays.firstOrNull { it.id == o.id } ?: o).pose(model.currentTime).second
    val full = { model.editOverlayOpacity(1.0) }
    Row {
        Text(loc("Opacity"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${Math.round(op * 100)} %", color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.doubleTapNumberReset(full))
    }
    androidx.compose.runtime.CompositionLocalProvider(LocalSliderKeyed provides model.anyKeyframeHere) {
        SliderReset(full) { BSlider(op, (if (o.isAdjustment) 0.0 else 0.05)..1.0, { model.liveOverlayOpacity(it) }, { model.liveEnded() }) }
    }
    if (o.isAdjustment) PanelNote("Changes everything under it: the clips and the layers in the rows below. Layers above it stay as they are.")
    // texts and pictures can go behind the subject of the clip under them (iOS OverlaySheet)
    if (!o.kind.isVideo && !o.isAdjustment)
        OnOffRow("Behind subject", "Needs a subject mask on the clip below (Mask tool)", o.behindSubject) { on ->
            model.changeOverlay(o.id) { it.copy(behindSubject = on) } }
    // the whole look (blend, opacity, behind subject, way in / out) on other layers (iOS ApplyRow .overlayStyle)
    if (!o.isAdjustment) LayerApplyRow(model, LayerApply.style)
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Pill(loc("Duplicate"), false) { model.duplicateOverlay(o.id) }
        Pill(loc("Delete"), false) { model.deleteOverlay(o.id) }
    }
}

/** A video layer's volume (iOS VolumeSheet for a layer), in dB like the clips. */
@Composable
fun LayerVolumeSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    var vol by remember(o.id, o.volume) { mutableStateOf(o.volume) }
    Text(loc("Volume"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(verticalAlignment = Alignment.CenterVertically) {
        Box(Modifier.weight(1f)) { BSlider(Gain.position(vol), 0.0..1.0, { vol = Gain.fromPosition(it) }, { model.setOverlayVolume(vol) }) }
        Text(Gain.label(vol), color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.padding(start = 12.dp).width(66.dp))
    }
}

/** The speeds the layer speed panel offers (iOS OverlaySheet.ticks). */
val layerSpeedTicks = listOf(0.25, 0.5, 1.0, 2.0, 4.0)

/** A video layer's speed (iOS speed tab): a log slider from 0.1x to 10x that snaps to the ticks, and the ticks. */
@Composable
fun LayerSpeedSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    var speed by remember(o.id) { mutableStateOf<Double?>(null) }
    val v = speed ?: o.speed
    val full = if (o.isCurved) o.sourceTime(o.end) - o.sourceTime(o.start) else o.duration * o.speed
    if (o.isCurved) Text(loc("Plays the speed curve of its clip. Pick a speed to replace it."), color = Theme.accent, fontWeight = FontWeight.Bold, fontSize = 12.sp)
    Row(verticalAlignment = Alignment.Bottom) {
        Text(Fmt.speed(v), color = Color.White, fontWeight = FontWeight.Black, fontSize = 40.sp, modifier = Modifier.doubleTapNumberReset { model.setOverlaySpeed(1.0) })
        Box(Modifier.weight(1f))
        Text("${Fmt.duration(o.duration)} → ${Fmt.duration(full / maxOf(v, 0.01))}", color = Theme.muted, fontWeight = FontWeight.Bold)
    }
    SliderReset({ speed = null; model.setOverlaySpeed(1.0) }) { BSlider(kotlin.math.log10(maxOf(v, 0.1)), -1.0..1.0, { x ->
        var s = Math.pow(10.0, x)
        for (t in layerSpeedTicks) if (kotlin.math.abs(kotlin.math.log10(t) - x) < 0.025) s = t
        speed = Math.round(s * 100) / 100.0
    }) { speed?.let { model.setOverlaySpeed(it) }; speed = null } }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (t in layerSpeedTicks) Pill(Fmt.speed(t), !o.isCurved && kotlin.math.abs(v - t) < 0.001) { speed = null; model.setOverlaySpeed(t) }
    }
    Text(loc("The video overlay plays faster or slower; its sound keeps its pitch."), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    LayerApplyRow(model, LayerApply.speed)
}
