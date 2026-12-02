// Ported from Bombocut/Editor/EasingSheet.swift AutoZoomSheet + EditorModel setAutoZoom / selectAutoZoomFraming /
// editAutoZoomFraming (iOS 1.4): a slow push in or pull out over the whole clip, from a framing on its first frame
// to one on its last. iOS drags the lime frame on the preview; Android sets where the view is centered with two
// sliders (Android obdoba), the zoom with the same slider as iOS.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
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
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.AutoZoom
import cz.krechler.bombocut.model.EaseDir

val EditorModel.editedAutoZoom: AutoZoom?
    get() = selectedStack?.let { return it.autoZoom } ?: selectedIndex?.let { project.clips[it].autoZoom }

fun EditorModel.setAutoZoom(z: AutoZoom?) {
    if (selectedStack != null) { changeStack { it.copy(autoZoom = z) }; return }
    val i = selectedIndex ?: return
    if (project.clips[i].autoZoom == z) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(autoZoom = z) }) }
}

/** The framing being set (first frame's or last frame's), changed by `change`. One undo step. */
fun EditorModel.editAutoZoomFraming(end: Boolean, change: (AutoZoom.Framing) -> AutoZoom.Framing) {
    val z = editedAutoZoom ?: return
    setAutoZoom(if (end) z.copy(end = change(z.end)) else z.copy(start = change(z.start)))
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

/** Apply to all (iOS ApplyRow .autoZoom): the picked clip's AutoZoom on every video clip. */
fun EditorModel.applyAutoZoomAll() {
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

@Composable
fun AutoZoomSheet(model: EditorModel, seek: (Double) -> Unit) {
    if (model.selectedIndex == null && model.selectedStack == null) return
    val who = model.selectedStackID ?: model.selectedClipID
    val z = model.editedAutoZoom
    val end = model.autoZoomEditsEnd
    var live by remember(who) { mutableStateOf<Triple<Double, Double, Double>?>(null) }
    // Start and End: the playhead sits on that frame, so the preview shows the picture that framing is for
    fun pick(e: Boolean) {
        model.autoZoomEditsEnd = e
        model.selectedSpan?.let { (a, b) -> seek(if (e) maxOf(a, b - 1.0 / 30) else a + 0.001) }
    }
    LaunchedEffect(who) { pick(false) }
    // a tap on the dashed frame in the preview switches too: the playhead follows
    LaunchedEffect(end) { model.selectedSpan?.let { (a, b) -> seek(if (end) maxOf(a, b - 1.0 / 30) else a + 0.001) } }
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(loc("AutoZoom"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        if (z != null) Text("↺", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 18.sp,
                            modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { model.setAutoZoom(AutoZoom()) }
                                .padding(horizontal = 12.dp, vertical = 4.dp))
        Switch(z != null, { on -> model.setAutoZoom(if (on) z ?: AutoZoom() else null); if (on) pick(end) },
               colors = SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.Black))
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
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(loc("Zoom"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.padding(end = 4.dp))
        for ((title, e) in listOf("Start" to false, "End" to true)) {
            Text(loc(title), color = if (end == e) Color.Black else Color.White, fontWeight = FontWeight.Black, fontSize = 12.sp,
                 modifier = Modifier.background(if (end == e) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable { pick(e) }.padding(horizontal = 11.dp, vertical = 5.dp))
        }
        Text("${Math.round((live?.first ?: f.zoom) * 100)} %", color = Color.White, fontWeight = FontWeight.Bold,
             textAlign = TextAlign.End, modifier = Modifier.weight(1f))
    }
    val cur = live ?: Triple(f.zoom, f.x, f.y)
    fun commit() { live?.let { (zz, x, y) -> model.editAutoZoomFraming(end) { AutoZoom.Framing(zz, x, y) } }; live = null }
    BSlider(cur.first, 1.0..4.0, { live = cur.copy(first = it) }) { commit() }
    // where the view is centered (iOS: dragging the lime frame); only the part the zoom leaves room for
    val room = 0.5 * (1 - 1 / maxOf(cur.first, 1.0))
    if (room > 0.005) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Left / right"), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 13.sp, modifier = Modifier.weight(1f))
        }
        BSlider(cur.second.coerceIn(-room, room), -room..room, { live = cur.copy(second = it) }) { commit() }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Up / down"), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 13.sp, modifier = Modifier.weight(1f))
        }
        BSlider(cur.third.coerceIn(-room, room), -room..room, { live = cur.copy(third = it) }) { commit() }
    }
    EaseGrid(z.ease, z.easeDir ?: EaseDir.both) { e, d -> model.setAutoZoom(z.copy(ease = e, easeDir = if (d == EaseDir.both) null else d)) }
    Text(loc("It follows when you trim the clip or change its speed."), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    if (model.selectedStack == null) Row(horizontalArrangement = Arrangement.End, modifier = Modifier.fillMaxWidth()) {
        Text(loc("Apply to all"), color = Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { model.applyAutoZoomAll() }
                 .padding(horizontal = 14.dp, vertical = 8.dp))
    }
}
