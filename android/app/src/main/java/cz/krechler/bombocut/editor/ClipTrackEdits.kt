// Ported from Bombocut/Editor/Sheets.swift TrackSheet + EditorModel runTracking / setFollow / setNoBorders /
// setRetainSize / removeTracking (iOS 1.4): Track on a clip. Pick the subject with a tap on the preview, BOMBOCUT
// follows it through the clip and the picture moves so it stays centered or where it was picked. iOS follows the
// subject with Apple's Vision tracker; Android follows the tapped patch with the same point tracker as Track on
// layers (Analyzer.pin: points on the subject, followed frame to frame, with its turn and size). Stored exactly like
// iOS (`clip.tracking`), so a clip tracked on the iPhone moves the same on Android.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.horizontalScroll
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
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.model.ClipFollow
import cz.krechler.bombocut.model.FollowMode
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Tracking
import kotlinx.coroutines.launch

/** The picked clip's tracking. */
val EditorModel.editedTracking: Tracking?
    get() = selectedStack?.let { return it.tracking } ?: selectedIndex?.let { project.clips[it].tracking }

private fun EditorModel.changeTracking(change: (Tracking) -> Tracking?) {
    if (selectedStack != null) { changeStack { st -> st.tracking?.let { st.copy(tracking = change(it)) } ?: st }; return }
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val tr = c.tracking ?: return
    val n = change(tr)
    if (n == tr) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = c.copy(tracking = n) }) }
}

/** Track on the picked clip: the playhead goes onto it, then the next tap on the preview picks the subject. */
fun EditorModel.startTrackPick(): Boolean {
    if (selectedStack != null) return startStackTrackPick()
    val i = selectedIndex ?: return false
    // a photo clip too (iOS): its subject stays in the frame where it was picked
    playheadIntoSelected()
    trackPick = project.clips[i].id
    return true
}

/** The tap on the preview while picking: follow that subject through the whole clip. */
fun EditorModel.runClipTracking(fx: Double, fy: Double, rect: List<Double>? = null) {
    val id = trackPick ?: return
    trackPick = null
    if (analysis != null || locked) return
    val (i, box) = canvasToSourceBox(fx, fy, rect) ?: return
    val c = project.clips[i]
    if (c.id != id) return
    val anchor = c.retime.source((currentTime - project.clipStarts[i]).coerceIn(0.0, c.duration))
    val old = c.tracking
    analysis = EditorModel.Analysis("Tracking", 0.0)
    analysisJob = editorScope.launch {
        try {
            val pins = cz.krechler.bombocut.engine.Analyzer.pin(Paths.mediaFile(c.mediaFile), c.inPoint, c.outPoint, anchor, box) { f ->
                editorScope.launch { analysis = analysis?.copy(progress = f) }
            }
            val samples = ClipFollow.samples(pins, box[2], box[3]).sortedBy { it.t }
            if (samples.size < 2) { note = loc("Could not follow the subject."); return@launch }
            val j = project.clips.indexOfFirst { it.id == id }
            if (j < 0) return@launch
            val tr = Tracking(samples, mode = old?.mode?.takeIf { it != FollowMode.off } ?: FollowMode.center,
                              smooth = old?.smooth ?: 0.5, anchor = anchor, noBorders = old?.noBorders)
            mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[j] = it[j].copy(tracking = tr) }) }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "clip tracking failed", e)
            note = loc("Could not follow the subject.")
        } finally {
            analysis = null
            analysisJob = null
        }
    }
}

fun EditorModel.setFollow(m: FollowMode) = changeTracking { it.copy(mode = m) }
fun EditorModel.setNoBorders(on: Boolean) = changeTracking { it.copy(noBorders = on, retain = null) }
fun EditorModel.setTrackSmooth(v: Double) = changeTracking { it.copy(smooth = v.coerceIn(0.0, 1.0)) }
fun EditorModel.removeTracking() = changeTracking { null }

/** Retain size: the subject keeps the size it has on the frame under the playhead. */
fun EditorModel.setRetainSize() {
    stackLocal?.let { l -> changeTracking { it.copy(retain = l) }; return }
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val s = c.retime.source((currentTime - project.clipStarts[i]).coerceIn(0.0, c.duration))
    changeTracking { it.copy(retain = s) }
}

/** The playhead is on the frame whose subject size Retain size keeps. */
val EditorModel.onRetainFrame: Boolean
    get() {
        selectedStack?.let { st -> val r = st.tracking?.retain ?: return false; val l = stackLocal ?: return false
                                    return kotlin.math.abs(l - r) < 0.5 / 30 + 1e-3 }
        val i = selectedIndex ?: return false
        val c = project.clips[i]
        val r = c.tracking?.retain ?: return false
        val s = c.retime.source((currentTime - project.clipStarts[i]).coerceIn(0.0, c.duration))
        return kotlin.math.abs(s - r) < 0.5 / 30 + 1e-3
    }

@Composable
fun ClipTrackSheet(model: EditorModel, pick: () -> Unit) {
    val tr = model.editedTracking
    Row(Modifier.helperAnchor(HelperAnchor.panelTrackReady, on = tr != null || model.analysis != null), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(loc("Track subject"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        if (tr != null) {
            TrackPill("Pick again", false, onClick = pick)
            Text(loc("Remove"), color = Color(0xFFFF453A), fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { model.removeTracking() }
                     .padding(horizontal = 14.dp, vertical = 9.dp))
        }
    }
    if (tr == null) {
        Text(loc("Pick a subject (a rider, a face, a sign). BOMBOCUT tracks it through the clip and holds it in place, so the shake and the movement go into everything around it."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Text(loc("Select subject"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 17.sp, textAlign = TextAlign.Center,
             modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).background(Theme.accent, RoundedCornerShape(16.dp))
                 .clickable(onClick = pick).padding(vertical = 15.dp))
        return
    }
    Text(loc("Follow"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(Modifier.helperAnchor(HelperAnchor.panelTrackFollow).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (m in FollowMode.entries) TrackPill(m.title, tr.mode == m) { model.setFollow(m) }
    }
    if (tr.mode != FollowMode.off) {
        Text(loc("Edges"), color = Theme.muted, fontWeight = FontWeight.Bold)
        Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            TrackPill("Keep borders", tr.retain == null && tr.noBorders != true) { model.setNoBorders(false) }
            TrackPill("Fill, no borders", tr.retain == null && tr.noBorders == true) { model.setNoBorders(true) }
            val here = model.onRetainFrame
            TrackPill("Retain size", tr.retain != null && here, outlined = tr.retain != null && !here) { model.setRetainSize() }
        }
        if (tr.retain != null)
            Text(loc(if (model.onRetainFrame) "The subject keeps its size from this frame" else "Tap Retain size to keep the size from this frame instead"),
                 color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    }
    var live by remember(model.selectedStackID ?: model.selectedClipID) { mutableStateOf<Double?>(null) }
    Row {
        Text(loc("Smoothness"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${Math.round((live ?: tr.smooth) * 100)}", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(live ?: tr.smooth, 0.0..1.0, { live = it }) { live?.let { model.setTrackSmooth(it) }; live = null }
}

@Composable
private fun TrackPill(title: String, on: Boolean, outlined: Boolean = false, onClick: () -> Unit) {
    Text(loc(title), color = if (on) Color.Black else if (outlined) Theme.accent else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
         modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
             .then(if (outlined) Modifier.border(2.dp, Theme.accent, RoundedCornerShape(50)) else Modifier)
             .clickable(onClick = onClick).padding(horizontal = 12.dp, vertical = 9.dp))
}
