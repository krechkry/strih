// Ported from Bombocut/Editor/ChromaKeyEdits.swift + MaskSheet keySection (iOS 1.4): the chroma key in the Mask
// panel. Green / blue screen or a color picked with the eyedropper, strength, softness, spill removal, the edge
// (shrink / grow, feather, fill holes) and Show matte. On the picked layer, Stack or clip.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Colorize
import androidx.compose.material3.Icon
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import cz.krechler.bombocut.engine.KeyView
import cz.krechler.bombocut.model.ChromaKey
import cz.krechler.bombocut.model.RGBA
import java.util.UUID

/** The chroma key of what the Mask panel works on: the picked layer (pictures and videos), Stack or clip. */
val EditorModel.editedKey: ChromaKey?
    get() {
        selectedOverlay?.let { return if (it.isMedia) it.key else null }
        selectedStack?.let { return it.key }
        return selectedIndex?.let { project.clips[it].key }
    }

/** The id Show matte goes by. */
private val EditorModel.keyTarget: UUID? get() = selectedOverlayID ?: selectedStackID ?: selectedClipID

/** Off (null), or on with a screen color: green / blue presets or a picked one. Settings stay when the color changes. One undo step. */
fun EditorModel.setKey(color: RGBA?) {
    fun change(k: ChromaKey?): ChromaKey? = color?.let { (k ?: ChromaKey()).copy(color = it) }
    val o = selectedOverlay
    when {
        o != null -> if (o.isMedia) changeOverlay(o.id) { it.copy(key = change(it.key)) }
        selectedStack != null -> changeStack { it.copy(key = change(it.key)) }
        else -> {
            val i = selectedIndex ?: return
            val c = project.clips[i]
            val n = change(c.key)
            if (n != c.key) mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = c.copy(key = n) }) }
        }
    }
    if (color == null) keyMatteOn = false
}

/** One step change to the key's settings (a slider let go). */
fun EditorModel.editKey(change: (ChromaKey) -> ChromaKey) {
    val o = selectedOverlay
    when {
        o != null -> changeOverlay(o.id) { it.copy(key = it.key?.let(change)) }
        selectedStack != null -> changeStack { it.copy(key = it.key?.let(change)) }
        else -> {
            val i = selectedIndex ?: return
            val c = project.clips[i]
            val k = c.key ?: return
            val n = change(k)
            if (n != k) mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = c.copy(key = n) }) }
        }
    }
}

/** Show matte: the key's matte in black and white on the preview (white stays). Only the preview. */
var EditorModel.keyMatteOn: Boolean
    get() = KeyView.matte != null && KeyView.matte == keyTarget
    set(v) { KeyView.matte = if (v) keyTarget else null }

/** The eyedropper: every key is off in the preview while picking, so the screen itself shows under the finger. */
fun EditorModel.pickKeyColor() {
    KeyView.bypass = true
    keyPick = true
}

/** The color under the finger (null: picking stopped). */
fun EditorModel.pickedKeyColor(c: RGBA?) {
    keyPick = false
    KeyView.bypass = false
    c?.let { setKey(it) }
}

/** Leaving the Mask panel: the matte view and the eyedropper end (iOS maskPanelOpen didSet). */
fun EditorModel.endKeyViews() {
    KeyView.matte = null
    if (keyPick) { keyPick = false; KeyView.bypass = false }
}

/** Green / blue screen in the Mask panel (iOS MaskSheet keySection). */
@Composable
fun KeySection(model: EditorModel) {
    DisposableEffect(Unit) { onDispose { model.endKeyViews() } }
    val k = model.editedKey
    Text(loc("Chroma key"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.padding(top = 10.dp))
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        KeyPill("Off", k == null) { model.setKey(null) }
        KeyPill("Green", k?.screen == ChromaKey.Screen.green) { model.setKey(ChromaKey.green) }
        KeyPill("Blue", k?.screen == ChromaKey.Screen.blue) { model.setKey(ChromaKey.blue) }
        val picked = k?.screen == ChromaKey.Screen.picked
        Row(Modifier.background(if (picked || model.keyPick) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                .clickable { model.pickKeyColor() }.padding(horizontal = 14.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            if (k != null && picked) Box(Modifier.size(16.dp).background(Color(k.color.r.toFloat(), k.color.g.toFloat(), k.color.b.toFloat()), CircleShape)
                .border(1.5.dp, Color.White, CircleShape))
            val fg = if (picked || model.keyPick) Color.Black else Color.White
            Icon(Icons.Filled.Colorize, null, tint = fg, modifier = Modifier.size(18.dp))
            Text(loc("Pick"), color = fg, fontWeight = FontWeight.Bold, maxLines = 1)
        }
    }
    if (k == null) {
        Text(loc("Makes a green or blue screen see-through, so whatever is under it shows: the clips below, a layer under it, or the background. Pick any other color with the eyedropper."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 14.sp)
        return
    }
    val def = ChromaKey()
    KeyGroup("Key") {
        KeySlider("Strength", k.strength, def.strength) { v -> model.editKey { it.copy(strength = v) } }
        KeySlider("Softness", k.softness, def.softness) { v -> model.editKey { it.copy(softness = v) } }
        KeySlider("Spill removal", k.spill, def.spill) { v -> model.editKey { it.copy(spill = v) } }
    }
    KeyGroup("Edge") {
        KeySlider("Shrink / grow", k.edge, null, -1.0..1.0, center = true) { v -> model.editKey { it.copy(edge = v) } }
        KeySlider("Feather", k.feather, null) { v -> model.editKey { it.copy(feather = v) } }
        KeySlider("Fill holes", k.fillHoles, null) { v -> model.editKey { it.copy(fillHoles = v) } }
    }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Column(Modifier.weight(1f)) {
            Text(loc("Show matte"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp)
            Text(loc("White stays, black goes. Grey is see-through."), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        }
        Switch(model.keyMatteOn, { model.keyMatteOn = it },
               colors = SwitchDefaults.colors(checkedTrackColor = Theme.accent, checkedThumbColor = Color.Black))
    }
}

@Composable
private fun KeyPill(title: String, on: Boolean, action: () -> Unit) {
    Text(loc(title), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
         modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
             .clickable(onClick = action).padding(horizontal = 14.dp, vertical = 8.dp))
}

@Composable
private fun KeyGroup(title: String, content: @Composable () -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(loc(title).uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        content()
    }
}

/** A slider that changes the key live (one undo step); a double tap on it or its name goes back to the default. */
@Composable
private fun KeySlider(title: String, value: Double, def: Double?, range: ClosedFloatingPointRange<Double> = 0.0..1.0,
                      center: Boolean = false, set: (Double) -> Unit) {
    var live by remember(title, value) { mutableStateOf<Double?>(null) }
    val v = (live ?: value).let { if (center && kotlin.math.abs(it) < 0.04) 0.0 else it }
    Column {
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold,
                 modifier = Modifier.weight(1f).clickable(enabled = def != null) { def?.let(set) })
            Text(if (center && v > 0.005) "+${Math.round(v * 100)}" else "${Math.round(v * 100)}", color = Color.White, fontWeight = FontWeight.Bold)
        }
        SliderReset({ set(def ?: if (center) 0.0 else range.start) }) {
            LiveSlider(v, range, { live = it }) { n -> set(if (center && kotlin.math.abs(n) < 0.04) 0.0 else n) }
        }
    }
}
