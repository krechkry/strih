// Part port of Bombocut/Editor/AdjustSheet.swift (iOS ad3827a): the Basic tab on the clip's fixed look.
// Pictures, video layers and adjustment layers too (their own effects). Not yet: keyframes, the Advanced tab (curves, HSL), Effects tab, live preview while dragging, Apply to.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.layout.Row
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

@Composable
fun AdjustSheet(model: EditorModel) {
    val (id, look) = model.adjustedLook ?: return
    if (model.selectedOverlay?.isAdjustment == true)
        Text(loc("Changes everything under it while it plays."), color = Theme.muted, fontWeight = FontWeight.SemiBold)
    for (p in LookParam.basic) {
        var v by remember(id, p, look) { mutableStateOf(p.get(look)) }
        Row {
            Text(loc(p.title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(p.display(v), color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(v, p.range.start..p.range.endInclusive, { v = it }, { model.setLook(p, v) })
    }
}
