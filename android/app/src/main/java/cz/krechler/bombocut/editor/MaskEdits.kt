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
    model.maskLayer?.let { LayerCutout(model, it); KeySection(model); return }
    model.selectedStack?.let { st ->
        val m = st.mask
        val sources = m?.let { mm -> StackMath.shots(model.project, st).mapNotNull { it.first.maskSource(mm) } } ?: emptyList()
        ClipMask(model, m, sources, stack = true)
        KeySection(model)
        return
    }
    val i = model.selectedIndex ?: return
    val clip = model.project.clips[i]
    ClipMask(model, clip.mask, listOfNotNull(clip.maskSource))
    KeySection(model)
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
    if (m.kind == SubjectMask.Kind.custom)
        Text(loc("Painted objects are not on Android yet: the main subject is used."), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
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
    if (!stack) Row(horizontalArrangement = Arrangement.End, modifier = Modifier.fillMaxWidth()) {
        Text(loc("Apply to all"), color = Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { model.applyMaskAll() }
                 .padding(horizontal = 14.dp, vertical = 8.dp))
    }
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
        for (k in SubjectMask.Kind.offered) MaskPill(k.title, m?.kind == k) { model.setClipMask(k) }
    }
    if (m == null) {
        Text(loc("Keeps only the people or the main subject, and makes the rest of the overlay see-through. Nothing is removed for good: switch it off any time."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        return
    }
    MaskGroup("Edge") {
        MaskSlider("Softness", m.feather, 0.0..1.0) { v -> model.setMask { it.copy(feather = v) } }
        MaskSlider("Shrink / grow", m.grow, -1.0..1.0, center = true) { v -> model.setMask { it.copy(grow = v) } }
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(loc("Invert (swap subject and background)"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp, modifier = Modifier.weight(1f))
            Switch(m.invert, { v -> model.setMask { it.copy(invert = v) } },
                   colors = SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.Black))
        }
    }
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

/** A slider that changes the mask when the finger lifts (one undo step), the number shown while dragging. */
@Composable
private fun MaskSlider(title: String, value: Double, range: ClosedFloatingPointRange<Double>, center: Boolean = false, set: (Double) -> Unit) {
    var live by remember(title) { mutableStateOf<Double?>(null) }
    val v = live ?: value
    Column {
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(if (center && v > 0.005) "+${Math.round(v * 100)}" else "${Math.round(v * 100)}", color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(v, range, { live = if (center && kotlin.math.abs(it) < 0.04) 0.0 else it }) { live?.let(set); live = null }
    }
}
