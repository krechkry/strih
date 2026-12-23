// Ported from Bombocut/Editor/Sheets.swift TrackSheet + EditorModel runTracking / setFollow / setNoBorders /
// setRetainSize / removeTracking (iOS 1.4): Track on a clip. Pick the subject with a tap on the preview, BOMBOCUT
// follows it through the clip and the picture moves so it stays centered or where it was picked. iOS follows the
// subject with Apple's Vision tracker; Android follows the tapped patch with the same point tracker as Track on
// layers (points on the subject, followed frame to frame, with its size). Where it is lost it stops and the box is fixed
// there (iOS trackFix). Stored exactly like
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
import cz.krechler.bombocut.engine.Analyzer
import cz.krechler.bombocut.engine.TrackFix
import cz.krechler.bombocut.engine.TrackRun
import cz.krechler.bombocut.engine.trackRun
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipMap
import cz.krechler.bombocut.model.FollowMode
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.TrackSample
import cz.krechler.bombocut.model.Tracking
import java.util.UUID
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

/** The (fixed) box on the preview: follow that subject forward and backward from here, or, after a fix, on from here the
 *  way it was going (iOS runTracking). */
fun EditorModel.runClipTracking(fx: Double, fy: Double, rect: List<Double>? = null) {
    val id = trackPick ?: return
    trackPick = null
    val fix = TrackPick.fix?.takeIf { it.clipID == id }
    TrackPick.fix = null
    if (analysis != null || locked) return
    val (i, box) = canvasToSourceBox(fx, fy, rect) ?: return
    val c = project.clips[i]
    if (c.id != id) return
    val anchor = c.retime.source((currentTime - project.clipStarts[i]).coerceIn(0.0, c.duration))
    if (fix != null) { runTrackPasses(id, anchor, box, listOf(fix.forward), fix.settings, fix.pending, fresh = false); return }
    val old = c.tracking
    runTrackPasses(id, anchor, box, listOf(true, false),
                   TrackFix.Settings(old?.mode?.takeIf { it != FollowMode.off } ?: FollowMode.center, old?.smooth ?: 0.5, old?.noBorders), emptyList(), fresh = true)
}

/** What a pass found goes into the clip's tracking: `fresh` replaces it, else only over the stretch just tracked. */
fun mergedTrack(old: List<TrackSample>, found: List<TrackSample>, tracked: ClosedFloatingPointRange<Double>, fresh: Boolean): List<TrackSample> {
    val out = ArrayList<TrackSample>()
    // both ways start on the picked frame: one sample per time
    for (x in ((if (fresh) emptyList() else old.filter { it.t !in tracked }) + found).sortedBy { it.t }) if (out.isEmpty() || x.t - out.last().t > 1e-4) out += x
    return out
}

/**
 * Tracks from `anchor` each way in `forward` (true = towards the clip's end), stopping where the subject is lost; the
 * preview shows every followed frame. If it was lost, the editor goes to that frame to fix the box (`TrackPick.fix`), the
 * rest waits in `pending` (iOS runTrackPasses).
 */
private fun EditorModel.runTrackPasses(id: UUID, anchor: Double, box: List<Double>, forward: List<Boolean>, settings: TrackFix.Settings,
                                       pending: List<TrackFix.Lost>, fresh: Boolean) {
    val c = project.clips.firstOrNull { it.id == id } ?: return
    analysis = EditorModel.Analysis("Tracking", 0.0)
    analysisJob = editorScope.launch {
        var then: (() -> Unit)? = null
        try {
            val runs = ArrayList<Pair<Boolean, TrackRun>>()
            // ways not tried because it stopped at the first lost frame: they run after the fix
            val skipped = ArrayList<TrackFix.Lost>()
            var shown = 0L
            for ((k, fwd) in forward.withIndex()) {
                if (runs.any { it.second.lostAt != null }) { skipped += TrackFix.Lost(anchor, fwd, box); continue }
                val run = Analyzer.trackRun(Paths.mediaFile(c.mediaFile), anchor, if (fwd) c.outPoint else c.inPoint, box, live = { s ->
                    // a dozen times a second the preview goes to the frame being followed and shows its box
                    val now = android.os.SystemClock.uptimeMillis()
                    if (now - shown > 80) { shown = now; editorScope.launch { trackLive(id, s) } }
                }) { f -> editorScope.launch { analysis = analysis?.copy(progress = (k + f) / forward.size) } }
                runs += fwd to run
            }
            val j = project.clips.indexOfFirst { it.id == id }
            if (j < 0) return@launch
            val tracked = (if (runs.any { !it.first }) c.inPoint else anchor)..(if (runs.any { it.first }) c.outPoint else anchor)
            val all = mergedTrack(project.clips[j].tracking?.samples ?: emptyList(), runs.flatMap { it.second.samples }, tracked, fresh)
            if (all.size < 2 && runs.none { it.second.lostAt != null }) { note = loc("Could not follow the subject."); return@launch }
            val was = project.clips[j].tracking
            val tr = if (was != null && !fresh) was.copy(samples = all)
                     else Tracking(all, mode = settings.mode, smooth = settings.smooth, anchor = anchor, noBorders = settings.noBorders)
            mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[j] = it[j].copy(tracking = tr) }) }
            val lost = runs.mapNotNull { (fwd, r) -> r.lostAt?.let { TrackFix.Lost(it, fwd) } } + skipped + pending
            val first = lost.firstOrNull()
            then = when {
                first == null -> { { TrackPick.done++ } }
                // nothing to fix: the way not tracked yet, from where it was picked
                first.box != null -> { { runTrackPasses(id, first.t, first.box, listOf(first.forward), settings, lost.drop(1), fresh = false) } }
                else -> { { fixTracking(id, first, lost.drop(1), settings) } }
            }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "clip tracking failed", e)
            note = loc("Could not follow the subject.")
        } finally {
            analysis = null
            analysisJob = null
            TrackPick.live = null
        }
        then?.invoke()
    }
}

private fun EditorModel.trackLive(id: UUID, s: TrackSample) {
    if (analysis == null) return
    val i = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
    val c = project.clips[i]
    currentTime = (project.clipStarts[i] + c.retime.local(s.t)).coerceIn(0.0, duration)
    TrackPick.live = sourceBoxToCanvas(c, s)
}

/** A subject's box in the clip's source as it shows on the canvas (fractions from its top left). */
fun EditorModel.sourceBoxToCanvas(c: Clip, s: TrackSample): PickRect {
    val m = ClipMap.map(c, s.t, project.canvas.aspect)
    val pts = listOf(-0.5 to -0.5, 0.5 to -0.5, 0.5 to 0.5, -0.5 to 0.5).map { (x, y) -> ClipMap.apply(m, s.x + x * s.w, s.y + y * s.h) }
    return PickRect(pts.minOf { it.first } + 0.5, pts.minOf { it.second } + 0.5, pts.maxOf { it.first } + 0.5, pts.maxOf { it.second } + 0.5)
}

/** The tracker lost the subject at `lost`: the playhead goes there with the last good box to fix. */
private fun EditorModel.fixTracking(id: UUID, lost: TrackFix.Lost, rest: List<TrackFix.Lost>, settings: TrackFix.Settings) {
    val i = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
    val c = project.clips[i]
    if (selectedClipID != id) tapClip(id)
    currentTime = (project.clipStarts[i] + c.retime.local(lost.t)).coerceIn(project.clipStarts[i], project.clipStarts[i] + c.duration - 0.001)
    val last = c.tracking?.samples?.minByOrNull { kotlin.math.abs(it.t - lost.t) }
    TrackPick.again()
    TrackPick.fix = TrackFix(id, lost.forward, rest, settings)
    TrackPick.rect = last?.let { sourceBoxToCanvas(c, it) }?.inFrame()?.takeIf { it.w > 0.02 && it.h > 0.01 }
    trackPick = id
}

/** Fixing a lost subject: the box as it is now becomes this frame's position, then the playhead moves one frame (`by` -1 /
 *  +1); the box stays put for the next fix. */
fun EditorModel.stepFixFrame(by: Int) {
    val fix = TrackPick.fix ?: return
    val i = project.clips.indexOfFirst { it.id == fix.clipID }.takeIf { it >= 0 } ?: return
    val c = project.clips[i]
    val start = project.clipStarts[i]
    TrackPick.rect?.takeIf { TrackPick.ready }?.inFrame()?.let { r ->
        val b = canvasToSourceBox((r.l + r.r) / 2, (r.t + r.b) / 2, r.list)?.takeIf { it.first == i }?.second ?: return@let
        val t = c.retime.source((currentTime - start).coerceIn(0.0, c.duration))
        val s = TrackSample(t, b[0] + b[2] / 2, b[1] + b[3] / 2, b[2], b[3])
        val tr = c.tracking ?: return@let
        val n = tr.copy(samples = (tr.samples.filter { kotlin.math.abs(it.t - t) > 0.5 / 30 } + s).sortedBy { it.t })
        mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(tracking = n) }) }
    }
    currentTime = (currentTime + by / 30.0).coerceIn(start, start + c.duration - 0.001)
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
