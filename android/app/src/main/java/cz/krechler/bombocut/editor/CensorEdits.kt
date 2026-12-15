// Ported from Bombocut/Editor/FXSheet.swift censor settings and EditorModel+Censor (iOS 1.5 09 and 11): Censor Blur
// (Squares or Blur, strength, Whole picture / Rectangle / Ellipse / None, soft edge, Follow the area, Grow and shrink
// with it, Censor faces, Censor people, Eyes only) and Censor Bar (the bar over the eyes: height, length, color). The
// analyses run in the phone (CensorAnalysis) and are stored with the effect like iOS's; a trim longer than what was
// analysed, another clip or a moved area shows Analyze again. Android-obdoba: the area is placed with sliders (iOS draws
// it on the preview), and the analyses work on clips in the main row (a video layer gets the area without following).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.CensorArea
import cz.krechler.bombocut.model.CensorBox
import cz.krechler.bombocut.model.CensorFX
import cz.krechler.bombocut.model.CensorStyle
import cz.krechler.bombocut.model.CensorTrackState
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.Overlay
import kotlinx.coroutines.launch

/** The picked clip's footage and the source time under the playhead (null: a layer, or nothing picked). */
private fun EditorModel.censorClip(): Triple<cz.krechler.bombocut.model.Clip, Int, Double>? {
    if (selectedOverlay != null) return null
    val i = selectedIndex ?: return null
    val c = project.clips[i]
    if (c.still) return null
    val s = c.retime.source((currentTime - project.clipStarts[i]).coerceIn(0.0, c.duration))
    return Triple(c, i, s)
}

private fun EditorModel.setCensor(fx: ClipFX, c: CensorFX) = setFX(fx.copy(censor = c))

/** Runs the analyses the settings need (the drawn area followed, the faces, the eyes) on the picked clip. */
fun EditorModel.analyzeCensor(kind: FXKind) {
    val (clip, _, _) = censorClip() ?: return
    if (analysis != null || locked) return
    val id = clip.id
    val start = editedFXs.firstOrNull { it.kind == kind }?.censorRendered ?: return
    val base = editedFXs.firstOrNull { it.kind == kind }?.censorSettings ?: return
    analysis = EditorModel.Analysis(if (kind == FXKind.censorBar) "Finding eyes" else "Analyzing", 0.0)
    analysisJob = editorScope.launch {
        try {
            var c = base
            val needArea = start.track && start.area.drawn
            val needFaces = start.faces || start.eyes || start.eyeBlur
            val parts = (if (needArea) 1 else 0) + (if (needFaces) 1 else 0)
            var done = 0
            fun report(f: Double) { val p = (done + f) / maxOf(parts, 1); editorScope.launch { analysis = analysis?.copy(progress = p) } }
            if (needArea) {
                c = c.copy(areaTrack = cz.krechler.bombocut.engine.CensorAnalysis.area(clip.mediaFile, clip.inPoint, clip.outPoint, c.anchor, c.followed, ::report))
                done++
            }
            if (needFaces) {
                val (faces, eyes) = cz.krechler.bombocut.engine.CensorAnalysis.facesAndEyes(clip.mediaFile, clip.inPoint, clip.outPoint, progress = ::report)
                c = c.copy(faceTrack = faces, eyeTrack = eyes)
                if (faces.faces.isEmpty() && (start.faces || start.eyes || start.eyeBlur)) note = loc(if (kind == FXKind.censorBar) "No eyes found in this clip." else "No faces found in this clip.")
            }
            val j = project.clips.indexOfFirst { it.id == id }
            if (j < 0) return@launch
            val all = project.clips[j].fxs.map { if (it.kind == kind) it.copy(censor = c) else it }
            mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[j] = it[j].withFXs(all) }) }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "censor analysis failed", e)
            note = loc("Could not analyze the clip.")
        } finally {
            analysis = null
            analysisJob = null
        }
    }
}

/** Whether the picked clip's analyses fit what plays now (none needed: ready). */
private fun EditorModel.censorState(c: CensorFX): CensorTrackState {
    val (clip, _, _) = censorClip() ?: return CensorTrackState.ready
    val states = ArrayList<CensorTrackState>()
    if (c.track && c.area.drawn) states += c.areaState(clip.mediaFile, clip.inPoint, clip.outPoint)
    if (c.faces || c.eyes || c.eyeBlur) {
        states += c.faceState(clip.mediaFile, clip.inPoint, clip.outPoint)
        if (c.eyes || c.eyeBlur) states += c.eyeState(clip.mediaFile, clip.inPoint, clip.outPoint)
    }
    return when {
        states.isEmpty() -> CensorTrackState.ready
        CensorTrackState.stale in states -> CensorTrackState.stale
        CensorTrackState.none in states -> CensorTrackState.none
        else -> CensorTrackState.ready
    }
}

@Composable
fun CensorSettings(model: EditorModel, fx: ClipFX, layer: Overlay?) {
    val gap = Arrangement.spacedBy(8.dp)
    val c = fx.censorSettings
    @Composable fun label(t: String) = Text(loc(t), color = Theme.muted, fontWeight = FontWeight.Bold)
    @Composable fun hint(t: String) = Text(loc(t), color = Theme.muted, fontSize = 12.sp)
    val onClip = model.selectedOverlay == null
    if (fx.kind == FXKind.censorBar) {
        hint("A bar over the eyes of every person, cat and dog, as they move")
        FXSlider("Bar thickness", c.barThickness) { model.setCensor(fx, c.copy(barThickness = it)) }
        FXSlider("Bar width", c.barWidth) { model.setCensor(fx, c.copy(barWidth = it)) }
        label("Bar color")
        Swatches(c.barColor) { col -> model.setCensor(fx, c.copy(barColor = col)) }
        if (onClip) AnalyzeRow(model, fx.kind, model.censorState(c.asBar), "Find eyes again")
        else hint("Eyes are found on clips in the main row.")
        return
    }
    Row(horizontalArrangement = gap) {
        for (st in CensorStyle.entries) FXPill(st.title, c.style == st) { model.setCensor(fx, c.copy(style = st)) }
    }
    FXSlider("Strength", c.blockSize) { model.setCensor(fx, c.copy(blockSize = it)) }
    label("Area")
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (a in CensorArea.entries) FXPill(a.title, c.area == a) {
            // a new drawn area is placed at the playhead (its anchor)
            val s = model.censorClip()?.third ?: c.anchor
            model.setCensor(fx, c.copy(area = a, anchor = if (a.drawn && !c.area.drawn) s else c.anchor))
        }
    }
    if (c.area.drawn) {
        val b = c.box
        fun place(nb: CensorBox) {
            val s = model.censorClip()?.third ?: c.anchor
            model.setCensor(fx, c.copy(box = nb.tidy, anchor = if (c.target == null) s else c.anchor, boxAt = if (c.target != null) s else c.boxAt))
        }
        FXSlider("Left / right", b.x + b.w / 2) { place(b.copy(x = it - b.w / 2)) }
        FXSlider("Up / down", b.y + b.h / 2) { place(b.copy(y = it - b.h / 2)) }
        FXSlider("Width", b.w, 0.02..1.0) { place(b.copy(x = b.x + b.w / 2 - it / 2, w = it)) }
        FXSlider("Height", b.h, 0.02..1.0) { place(b.copy(y = b.y + b.h / 2 - it / 2, h = it)) }
        if (onClip) Row(horizontalArrangement = gap) {
            FXPill("Follow the area", c.track) { model.setCensor(fx, c.copy(track = !c.track)) }
            if (c.track) FXPill("Grow and shrink with it", c.scale) { model.setCensor(fx, c.copy(scale = !c.scale)) }
        }
    }
    if (!c.coversWhole) FXSlider("Soft edge", c.feather) { model.setCensor(fx, c.copy(feather = it)) }
    if (onClip) {
        label("Quick")
        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            FXPill("Censor faces", c.faces) { model.setCensor(fx, c.copy(faces = !c.faces)) }
            FXPill("Censor people", c.people) { model.setCensor(fx, c.copy(people = !c.people)) }
            FXPill("Blur only the eyes", c.eyeBlur) { model.setCensor(fx, c.copy(eyeBlur = !c.eyeBlur)) }
        }
        if (c.people) hint("People are cut out frame by frame, like the Mask. It takes a moment the first time.")
        if ((c.track && c.area.drawn) || c.faces || c.eyeBlur) AnalyzeRow(model, fx.kind, model.censorState(c), "Analyze again")
    }
}

@Composable
private fun AnalyzeRow(model: EditorModel, kind: FXKind, state: CensorTrackState, title: String) {
    val a = model.analysis
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        when {
            a != null -> {
                Text("${loc(a.title)} ${Math.round(a.progress * 100)} %", color = Color.White, fontWeight = FontWeight.Bold)
                FXPill("Cancel", false) { model.analysisJob?.cancel() }
            }
            state == CensorTrackState.ready -> Text(loc("Analyzed"), color = Theme.accent, fontWeight = FontWeight.Bold)
            else -> {
                FXPill(if (state == CensorTrackState.none) "Analyze" else title, true) { model.analyzeCensor(kind) }
                Text(loc(if (state == CensorTrackState.none) "Not analyzed yet." else "The clip or the area changed since the last analysis."),
                     color = Theme.muted, fontSize = 12.sp)
            }
        }
    }
}
