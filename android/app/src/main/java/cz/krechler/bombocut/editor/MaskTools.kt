// Ported from Bombocut/Editor/MaskSheet.swift (clipMask: kind row, Edge, Background) and EditorModel.swift
// (setClipMask, editMask): the subject mask of the selected main-track clip. The mask is found on the phone by
// engine/SubjectMasker.kt (bundled models, LiteRT) and drawn by engine/SubjectMaskEffect.kt. Each change is one undo
// step (sliders: when the finger lifts). Not yet on Android: Custom (paint over objects), "Behind subject" for
// overlays and captions, the cut-out export (transparent video / matte), Apply to, Stacks and layers.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.rememberScrollState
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
import cz.krechler.bombocut.model.SubjectMask
import kotlin.math.roundToInt

/** iOS setClipMask: People / Main subject (keeping the other settings), or off. */
fun EditorModel.setClipMask(kind: SubjectMask.Kind?) {
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val n = kind?.let { (c.mask ?: SubjectMask()).copy(kind = it) }
    if (n == c.mask) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = c.copy(mask = n) }) }
}

/** iOS editMask: one change to the selected clip's mask (one undo step). */
fun EditorModel.editMask(change: (SubjectMask) -> SubjectMask) {
    val i = selectedIndex ?: return
    val m = project.clips[i].mask ?: return
    val n = change(m)
    if (n == m) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(mask = n) }) }
}

@Composable
private fun MaskSlider(title: String, value: Double, range: ClosedFloatingPointRange<Double> = 0.0..1.0, set: (Double) -> Unit) {
    var v by remember(title, value) { mutableStateOf(value) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${(v * 100).roundToInt()}", color = Color.White, fontWeight = FontWeight.Bold)
    }
    BSlider(v.coerceIn(range.start, range.endInclusive), range, { v = it }, { set(v) })
}

@Composable
private fun MaskGroup(title: String) {
    Text(loc(title), color = Color.White, fontWeight = FontWeight.Black, fontSize = 15.sp)
}

@Composable
fun MaskSheet(model: EditorModel) {
    val i = model.selectedIndex ?: return
    val m = model.project.clips[i].mask
    Text(loc("Subject mask"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp)
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Pill(loc("Off"), m == null) { model.setClipMask(null) }
        for (k in SubjectMask.Kind.offered) Pill(loc(k.title), m?.kind == k) { model.setClipMask(k) }
        // a mask painted on the iPhone: shown, but Android can't draw it yet
        if (m?.kind == SubjectMask.Kind.custom) Pill(loc(SubjectMask.Kind.custom.title), true) {}
    }
    if (m == null) {
        Text(loc("Finds people (fast) or the main subject in every frame, on your phone. Then blur, darken or drain the color from everything else."),
             color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
        return
    }
    if (m.kind == SubjectMask.Kind.custom) {
        Text(loc("A painted mask from the iPhone. Android can't draw it yet: pick People or Main subject."),
             color = Color(0xFFFF9F0A), fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
    }
    MaskGroup("Edge")
    MaskSlider("Softness", m.feather) { v -> model.editMask { it.copy(feather = v) } }
    MaskSlider("Shrink / grow", m.grow, -1.0..1.0) { v -> model.editMask { it.copy(grow = if (kotlin.math.abs(v) < 0.04) 0.0 else v) } }
    OnOffRow("Invert (swap subject and background)", isOn = m.invert) { on -> model.editMask { it.copy(invert = on) } }
    MaskGroup("Background")
    MaskSlider("Blur", m.blur) { v -> model.editMask { it.copy(blur = v) } }
    MaskSlider("Darken", m.dim) { v -> model.editMask { it.copy(dim = v) } }
    MaskSlider("Black & white", m.desaturate) { v -> model.editMask { it.copy(desaturate = v) } }
}
