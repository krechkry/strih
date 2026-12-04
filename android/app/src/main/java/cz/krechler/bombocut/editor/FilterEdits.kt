// The filter of what is picked (iOS EditorModel editedFilter / storeFilter / setFilter / editFilterStrength /
// editFilterFX / editFilterTweak / resetFilterSettings, FiltersSheet FilterAdjustMenu): a clip, a picture / video /
// adjustment layer or a Stack. Sliders are live under the finger and one undo step when it lifts.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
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
import cz.krechler.bombocut.model.FilterFX
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.LookParam
import cz.krechler.bombocut.model.MyFilter
import cz.krechler.bombocut.model.Project

/** Something that takes a filter: a clip, a layer that isn't text, or a Stack. */
val EditorModel.hasFilterTarget: Boolean
    get() = selectedStack != null || selectedOverlay?.takesFilter == true || selectedIndex != null

/** The filter of what is picked in `p` (the live change while a finger is on a slider). */
fun EditorModel.filterIn(p: Project): LookFilter? {
    selectedStackID?.let { id -> return p.stacks.firstOrNull { it.id == id }?.filter }
    selectedOverlayID?.let { id -> return p.overlays.firstOrNull { it.id == id }?.filter }
    return selectedClipID?.let { id -> p.clips.firstOrNull { it.id == id }?.filter }
}

val EditorModel.editedFilter: LookFilter? get() = filterIn(shown)

/** `p` with the picked thing's filter set. */
fun EditorModel.withFilter(p: Project, f: LookFilter?): Project {
    selectedStackID?.let { id -> return p.copy(stacks = p.stacks.map { if (it.id == id) it.copy(filter = f) else it }) }
    selectedOverlayID?.let { id -> return p.copy(overlays = p.overlays.map { if (it.id == id && it.takesFilter) it.copy(filter = f) else it }) }
    val id = selectedClipID ?: return p
    return p.copy(clips = p.clips.map { if (it.id == id) it.copy(filter = f) else it })
}

/** Picks a filter (null removes it): one undo step. */
fun EditorModel.setFilter(f: LookFilter?) {
    if (!hasFilterTarget || filterIn(project) == f) return
    val n = withFilter(project, f)
    if (n != project) mutate { n }
}

/** A filter slider moving (live, [liveEnded] when the finger lifts). */
fun EditorModel.editFilter(change: (LookFilter) -> LookFilter) = editLive { p -> filterIn(p)?.let { withFilter(p, change(it)) } ?: p }

fun EditorModel.editFilterStrength(v: Double) = editFilter { it.copy(strength = v.coerceIn(0.0, 1.0)) }

fun EditorModel.editFilterFX(change: (FilterFX) -> FilterFX) = editFilter { f -> f.shownFX?.let { f.copy(fx = change(it)) } ?: f }

/** A saved filter's slider (iOS editFilterTweak): on top of the saved look, only on this clip. */
fun EditorModel.editFilterTweak(p: LookParam, v: Double) = editFilter { f ->
    if (f.own == null) f else f.copy(tweaks = (f.tweaks ?: emptyMap()) + (p.name to v.coerceIn(p.range.start, p.range.endInclusive)))
}

/** The filter's own strength, film effects and sliders back (one undo step). */
fun EditorModel.resetFilterSettings() {
    val f = filterIn(project) ?: return
    setFilter(LookFilter(f.id, own = f.own))
}

/** The filter's menu under the gallery (iOS FilterAdjustMenu). */
@Composable
fun FilterAdjust(model: EditorModel, f: LookFilter) {
    var confirm by remember { mutableStateOf(false) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        val name = f.own?.name ?: FilterLibrary.def(f.id)?.name?.let { loc(it) } ?: loc("Filters")
        Text(name, color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp, maxLines = 1, modifier = Modifier.weight(1f))
        Text("↺", color = Color.White.copy(alpha = 0.8f), fontWeight = FontWeight.Black, fontSize = 18.sp,
             modifier = Modifier.background(Theme.panel2, CircleShape).clickable { model.resetFilterSettings() }
                 .padding(horizontal = 11.dp, vertical = 5.dp))
    }
    PercentSlider(model, "Strength", f.strength, 1.0) { model.editFilterStrength(it) }
    val own = f.own
    if (own != null) {
        // the sliders picked when it was saved (with an effect's own extra controls)
        for (p in own.params) for (q in listOf(p) + p.subParams) OwnSlider(model, f, q, own)
        Text("🗑 " + loc("Delete filter"), color = Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
             modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(50)).clickable { confirm = true }.padding(vertical = 10.dp))
    } else {
        // the effects the filter comes with (your values, or its own)
        val def = FilterLibrary.def(f.id)?.fx ?: FilterFX()
        val fx = f.shownFX ?: def
        if (def.usesGrain) {
            PercentSlider(model, "Grain", fx.grain, def.grain) { v -> model.editFilterFX { it.copy(grain = v) } }
            PercentSlider(model, "Grain size", fx.grainSize, def.grainSize) { v -> model.editFilterFX { it.copy(grainSize = v) } }
        }
        if (def.usesVignette) PercentSlider(model, "Vignette", fx.vignette, def.vignette) { v -> model.editFilterFX { it.copy(vignette = v) } }
        if (def.usesHalation) PercentSlider(model, "Halation", fx.halation, def.halation) { v -> model.editFilterFX { it.copy(halation = v) } }
    }
    if (confirm) androidx.compose.material3.AlertDialog(
        onDismissRequest = { confirm = false },
        title = { Text(loc("Are you sure?")) },
        text = { Text(loc("The filter goes from your filters. Clips that use it keep their look.")) },
        confirmButton = { androidx.compose.material3.TextButton({
            confirm = false
            cz.krechler.bombocut.model.MyFilterStore.remove(f.id)
            model.setFilter(null)
        }) { Text(loc("Delete"), color = Color(0xFFFF453A)) } },
        dismissButton = { androidx.compose.material3.TextButton({ confirm = false }) { Text(loc("Cancel")) } })
}

@Composable
private fun PercentSlider(model: EditorModel, title: String, v: Double, def: Double, set: (Double) -> Unit) {
    Column {
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 14.sp, modifier = Modifier.weight(1f))
            Text("${Math.round(v * 100)} %", color = Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.combinedClickable(onDoubleClick = { set(def); model.liveEnded() }) {})
        }
        FilterSlider(model, v, 0.0..1.0, set)
    }
}

@Composable
private fun OwnSlider(model: EditorModel, f: LookFilter, p: LookParam, own: MyFilter) {
    val v = f.ownValue(p) ?: p.neutral
    val def = p.get(Look(effects = own.effects))
    Column {
        Row {
            Text(loc(p.title), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 14.sp, modifier = Modifier.weight(1f))
            Text(p.display(v), color = Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.combinedClickable(onDoubleClick = { model.editFilterTweak(p, def); model.liveEnded() }) {})
        }
        FilterSlider(model, v, p.range) { model.editFilterTweak(p, it) }
    }
}

@Composable
private fun FilterSlider(model: EditorModel, v: Double, range: ClosedFloatingPointRange<Double>, change: (Double) -> Unit) {
    Slider(value = v.toFloat(), onValueChange = { change(it.toDouble()) }, onValueChangeFinished = { model.liveEnded() },
           valueRange = range.start.toFloat()..range.endInclusive.toFloat(),
           colors = SliderDefaults.colors(thumbColor = Color.White, activeTrackColor = Theme.accent, inactiveTrackColor = Theme.panel2))
}
