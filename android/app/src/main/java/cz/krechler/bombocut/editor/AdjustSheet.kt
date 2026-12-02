// Part port of Bombocut/Editor/AdjustSheet.swift (iOS 1.4): the Basic and Effects tabs on the clip's fixed look, and
// Save as filter. Pictures, video layers and adjustment layers too (their own effects). Not yet: keyframes, the
// Advanced tab (curves, HSL), live preview while dragging, Apply to.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.LookParam

fun EditorModel.setLook(p: LookParam, v: Double) {
    // a picture, video or adjustment layer: its own Adjust values (iOS OverlayLook)
    selectedOverlay?.takeIf { !it.isText }?.let { o ->
        val l = p.set(cz.krechler.bombocut.model.Look(o.transform, o.opacity, o.effects), v)
        changeOverlay(o.id) { it.copy(opacity = l.opacity, effects = l.effects) }
        return
    }
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val n = c.withStaticLook(p.set(c.staticLook, v))
    if (n == c) return
    mutate { pr -> pr.copy(clips = pr.clips.toMutableList().also { it[i] = n }) }
}

/** What Adjust shows: the picked layer's look or the picked clip's fixed look. */
val EditorModel.adjustedLook: Pair<Any, cz.krechler.bombocut.model.Look>?
    get() {
        selectedOverlay?.takeIf { !it.isText }?.let { o -> return o.id to cz.krechler.bombocut.model.Look(o.transform, o.opacity, o.effects) }
        val i = selectedIndex ?: return null
        return project.clips[i].id to project.clips[i].staticLook
    }

/** Save as filter (iOS saveLookAsFilter): the adjusted look becomes one of your own filters (Filters > Mine),
 *  shared by all projects. `sliders`: what stays movable in the filter. Null when nothing is changed. */
fun EditorModel.saveLookAsFilter(name: String, sliders: List<LookParam>): cz.krechler.bombocut.model.MyFilter? {
    val (_, look) = adjustedLook ?: return null
    val e = cz.krechler.bombocut.model.MyFilter.look(look.effects)
    if (cz.krechler.bombocut.model.MyFilter.changed(e).isEmpty() && !e.hasCurves && !e.hasHSL) return null
    val f = cz.krechler.bombocut.model.MyFilter("my:" + java.util.UUID.randomUUID().toString().uppercase(), name, e, sliders.map { it.name })
    cz.krechler.bombocut.model.MyFilterStore.add(f)
    return f
}

@Composable
fun AdjustSheet(model: EditorModel) {
    val (id, look) = model.adjustedLook ?: return
    var tab by remember { mutableStateOf(0) }
    var saving by remember(id) { mutableStateOf(false) }
    if (model.selectedOverlay?.isAdjustment == true)
        Text(loc("Changes everything under it while it plays."), color = Theme.muted, fontWeight = FontWeight.SemiBold)
    // Basic / Effects (iOS tabs), Save as filter on the right (dimmed while nothing is changed)
    val any = cz.krechler.bombocut.model.MyFilter.changed(look.effects).isNotEmpty() || look.effects.hasCurves || look.effects.hasHSL
    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
        horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for ((k, t) in listOf("Basic", "Effects").withIndex()) {
            Text(loc(t), color = if (tab == k) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (tab == k) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable { tab = k }.padding(horizontal = 14.dp, vertical = 7.dp))
        }
        androidx.compose.foundation.layout.Spacer(Modifier.weight(1f))
        if (model.selectedOverlay?.isAdjustment != true)
            Text(loc("Save as filter"), color = Color.White.copy(alpha = if (any) 0.9f else 0.35f), fontWeight = FontWeight.Black, fontSize = 13.sp,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable(enabled = any) { saving = true }
                     .padding(horizontal = 11.dp, vertical = 6.dp))
    }
    if (saving) { SaveFilterMenu(model, look.effects) { saving = false }; return }
    val params = if (tab == 0) LookParam.basic else LookParam.effects.flatMap { listOf(it) + if (it.get(look) > 0.001) it.subParams else emptyList() }
    for (p in params) {
        var v by remember(id, p, look) { mutableStateOf(p.get(look)) }
        val sub = p !in LookParam.basic && p !in LookParam.effects
        Row(Modifier.padding(start = if (sub) 16.dp else 0.dp)) {
            Text(loc(if (sub) p.subTitle else p.title), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = if (sub) 13.sp else 14.sp,
                 modifier = Modifier.weight(1f))
            Text(p.display(v), color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(v, p.range.start..p.range.endInclusive, { v = it }, { model.setLook(p, v) })
    }
}

/** Save as filter: a name, and which of the changed adjustments keep a slider in the filter (iOS SaveFilterMenu). */
@Composable
private fun SaveFilterMenu(model: EditorModel, look: cz.krechler.bombocut.model.Effects, close: () -> Unit) {
    val changed = cz.krechler.bombocut.model.MyFilter.changed(look)
    val def = loc("My filter %lld").replace("%lld", "${cz.krechler.bombocut.model.MyFilterStore.load().size + 1}")
    var name by remember { mutableStateOf("") }
    var picked by remember { mutableStateOf(setOf<LookParam>()) }
    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(loc("Save as filter"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        Text("✕", color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.clickable(onClick = close).padding(10.dp))
        Text(loc("Save"), color = Color.Black, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.accent, RoundedCornerShape(50)).clickable {
                 model.saveLookAsFilter(name.trim().ifEmpty { def }, changed.filter { it in picked }); close()
             }.padding(horizontal = 14.dp, vertical = 7.dp))
    }
    androidx.compose.material3.OutlinedTextField(name, { name = it }, placeholder = { Text(def) }, singleLine = true,
        modifier = Modifier.fillMaxWidth())
    Text(loc("Editable in Filter").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    for (p in listOf<LookParam?>(null) + changed) {
        val on = p == null || p in picked
        Row(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(12.dp))
                .clickable(enabled = p != null) { p?.let { picked = if (it in picked) picked - it else picked + it } }
                .padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
            Text(if (on) "●" else "○", color = if (on) Theme.accent else Color.White.copy(alpha = 0.45f), modifier = Modifier.padding(end = 10.dp))
            Text(loc(p?.title ?: "Strength"), color = Color.White.copy(alpha = if (p == null) 0.45f else 1f), fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(p?.display(p.get(cz.krechler.bombocut.model.Look(effects = look))) ?: "100 %", color = Theme.muted, fontWeight = FontWeight.Bold)
        }
    }
    Text(loc(if (look.hasCurves || look.hasHSL) "Pick what you can still fine-tune when you use this filter. Strength is always there. Curves and HSL go into the filter as they are."
             else "Pick what you can still fine-tune when you use this filter. Strength is always there."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
}
