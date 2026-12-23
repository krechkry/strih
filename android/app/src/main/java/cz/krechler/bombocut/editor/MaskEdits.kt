// Ported from Bombocut/Editor/MaskSheet.swift + EditorModel setClipMask / editMask / setMask (iOS 1.4): the subject
// mask of the picked clip. People or Main subject (found by the bundled models, see engine/Matting.kt), the edge
// (softness, shrink / grow, invert) and what happens to the background (blur, darken, black & white), Apply to all.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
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
import kotlinx.coroutines.launch
import androidx.compose.foundation.layout.fillMaxWidth
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.SubjectMasks
import cz.krechler.bombocut.engine.maskSource
import cz.krechler.bombocut.model.SubjectMask

/** The picked video layer (Cut-out), if one is picked. */
private val EditorModel.maskLayer: cz.krechler.bombocut.model.Overlay? get() = selectedOverlay?.takeIf { it.isMedia }

/** The picked clip's or video layer's mask (null: off). */
val EditorModel.editedMask: SubjectMask?
    get() = maskLayer?.mask ?: selectedStack?.let { return it.mask } ?: selectedIndex?.let { project.clips[it].mask }

/** Mask kind from the panel; null switches it off (iOS setClipMask / setOverlayMask). A new mask starts with a sharp edge. */
fun EditorModel.setClipMask(kind: SubjectMask.Kind?) {
    if (kind == null) maskPaint = false
    setClipMaskKind(kind)
    if (kind == SubjectMask.Kind.custom && selectedStack == null) startPaint()
}

private fun EditorModel.setClipMaskKind(kind: SubjectMask.Kind?) {
    maskLayer?.let { o -> changeOverlay(o.id) { it.copy(mask = kind?.let { k -> (it.mask ?: SubjectMask(feather = 0.0)).copy(kind = k) }) }; return }
    if (selectedStack != null) { changeStack { it.copy(mask = kind?.let { k -> (it.mask ?: SubjectMask(feather = 0.0)).copy(kind = k) }) }; return }
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val n = kind?.let { (c.mask ?: SubjectMask(feather = 0.0)).copy(kind = it) }
    if (n == c.mask) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = c.copy(mask = n) }) }
}

/** One step change to the picked clip's mask (iOS setMask / editMask). */
fun EditorModel.setMask(change: (SubjectMask) -> SubjectMask) {
    maskLayer?.let { o -> changeOverlay(o.id) { it.copy(mask = it.mask?.let(change)) }; return }
    if (selectedStack != null) { changeStack { it.copy(mask = it.mask?.let(change)) }; return }
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val m = c.mask ?: return
    val n = change(m)
    if (n == m) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = c.copy(mask = n) }) }
}

/** Apply to all (iOS ApplyRow .mask): the picked clip's mask on every video clip. */
fun EditorModel.applyMaskAll() {
    val m = editedMask ?: return
    if (project.clips.all { it.still || it.mask == m }) return
    mutate { p -> p.copy(clips = p.clips.map { if (it.still) it else it.copy(mask = m) }) }
}

@Composable
fun MaskSheet(model: EditorModel) {
    model.maskLayer?.let { LayerCutout(model, it); return }
    model.selectedStack?.let { st ->
        val m = st.mask
        val sources = m?.let { mm -> StackMath.shots(model.project, st).mapNotNull { it.first.maskSource(mm) } } ?: emptyList()
        ClipMask(model, m, sources, stack = true)
        return
    }
    val i = model.selectedIndex ?: return
    val clip = model.project.clips[i]
    ClipMask(model, clip.mask, listOfNotNull(clip.maskSource))
    // the cut-out or the matte as a file (iOS MaskSheet filesRow), once the mask is found
    if (clip.mask != null && SubjectMasks.track(clip) != null) MaskFiles(model, clip)
    // Chroma Key is its own tool in the bar since iOS 1.5 12 (ChromaKeySheet)
}

/** The subject mask of a clip, or of a Stack (found shot by shot: `sources`). */
@Composable
private fun ClipMask(model: EditorModel, m: SubjectMask?, sources: List<cz.krechler.bombocut.engine.MaskSource>, stack: Boolean = false) {
    // reading the counter: the panel updates when a mask is ready
    SubjectMasks.made
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Subject mask"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        val ready = sources.isNotEmpty() && sources.all { SubjectMasks.track(it) != null }
        val working = sources.mapNotNull { SubjectMasks.working(it) }.takeIf { it.isNotEmpty() }
            ?.let { w -> (sources.count { SubjectMasks.track(it) != null } + w.sum()) / sources.size }
        val status = when {
            sources.isEmpty() -> null
            working != null -> "${loc("Finding it…")} ${Math.round(working * 100)} %"
            ready -> loc("Ready")
            sources.any { SubjectMasks.failed(it) } -> loc("Could not find a subject.")
            else -> loc("Get ready…")
        }
        status?.let { Text(it, color = if (working == null && ready) Theme.accent else Theme.muted, fontWeight = FontWeight.Bold, fontSize = 13.sp) }
    }
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        MaskPill("Off", m == null) { model.setClipMask(null) }
        for (k in SubjectMask.Kind.offered + (if (m?.kind == SubjectMask.Kind.custom) listOf(SubjectMask.Kind.custom) else emptyList())) {
            MaskPill(k.title, m?.kind == k) { model.setClipMask(k) }
        }
    }
    if (m == null) {
        Text(loc("Finds people (fast) or the main subject in every frame, on your phone. Then blur, darken or drain the color from everything else."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        return
    }
    if (m.kind == SubjectMask.Kind.custom && !stack) CustomRow(model, m)
    MaskGroup("Edge") {
        MaskSlider("Softness", m.feather, 0.0..1.0) { v -> model.setMask { it.copy(feather = v) } }
        MaskSlider("Shrink / grow", m.grow, -1.0..1.0, center = true) { v -> model.setMask { it.copy(grow = v) } }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Invert (swap subject and background)"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, modifier = Modifier.weight(1f))
            Switch(m.invert, { v -> model.setMask { it.copy(invert = v) } },
                   colors = SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.Black))
        }
    }
    MaskGroup("Background") {
        MaskSlider("Blur", m.blur, 0.0..1.0) { v -> model.setMask { it.copy(blur = v) } }
        MaskSlider("Darken", m.dim, 0.0..1.0) { v -> model.setMask { it.copy(dim = v) } }
        MaskSlider("Black & white", m.desaturate, 0.0..1.0) { v -> model.setMask { it.copy(desaturate = v) } }
    }
    if (!stack) ApplyAllRow(model, ApplyKind.mask)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.mask)
}

/** Pictures and videos above the clips: a cut-out, only the subject stays and the rest is see-through (iOS overlayMask). */
@Composable
private fun LayerCutout(model: EditorModel, o: cz.krechler.bombocut.model.Overlay) {
    val m = o.mask
    SubjectMasks.made
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Cut-out"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        val src = o.maskSource
        val working = SubjectMasks.working(src)
        val status = when {
            src == null -> null
            working != null -> "${loc("Finding it…")} ${Math.round(working * 100)} %"
            SubjectMasks.track(src) != null -> loc("Ready")
            SubjectMasks.failed(src) -> loc("Could not find a subject.")
            else -> loc("Get ready…")
        }
        status?.let { Text(it, color = if (working == null && SubjectMasks.track(src) != null) Theme.accent else Theme.muted, fontWeight = FontWeight.Bold, fontSize = 13.sp) }
    }
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        MaskPill("Off", m == null) { model.setClipMask(null) }
        for (k in SubjectMask.Kind.offered + (if (m?.kind == SubjectMask.Kind.custom) listOf(SubjectMask.Kind.custom) else emptyList()))
            MaskPill(k.title, m?.kind == k) { model.setClipMask(k) }
    }
    if (m == null) {
        Text(loc("Keeps only the people or the main subject, and makes the rest of the overlay see-through. Nothing is removed for good: switch it off any time."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        LayerApplyRow(model, LayerApply.mask)
        return
    }
    if (m.kind == SubjectMask.Kind.custom) CustomRow(model, m)
    MaskGroup("Edge") {
        MaskSlider("Softness", m.feather, 0.0..1.0) { v -> model.setMask { it.copy(feather = v) } }
        MaskSlider("Shrink / grow", m.grow, -1.0..1.0, center = true) { v -> model.setMask { it.copy(grow = v) } }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Invert (swap subject and background)"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, modifier = Modifier.weight(1f))
            Switch(m.invert, { v -> model.setMask { it.copy(invert = v) } },
                   colors = SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.Black))
        }
    }
    LayerApplyRow(model, LayerApply.mask)
}

@Composable
private fun MaskPill(title: String, on: Boolean, action: () -> Unit) {
    Text(loc(title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
         modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
             .clickable(onClick = action).padding(horizontal = 14.dp, vertical = 8.dp))
}

@Composable
private fun MaskGroup(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(loc(title).uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        content()
    }
}

/** A slider that changes the mask live (one undo step). */
@Composable
private fun MaskSlider(title: String, value: Double, range: ClosedFloatingPointRange<Double>, center: Boolean = false, set: (Double) -> Unit) {
    var live by remember(title, value) { mutableStateOf<Double?>(null) }
    val v = (live ?: value).let { if (center && kotlin.math.abs(it) < 0.04) 0.0 else it }
    Column {
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(if (center && v > 0.005) "+${Math.round(v * 100)}" else "${Math.round(v * 100)}", color = Color.White, fontWeight = FontWeight.Bold)
        }
        LiveSlider(v, range, { live = it }) { n -> set(if (center && kotlin.math.abs(n) < 0.04) 0.0 else n) }
    }
}

/** The finished file of the last cut-out / matte export, with what it was. */
private data class MaskResult(val file: java.io.File, val mode: cz.krechler.bombocut.engine.MaskOut, val clip: java.util.UUID)

/** Transparent video / Matte for other apps, or back into the project as a layer (iOS MaskSheet filesRow). */
@Composable
private fun MaskFiles(model: EditorModel, clip: cz.krechler.bombocut.model.Clip) {
    val context = androidx.compose.ui.platform.LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var running by remember { mutableStateOf<cz.krechler.bombocut.engine.MaskOut?>(null) }
    var progress by remember { mutableStateOf(0.0) }
    var job by remember { mutableStateOf<kotlinx.coroutines.Job?>(null) }
    var result by remember(clip.id) { mutableStateOf<MaskResult?>(null) }
    var saved by remember(clip.id) { mutableStateOf<String?>(null) }
    var failure by remember(clip.id) { mutableStateOf<String?>(null) }
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { job?.cancel() } }
    fun start(mode: cz.krechler.bombocut.engine.MaskOut) {
        running = mode; progress = 0.0; failure = null; saved = null
        job = scope.launch {
            when (val r = cz.krechler.bombocut.engine.MaskExporter.run(context, model.project, clip, mode) { progress = it }) {
                is cz.krechler.bombocut.engine.Exporter.Result.Saved -> result = MaskResult(r.file, mode, clip.id)
                is cz.krechler.bombocut.engine.Exporter.Result.Failed -> failure = r.message
            }
            running = null; job = null
        }
    }
    MaskGroup("Files") {
        val r = result
        when {
            running != null -> {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(loc(if (running == cz.krechler.bombocut.engine.MaskOut.cutout) "Making the transparent video…" else "Making the matte…"),
                         color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                    Text(loc("Cancel"), color = Color.White, fontWeight = FontWeight.Bold,
                         modifier = Modifier.clickable { job?.cancel(); running = null; job = null })
                }
                androidx.compose.material3.LinearProgressIndicator(progress = { progress.toFloat() }, color = Theme.accent,
                    trackColor = Theme.panel2, modifier = Modifier.fillMaxWidth())
            }
            r != null -> {
                Text(loc(if (r.mode == cz.krechler.bombocut.engine.MaskOut.cutout) "The transparent video is ready" else "The matte is ready"),
                     color = Color.White, fontWeight = FontWeight.Bold)
                saved?.let { Text(it, color = Theme.accent, fontWeight = FontWeight.Bold, fontSize = 13.sp) }
                Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    MaskPill("Save to gallery", false) {
                        // a copy goes to the gallery (the file stays for Use as overlay)
                        val copy = java.io.File(context.cacheDir, "mask-save-${System.currentTimeMillis()}.mp4")
                        val ok = runCatching { r.file.copyTo(copy, overwrite = true) }.isSuccess &&
                            cz.krechler.bombocut.engine.Exporter.saveToGallery(context, copy,
                                "BOMBOCUT ${if (r.mode == cz.krechler.bombocut.engine.MaskOut.cutout) "Cutout" else "Matte"} ${System.currentTimeMillis() / 1000}")
                        if (ok) saved = loc("Saved to the gallery") else failure = loc("Could not save the video.")
                    }
                    MaskPill("Use as overlay", false) {
                        if (model.useMaskFileAsOverlay(r.file, r.mode, r.clip)) saved = loc("Added as an overlay")
                    }
                    MaskPill("Done", false) { result = null; saved = null }
                }
            }
            else -> {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    MaskPill("Transparent video", false) { start(cz.krechler.bombocut.engine.MaskOut.cutout) }
                    MaskPill("Matte", false) { start(cz.krechler.bombocut.engine.MaskOut.matte) }
                }
                Text(loc("Exactly as the clip looks here: placement, tracking, crop, effects and speed included. Android phones can't write video with transparency: the transparent video comes on a pure green screen (any editor keys it out; Use as overlay does it for you). Matte: white subject on black, to use as a mask anywhere."),
                     color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
            }
        }
        failure?.let { Text(it, color = Color(0xFFFF453A), fontWeight = FontWeight.SemiBold, fontSize = 12.sp) }
    }
}

/**
 * The cut-out / matte goes back into the project as a video layer over its clip, canvas-sized (iOS useAsOverlay):
 * the cut-out with the Chroma key that takes its green away, the matte multiplied. False when it can't be copied.
 */
fun EditorModel.useMaskFileAsOverlay(file: java.io.File, mode: cz.krechler.bombocut.engine.MaskOut, clipID: java.util.UUID): Boolean {
    val i = project.clips.indexOfFirst { it.id == clipID }.takeIf { it >= 0 } ?: return false
    val name = java.util.UUID.randomUUID().toString().uppercase() + ".mp4"
    if (runCatching { file.copyTo(cz.krechler.bombocut.model.Paths.mediaFile(name), overwrite = true) }.isFailure) return false
    val c = project.clips[i]
    val start = project.clipStarts[i]
    val o = cz.krechler.bombocut.model.Overlay(kind = cz.krechler.bombocut.model.OverlayKind.Video(name, c.duration, 0.0), start = start,
        duration = c.duration, aspect = project.canvas.aspect,
        // canvas-sized: it lines up with the clip (layers fit 70 % of the canvas at scale 1)
        transform = cz.krechler.bombocut.model.ClipTransform(scale = 1 / 0.7),
        key = if (mode == cz.krechler.bombocut.engine.MaskOut.cutout) cz.krechler.bombocut.engine.MaskExporter.screenKey else null,
        blend = if (mode == cz.krechler.bombocut.engine.MaskOut.matte) cz.krechler.bombocut.model.BlendMode.multiply else cz.krechler.bombocut.model.BlendMode.normal)
    mutate { p -> p.copy(overlays = p.overlays + o) }
    return true
}
