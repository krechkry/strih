// Ported from Bombocut/Editor/Sheets.swift OverlayTrackSheet + EditorModel startPinPick / runPinTracking /
// setPinFollows / removePin (iOS 1.4): Track on a text, picture or video layer. Pick a spot in the clip under it (a tap
// on the preview, Android obdoba of iOS's tap or rough box), BOMBOCUT follows that patch through the footage
// (Analyzer.pin) and the layer sticks to it with its turn and size. Stored exactly like iOS (`overlay.pin`).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.model.ClipMap
import cz.krechler.bombocut.model.OverlayPin
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.PinSample
import cz.krechler.bombocut.model.shownPose
import kotlinx.coroutines.launch
import java.util.UUID

/** Track on the picked layer: the playhead goes onto it, then the next tap on the preview picks the spot. */
fun EditorModel.startPinPick(): Boolean {
    val o = selectedOverlay ?: return false
    if (currentTime < o.start || currentTime >= o.end) currentTime = minOf(o.start + 0.01, o.end - 0.01)
    val hit = project.clipIndex(currentTime) ?: return false
    if (project.clips[hit.first].still) return false
    pinPick = o.id
    return true
}

/** A spot of the canvas (0..1 from the top left) onto the upright source of the clip under the playhead, with a box
 *  around it about 15 % of the canvas high: [x, y, w, h] normalized, top-left origin. */
fun EditorModel.canvasToSourceBox(fx: Double, fy: Double, rect: List<Double>? = null): Pair<Int, List<Double>>? {
    val (i, start) = project.clipIndex(currentTime) ?: return null
    val c = project.clips[i]
    val local = (currentTime - start).coerceIn(0.0, c.duration)
    val A = project.canvas.aspect
    val inv = ClipMap.inverse(ClipMap.map(c, c.retime.source(local), A)) ?: return null
    val d = 0.075
    // a dragged box (left, top, right, bottom), or one around the tap
    val corners = rect?.takeIf { it[2] - it[0] > 0.02 && it[3] - it[1] > 0.02 }
        ?.let { r -> listOf(r[0] to r[1], r[2] to r[1], r[2] to r[3], r[0] to r[3]) }
        ?: listOf(-1.0 to -1.0, 1.0 to -1.0, 1.0 to 1.0, -1.0 to 1.0).map { (sx, sy) -> fx + sx * d / A to fy + sy * d }
    val pts = corners.map { (x, y) -> ClipMap.apply(inv, x - 0.5, y - 0.5) }
    val x0 = pts.minOf { it.first }.coerceIn(0.0, 1.0); val x1 = pts.maxOf { it.first }.coerceIn(0.0, 1.0)
    val y0 = pts.minOf { it.second }.coerceIn(0.0, 1.0); val y1 = pts.maxOf { it.second }.coerceIn(0.0, 1.0)
    if (x1 - x0 < 0.005 || y1 - y0 < 0.005) return null
    return i to listOf(x0, y0, x1 - x0, y1 - y0)
}

/** The tracked samples go onto the layer (iOS runPinTracking's end). Picked again: it stays where it showed on the
 *  new picked frame. One undo step. */
fun EditorModel.setPin(id: UUID, media: String, ref: Double, samples: List<PinSample>, box: List<Double>, pickTime: Double) {
    val o = project.overlays.firstOrNull { it.id == id } ?: return
    val keep = o.pin
    var pin = OverlayPin(media = media, ref = ref, samples = samples, box = listOf(box[2], box[3]))
    if (keep != null) pin = pin.copy(position = keep.position, rotation = keep.rotation, scale = keep.scale)
    val here = if (keep != null && o.keys.isEmpty()) project.shownPose(o, pickTime).first else null
    changeOverlay(id) { if (here != null) it.copy(transform = here, pin = pin) else it.copy(pin = pin) }
}

/** The tap on the preview while picking: follow that patch of the clip, and stick the layer to it. */
fun EditorModel.runPinTracking(fx: Double, fy: Double, rect: List<Double>? = null) {
    val oid = pinPick ?: return
    pinPick = null
    if (analysis != null || locked) return
    val o = project.overlays.firstOrNull { it.id == oid } ?: return
    val (i, box) = canvasToSourceBox(fx, fy, rect) ?: return
    val c = project.clips[i]
    val cs = project.clipStarts[i]
    val rt = c.retime
    val anchor = rt.source((currentTime - cs).coerceIn(0.0, c.duration))
    // the part of the clip the layer is over (a little more on both sides, for trims later)
    val from = rt.source(maxOf(0.0, maxOf(o.start, cs) - 0.5 - cs))
    val to = rt.source(minOf(c.duration, minOf(o.end, cs + c.duration) + 0.5 - cs))
    val t0 = minOf(from, to, anchor); val t1 = maxOf(from, to, anchor)
    val pickTime = currentTime
    analysis = EditorModel.Analysis("Tracking", 0.0)
    analysisJob = editorScope.launch {
        try {
            val samples = cz.krechler.bombocut.engine.Analyzer.pin(Paths.mediaFile(c.mediaFile), t0, t1, anchor, box) { f ->
                editorScope.launch { analysis = analysis?.copy(progress = f) }
            }
            setPin(oid, c.mediaFile, anchor, samples, box, pickTime)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "tracking failed", e)
            note = e.message ?: loc("Could not follow that point.")
        } finally {
            analysis = null
            analysisJob = null
        }
    }
}

fun EditorModel.setPinFollows(position: Boolean? = null, rotation: Boolean? = null, scale: Boolean? = null) {
    val o = selectedOverlay ?: return
    val pin = o.pin ?: return
    changeOverlay(o.id) { it.copy(pin = pin.copy(position = position ?: pin.position, rotation = rotation ?: pin.rotation, scale = scale ?: pin.scale)) }
}

fun EditorModel.removePin() {
    val o = selectedOverlay ?: return
    if (o.pin == null) return
    changeOverlay(o.id) { it.copy(pin = null) }
}

@Composable
fun OverlayTrackSheet(model: EditorModel, pick: () -> Unit) {
    Text(loc("Track"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp,
         modifier = Modifier.helperAnchor(HelperAnchor.panelTrackReady, on = model.selectedOverlay?.pin != null || model.analysis != null))
    val o = model.selectedOverlay ?: return
    val pin = o.pin
    @Composable fun chip(title: String, on: Boolean, action: () -> Unit) {
        Text(loc(title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
             modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50)).clickable(onClick = action)
                 .padding(horizontal = 14.dp, vertical = 9.dp))
    }
    if (pin != null) {
        Text(loc("Follow"), color = Theme.muted, fontWeight = FontWeight.Bold)
        Row(Modifier.helperAnchor(HelperAnchor.panelPinFollow), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            chip("Position", pin.position) { model.setPinFollows(position = !pin.position) }
            chip("Rotation", pin.rotation) { model.setPinFollows(rotation = !pin.rotation) }
            chip("Scale", pin.scale) { model.setPinFollows(scale = !pin.scale) }
        }
        Text(loc(if (o.isAdjustment) "Move, turn or size the area on the preview any time: it keeps following the point."
                 else "Move, turn or scale the overlay on the preview any time: it keeps sticking to the point."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
            chip("Pick again", false, pick)
            Text(loc("Remove"), color = Color(0xFFFF453A), fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { model.removePin() }
                     .padding(horizontal = 14.dp, vertical = 9.dp))
        }
    } else {
        Text(loc(if (o.isAdjustment) "Place the area where it should be (Area tool), then tap Select point and tap or roughly box the spot in the video it should follow. BOMBOCUT follows that spot through the clip, with its turn and size."
                 else "Place the overlay where it should sit, then tap Select point and tap or roughly box the spot in the video it should stick to. BOMBOCUT follows that spot through the clip, with its turn and size."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Text(loc("Select point"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 17.sp, textAlign = TextAlign.Center,
             modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).helperAnchor(HelperAnchor.panelPinSelect).background(Theme.accent, RoundedCornerShape(16.dp))
                 .clickable(onClick = pick).padding(vertical = 15.dp))
    }
}
