// Ported from Bombocut/Editor/MotionBlurSheet.swift + EditorModel setMotionBlur / setMotionBlurOn / setBlurDirection
// (iOS 1.4): Motion blur for the picked clip or Stack, on / off, Amount and direction, Apply to all clips.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.BlurDirection

/** What the panel shows: the picked Stack's or clip's setting (on, amount, direction). */
val EditorModel.editedBlur: Triple<Boolean, Double, BlurDirection>?
    get() {
        selectedStack?.let { return Triple(it.motionBlurOn, it.motionBlur, it.blurDirection) }
        val i = selectedIndex ?: return null
        val c = project.clips[i]
        return Triple(c.motionBlurOn, c.motionBlur, c.blurDirection)
    }

private fun EditorModel.editBlur(clip: (cz.krechler.bombocut.model.Clip) -> cz.krechler.bombocut.model.Clip,
                                 stack: (cz.krechler.bombocut.model.ClipStack) -> cz.krechler.bombocut.model.ClipStack) {
    if (selectedStack != null) { changeStack(stack); return }
    val i = selectedIndex ?: return
    val n = clip(project.clips[i])
    if (n == project.clips[i]) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = n }) }
}

fun EditorModel.setMotionBlurOn(on: Boolean) = editBlur({ it.copy(motionBlurOn = on) }, { it.copy(motionBlurOn = on) })
fun EditorModel.setMotionBlur(v: Double) = v.coerceIn(0.01, 1.0).let { a -> editBlur({ it.copy(motionBlur = a) }, { it.copy(motionBlur = a) }) }
fun EditorModel.setBlurDirection(d: BlurDirection) = editBlur({ it.copy(blurDirection = d) }, { it.copy(blurDirection = d) })

/** Apply to all clips (iOS ApplyRow .motionBlur): the picked clip's setting on every clip. */
fun EditorModel.applyMotionBlurAll() {
    val i = selectedIndex ?: return
    val c = project.clips[i]
    if (project.clips.all { it.motionBlurOn == c.motionBlurOn && it.motionBlur == c.motionBlur && it.blurDirection == c.blurDirection }) return
    mutate { p -> p.copy(clips = p.clips.map { it.copy(motionBlurOn = c.motionBlurOn, motionBlur = c.motionBlur, blurDirection = c.blurDirection) }) }
}

@Composable
fun MotionBlurSheet(model: EditorModel) {
    val (on, amount, dir) = model.editedBlur ?: return
    val stack = model.selectedStack != null
    var live by remember(model.selectedClipID, model.selectedStackID) { mutableStateOf<Double?>(null) }
    OnOffRow("Motion blur", isOn = on) { model.setMotionBlurOn(it) }
    Row(Modifier.padding(horizontal = 14.dp)) {
        Text(loc("Amount"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text("${Math.round((live ?: amount) * 100)}", color = Color.White, fontWeight = FontWeight.Bold)
    }
    if (on) BSlider(live ?: amount, 0.01..1.0, { live = it }) { live?.let { model.setMotionBlur(it) }; live = null }
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (d in BlurDirection.entries) {
            val sel = d == dir
            Text(loc(d.title), color = if (sel) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
                 modifier = Modifier.background(if (sel) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable { model.setBlurDirection(d) }.padding(horizontal = 14.dp, vertical = 8.dp))
        }
    }
    Text(loc(if (stack) "Smears whatever moves in all the stack's clips, and the stack's own moves (keyframes, AutoZoom, way in and out), like a slow camera shutter."
             else "Smears whatever moves, like a slow camera shutter."),
         color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    if (!stack) Row(horizontalArrangement = Arrangement.End, modifier = Modifier.fillMaxWidth()) {
        Text(loc("Apply to all"), color = Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { model.applyMotionBlurAll() }
                 .padding(horizontal = 14.dp, vertical = 8.dp))
    }
}
