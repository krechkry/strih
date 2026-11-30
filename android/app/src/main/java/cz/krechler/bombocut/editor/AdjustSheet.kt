// Part port of Bombocut/Editor/AdjustSheet.swift (iOS ad3827a): the Basic tab on the clip's fixed look, a picked
// Stack's look at the playhead, or a layer's own colors (texts, pictures, videos: iOS OverlayRenderer.look; layers have no color keyframes).
// Not yet: keyframes, the Advanced tab (curves, HSL), Effects tab, live preview while dragging, Apply to.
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
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.changingEffects
import cz.krechler.bombocut.model.effectsAt
import cz.krechler.bombocut.model.LookParam

/** The look the panel shows: the picked layer's (its colors) or the clip's. */
val EditorModel.adjustedLook: Look?
    get() {
        // a layer with keyframes: its Adjust at the playhead (iOS 1.4: Adjust is keyframed like a clip's)
        if (selectedOverlayID != null) return transformLayer?.let { Look(it.transform, it.opacity, it.effectsAt(currentTime)) }
        // a Stack: its own look at the playhead
        selectedStackIndex?.let { k -> return project.stacks[k].look(stackLocal(k)) }
        return selectedIndex?.let { project.clips[it].staticLook }
    }

fun EditorModel.setLook(p: LookParam, v: Double) {
    // a Stack: its own look at the playhead (its keyframe there when it has keyframes, iOS applyLook)
    selectedStackIndex?.let { k ->
        val here = stackLocal(k)
        changeSelectedStack { it.applyLook(here) { l -> p.set(l, v) } }
        return
    }
    transformLayer?.let { o ->
        val now = currentTime
        changeOverlay(o.id) { it.changingEffects(now) { e -> p.set(Look(o.transform, o.opacity, e), v).effects } }
        return
    }
    if (selectedOverlayID != null) return
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val n = c.withStaticLook(p.set(c.staticLook, v))
    if (n == c) return
    mutate { pr -> pr.copy(clips = pr.clips.toMutableList().also { it[i] = n }) }
}

@Composable
fun AdjustSheet(model: EditorModel) {
    val look = model.adjustedLook ?: return
    val id = model.selectedOverlayID ?: model.selectedStackID ?: model.selectedClipID
    for (p in LookParam.basic) {
        var v by remember(id, p, look) { mutableStateOf(p.get(look)) }
        Row {
            Text(loc(p.title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(p.display(v), color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(v, p.range.start..p.range.endInclusive, { v = it }, { model.setLook(p, v) })
    }
}
