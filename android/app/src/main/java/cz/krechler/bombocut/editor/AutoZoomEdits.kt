// Ported from Bombocut/Editor/EasingSheet.swift AutoZoomSheet + EditorModel setAutoZoom / selectAutoZoomFraming /
// editAutoZoomFraming (iOS 1.4): a slow push in or pull out over the whole clip, from a framing on its first frame
// to one on its last. The lime frame on the preview says what a framing shows (AutoZoomFrames in PreviewTools.kt); a
// clip, a Stack or a layer (iOS 1.5 26).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material3.Icon
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.EaseDir
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.Project

/** The picked layer, when AutoZoom works on it: a picture, video, GIF or text, not an adjustment layer (iOS 1.5 26). */
val EditorModel.autoZoomLayer: Overlay? get() = selectedOverlay?.let { o -> shown.overlays.firstOrNull { it.id == o.id } }?.takeIf { !it.isAdjustment }

/** The AutoZoom panel has something to work on. */
val EditorModel.editsAutoZoom: Boolean get() = selectedStack != null || selectedIndex != null || autoZoomLayer != null

val EditorModel.editedAutoZoom: AutoZoom?
    get() {
        val p = shown
        autoZoomLayer?.let { return it.autoZoom }
        selectedStackID?.let { id -> return p.stacks.firstOrNull { it.id == id }?.autoZoom }
        return selectedIndex?.let { p.clips.getOrNull(it)?.autoZoom }
    }

/** The time AutoZoom runs over: the picked layer's, Stack's or clip's. */
val EditorModel.autoZoomSpan: Pair<Double, Double>? get() = autoZoomLayer?.let { it.start to it.end } ?: selectedSpan

/** `p` with this AutoZoom on what is picked. */
private fun EditorModel.withAutoZoom(p: Project, z: AutoZoom?): Project {
    if (selectedOverlayID != null) {
        val id = autoZoomLayer?.id ?: return p
        return p.copy(overlays = p.overlays.map { if (it.id == id) it.copy(autoZoom = z) else it })
    }
    selectedStackID?.let { id -> return p.copy(stacks = p.stacks.map { if (it.id == id) it.copy(autoZoom = z) else it }) }
    val id = selectedClipID ?: return p
    return p.copy(clips = p.clips.map { if (it.id == id) it.copy(autoZoom = z) else it })
}

fun EditorModel.setAutoZoom(z: AutoZoom?) {
    val n = withAutoZoom(project, z)
    if (n != project) mutate { n }
}

/** The framing being set (first frame's or last frame's), changed by `change`. One undo step. */
fun EditorModel.editAutoZoomFraming(end: Boolean, change: (AutoZoom.Framing) -> AutoZoom.Framing) {
    editAutoZoomLive(end, change); liveEnded()
}

/** The same while a finger or a slider moves; `liveEnded` makes it one undo step. */
fun EditorModel.editAutoZoomLive(end: Boolean, change: (AutoZoom.Framing) -> AutoZoom.Framing) {
    val z = editedAutoZoom ?: return
    editLive { withAutoZoom(it, if (end) z.copy(end = change(z.end)) else z.copy(start = change(z.start))) }
}

/** Zoom in: the last frame is the closer one. Picking the other way swaps the two framings (iOS setDirection). */
fun EditorModel.setAutoZoomDirection(zoomIn: Boolean) {
    val z = editedAutoZoom ?: return
    if ((z.end.zoom >= z.start.zoom) == zoomIn) return
    var n = z.copy(start = z.end, end = z.start)
    if (kotlin.math.abs(n.end.zoom - n.start.zoom) < 0.01) {
        n = if (zoomIn) n.copy(end = n.end.copy(zoom = minOf(4.0, n.start.zoom * 1.2)))
            else n.copy(start = n.start.copy(zoom = minOf(4.0, n.end.zoom * 1.2)))
    }
    setAutoZoom(n)
}

/** Apply to all (iOS ApplyRow .autoZoom): the picked clip's AutoZoom on every video clip, a layer's on every layer that takes it. */
fun EditorModel.applyAutoZoomAll() {
    if (selectedOverlay != null) { applyLayerAll(LayerApply.autoZoom); return }
    if (selectedStack != null) return
    val i = selectedIndex ?: return
    val z = project.clips[i].autoZoom
    if (project.clips.all { it.autoZoom == z }) return
    mutate { p -> p.copy(clips = p.clips.map { it.copy(autoZoom = z) }) }
}

/** The span of the picked clip on the timeline (iOS selectedSpan). */
val EditorModel.selectedSpan: Pair<Double, Double>?
    get() {
        selectedStack?.let { return project.stackTime(it) }
        val i = selectedIndex ?: return null
        val s = project.clipStarts[i]
        return s to s + project.clips[i].duration
    }

/** What Play goes round in while `sheet` is open (iOS loopSpan): the transition on a cut with a little before and after,
 *  the layer whose AutoZoom is set up, else the picked clip or Stack. */
fun EditorModel.loopSpan(sheet: String?): Pair<Double, Double>? {
    if (sheet == "transition" && transitionEdge == null) transitionCutForSelection?.let { k ->
        val sh = project.cutShape(k + 1)
        val from = project.clipStarts[k + 1] - sh.head; val len = sh.head + sh.shrink + sh.tail
        return maxOf(0.0, from - 0.4) to minOf(duration, from + len + 0.4)
    }
    return if (sheet == "autozoom") autoZoomSpan else selectedSpan
}

/** The AutoZoom panel (iOS AutoZoomSheet). `play`: the clip, Stack or layer round and round; paused, the framings show. */
@Composable
fun AutoZoomSheet(model: EditorModel, seek: (Double) -> Unit, playing: Boolean = false, play: () -> Unit = {}) {
    if (!model.editsAutoZoom) return
    val who = model.selectedOverlayID ?: model.selectedStackID ?: model.selectedClipID
    val z = model.editedAutoZoom
    val end = model.autoZoomEditsEnd
    // Start and End: the playhead sits on that frame, so the preview shows the picture that framing is for
    fun pick(e: Boolean) {
        model.autoZoomEditsEnd = e
        model.autoZoomSpan?.let { (a, b) -> seek(if (e) maxOf(a, b - 1.0 / 30) else a + 0.001) }
    }
    LaunchedEffect(who) { pick(false) }
    // a tap on the other framing's label in the preview switches too: the playhead follows
    LaunchedEffect(end) { model.autoZoomSpan?.let { (a, b) -> seek(if (end) maxOf(a, b - 1.0 / 30) else a + 0.001) } }
    PanelHeader(0) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            Text(loc("AutoZoom"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
            if (z != null) {
                Box(Modifier.size(36.dp).background(Theme.panel2, CircleShape).clickable { model.setAutoZoom(AutoZoom()) }, contentAlignment = Alignment.Center) {
                    Icon(Icons.Filled.RestartAlt, loc("Reset"), tint = Color.White.copy(alpha = 0.8f), modifier = Modifier.size(20.dp))
                }
                Box(Modifier.size(36.dp).background(Theme.accent, CircleShape).clickable(onClick = play), contentAlignment = Alignment.Center) {
                    Icon(if (playing) Icons.Filled.Pause else Icons.Filled.PlayArrow, loc("Play"), tint = Color.Black, modifier = Modifier.size(22.dp))
                }
            }
            Switch(z != null, { on -> model.setAutoZoom(if (on) z ?: AutoZoom() else null); if (on) pick(end) },
                   colors = SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.Black))
        }
    }
    if (z == null) {
        Text(loc("A slow push in or pull out over the whole clip, like a camera move. Switch it on to set it up."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        return
    }
    val f = if (end) z.end else z.start
    val zoomsIn = z.end.zoom >= z.start.zoom
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((title, zin) in listOf("Zoom in" to true, "Zoom out" to false)) {
            val on = zoomsIn == zin
            Text(loc(title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, maxLines = 1,
                 modifier = Modifier.weight(1f).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable { model.setAutoZoomDirection(zin) }.padding(vertical = 9.dp))
        }
    }
    val reset = { model.editAutoZoomFraming(end) { AutoZoom.Framing() } }
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(loc("Zoom"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.padding(end = 4.dp))
            for ((title, e) in listOf("Start" to false, "End" to true)) {
                Text(loc(title), color = if (end == e) Color.Black else Color.White, fontWeight = FontWeight.Black, fontSize = 12.sp,
                     modifier = Modifier.background(if (end == e) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                         .clickable { pick(e) }.padding(horizontal = 11.dp, vertical = 5.dp))
            }
            Spacer(Modifier.weight(1f))
            Text("${Math.round(f.zoom * 100)} %", color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.doubleTapNumberReset(reset))
        }
        SliderReset(reset) { BSlider(f.zoom, 1.0..4.0, { v -> model.editAutoZoomLive(end) { it.copy(zoom = v) } }) { model.liveEnded() } }
    }
    EaseGrid(z.ease, z.easeDir ?: EaseDir.both) { e, d -> model.setAutoZoom(z.copy(ease = e, easeDir = if (d == EaseDir.both) null else d)) }
    Text(loc("Start and End: the preview shows that frame. Drag the lime frame to choose what it shows, its corner to choose how close; it snaps to the edges and the middle. It follows when you trim the clip or change its speed."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    if (model.selectedOverlay != null) LayerApplyRow(model, LayerApply.autoZoom) else ApplyAllRow(model, ApplyKind.autoZoom)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.autoZoom)
}
