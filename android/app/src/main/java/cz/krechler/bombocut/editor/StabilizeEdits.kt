// Ported from Bombocut/Editor/Sheets.swift StabilizeSheet + EditorModel analyzeStabilization / removeStabilization /
// editStabilization (iOS 1.4): measure the camera shake of the picked clip, then smooth it (Smooth with a strength,
// or Locked like a tripod) with a zoom limit. The path is stored on the clip exactly like iOS (`stabilization.path`).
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
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.PathSample
import cz.krechler.bombocut.model.StabMode
import cz.krechler.bombocut.model.Stabilization
import kotlinx.coroutines.launch

/** The picked clip's stabilization (the panel edits it). */
val EditorModel.editedStabilization: Stabilization?
    get() = selectedStack?.let { return it.stabilization } ?: selectedIndex?.let { project.clips[it].stabilization }

/** Frame width / height of what is stabilized (the canvas for a Stack, iOS editedAspect). */
val EditorModel.editedAspect: Double
    get() = if (selectedStack != null) project.canvas.aspect else selectedIndex?.let { project.clips[it].aspect } ?: (16.0 / 9)

/** A measured path goes onto the clip (the strength it had stays). One undo step. */
fun EditorModel.setStabilizationPath(id: java.util.UUID, path: List<PathSample>) {
    val j = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return
    val old = project.clips[j].stabilization
    val st = Stabilization(strength = old?.strength ?: 0.6, path = path, mode = old?.mode ?: StabMode.smooth, maxZoom = old?.maxZoom ?: 0.15)
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[j] = it[j].copy(stabilization = st) }) }
}

fun EditorModel.editStabilization(change: (Stabilization) -> Stabilization) {
    if (selectedStack != null) { changeStack { st -> st.stabilization?.let { st.copy(stabilization = change(it)) } ?: st }; return }
    val i = selectedIndex ?: return
    val st = project.clips[i].stabilization ?: return
    val n = change(st)
    if (n == st) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(stabilization = n) }) }
}

fun EditorModel.removeStabilization() {
    if (selectedStack != null) { changeStack { it.copy(stabilization = null) }; return }
    val i = selectedIndex ?: return
    if (project.clips[i].stabilization == null) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(stabilization = null) }) }
}

/** Measures the shake of the picked clip's used part (iOS analyzeStabilization); the editor stays usable. */
fun EditorModel.analyzeStabilization() {
    if (selectedStack != null) { analyzeStackStabilization(); return }
    val i = selectedIndex ?: return
    if (analysis != null || locked) return
    val c = project.clips[i]
    if (c.still) return
    analysis = EditorModel.Analysis("Analyzing shake", 0.0)
    analysisJob = editorScope.launch {
        try {
            val path = cz.krechler.bombocut.engine.Analyzer.cameraPath(Paths.mediaFile(c.mediaFile), c.inPoint, c.outPoint) { f ->
                editorScope.launch { analysis = analysis?.copy(progress = f) }
            }
            setStabilizationPath(c.id, path)
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "stabilization failed", e)
            note = e.message ?: loc("Could not read the clip.")
        } finally {
            analysis = null
            analysisJob = null
        }
    }
}

@Composable
fun StabilizeSheet(model: EditorModel, close: () -> Unit) {
    Text(loc("Stabilize"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp)
    if (model.selectedIndex == null && model.selectedStack == null) return
    val st = model.editedStabilization
    var strength by remember(model.selectedClipID) { mutableStateOf<Double?>(null) }
    var zoom by remember(model.selectedClipID) { mutableStateOf<Double?>(null) }
    if (st == null) {
        Text(loc("BOMBOCUT measures how the camera shakes, tilts and wobbles in this clip (things moving in the shot are ignored), then smooths it out and zooms in slightly to hide the edges."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        Text(loc("Analyze & stabilize"), color = Color.Black, fontWeight = FontWeight.Bold, fontSize = 17.sp, textAlign = TextAlign.Center,
             modifier = Modifier.fillMaxWidth().heightIn(min = 52.dp).background(Theme.accent, RoundedCornerShape(16.dp))
                 .clickable { model.analyzeStabilization(); close() }.padding(vertical = 15.dp))
        return
    }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (m in StabMode.entries) {
            val sel = st.mode == m
            Text(loc(m.title), color = if (sel) Color.Black else Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center, maxLines = 1,
                 modifier = Modifier.weight(1f).background(if (sel) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable { model.editStabilization { it.copy(mode = m) } }.padding(vertical = 9.dp))
        }
    }
    if (st.mode == StabMode.smooth) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Strength"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text("${Math.round((strength ?: st.strength) * 100)}", color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(strength ?: st.strength, 0.0..1.0, { strength = it }) {
            strength?.let { v -> model.editStabilization { it.copy(strength = v) } }; strength = null
        }
    } else {
        Text(loc("Holds the shot still as if on a tripod. Where the camera really moves, it follows as little as the zoom allows."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Max zoom"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${Math.round((zoom ?: st.maxZoom) * 100)} %", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(zoom ?: st.maxZoom, 0.03..0.4, { zoom = it }) {
        zoom?.let { v -> model.editStabilization { it.copy(maxZoom = v) } }; zoom = null
    }
    st.curve(model.editedAspect)?.let { curve ->
        Text(locf("Zoomed in %lld %% to hide the moving edges. More zoom lets it take out bigger shakes.", Math.round((curve.crop - 1) * 100)),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    }
    if (st.path.none { it.a != 0.0 || it.z != 0.0 })
        Text(loc("Analyzed by an older version (shake only). Analyze again to also straighten tilting and zoom wobble."),
             color = Color(0xFFFF9F0A), fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    Row(horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(loc("Analyze again"), color = Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { model.analyzeStabilization(); close() }
                 .padding(horizontal = 14.dp, vertical = 9.dp))
        Text(loc("Remove"), color = Color(0xFFFF453A), fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { model.removeStabilization() }
                 .padding(horizontal = 14.dp, vertical = 9.dp))
    }
}

/** A running analysis (iOS AnalysisOverlay): what it does, how far, Cancel; or the note when it didn't work. */
@Composable
fun AnalysisBar(model: EditorModel) {
    val a = model.analysis
    val note = model.note
    if (a == null && note == null) return
    Row(Modifier.fillMaxWidth().padding(horizontal = 12.dp, vertical = 6.dp).helperAnchor(HelperAnchor.editorWorking, on = a != null)
            .background(Theme.panel2, RoundedCornerShape(14.dp)).padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically) {
        if (a != null) {
            Text(loc(a.title) + "  ${Math.round(a.progress * 100)} %", color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(loc("Cancel"), color = Theme.accent, fontWeight = FontWeight.Bold, modifier = Modifier.clickable { model.cancelAnalysis() })
        } else {
            Text(note ?: "", color = Color(0xFFFF9F0A), fontWeight = FontWeight.SemiBold, fontSize = 13.sp, modifier = Modifier.weight(1f))
            Text("✕", color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.clickable { model.note = null }.padding(start = 10.dp))
        }
    }
}
