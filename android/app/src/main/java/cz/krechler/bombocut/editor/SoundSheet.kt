// Ported from Bombocut/Editor/MotionBlurSheet.swift (AudioSheet, FadeSliders) and Sheets.swift (VolumeSheet): the panel
// of a sound, and the volume and fade rows a clip and a Stack share with it.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.VolumeOff
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material3.Icon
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
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.fmt
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.Fade
import cz.krechler.bombocut.model.Gain
import java.util.UUID
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** The longest fade a sound of this length can have: 5 s, never over half of it. */
fun longestFade(length: Double): Double = max(0.1, min(Fade.most, length / 2))

/** A sound's fades, one undo step; under 0.05 s is none (iOS setAudioFade). */
fun EditorModel.setAudioFade(id: UUID, fadeIn: Double? = null, fadeOut: Double? = null) = changeAudio(id) { a ->
    a.copy(fadeIn = if (fadeIn == null) a.fadeIn else fadeIn.takeIf { it >= 0.05 },
           fadeOut = if (fadeOut == null) a.fadeOut else fadeOut.takeIf { it >= 0.05 })
}

/** "Fade in" and "Fade out" of a sound, a clip or a Stack: a slider each, one undo step when it's let go (iOS). */
@Composable
fun FadeSliders(key: Any, fadeIn: Double, fadeOut: Double, length: Double, set: (fadeIn: Double?, fadeOut: Double?) -> Unit) {
    val most = longestFade(length)
    for ((title, saved, done) in listOf(Triple("Fade in", fadeIn) { v: Double -> set(v, null) },
                                        Triple("Fade out", fadeOut) { v: Double -> set(null, v) })) {
        var v by remember(key, title, saved) { mutableStateOf(saved) }
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(if (v < 0.05) loc("Off") else fmt("%.1f s", min(v, most)), color = Color.White, fontWeight = FontWeight.Bold)
        }
        SliderReset({ v = 0.0; done(0.0) }) { BSlider(min(v, most), 0.0..most, { v = it }, { done(v) }) }
    }
}

/** The speaker (mute and back to 0 dB), the volume in dB (left end silent, middle 0 dB, right end +32 dB, see Gain). */
@Composable
fun VolumeRow(key: Any, volume: Double, set: (Double) -> Unit) {
    var v by remember(key, volume) { mutableStateOf(volume) }
    Row(Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(14.dp)) {
        Icon(if (v < 0.01) Icons.AutoMirrored.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp, loc("Mute"), tint = Color.White,
             modifier = Modifier.clickable { v = if (v < 0.01) 1.0 else 0.0; set(v) }.size(28.dp))
        Box(Modifier.weight(1f)) {
            SliderReset({ v = 1.0; set(1.0) }) { BSlider(Gain.position(v), 0.0..1.0, { v = Gain.fromPosition(it) }, { set(v) }) }
        }
        Text(Gain.label(v), color = Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.End, modifier = Modifier.width(66.dp))
    }
}

/** The selected sound: volume, fades and speed (iOS AudioSheet). */
@Composable
fun SoundSheet(model: EditorModel) {
    val a = model.selectedAudio ?: return
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Filled.GraphicEq, null, tint = Color.White, modifier = Modifier.size(22.dp))
        Text(a.name, color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, maxLines = 1, overflow = TextOverflow.Ellipsis,
             modifier = Modifier.weight(1f))
        Text(Fmt.duration(a.duration), color = Theme.muted, fontWeight = FontWeight.Bold)
    }
    Text(loc("Volume"), color = Theme.muted, fontWeight = FontWeight.Bold)
    VolumeRow(a.id, a.volume) { v -> model.changeAudio(a.id) { it.copy(volume = v) } }
    FadeSliders(a.id, a.fadeIn ?: 0.0, a.fadeOut ?: 0.0, a.duration) { fin, fout -> model.setAudioFade(a.id, fin, fout) }
    SoundApplyRow(model, SoundApply.fade)
    // faster or slower, pitch kept (iOS speedRow)
    Text(loc("Speed"), color = Theme.muted, fontWeight = FontWeight.Bold)
    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        for (v in soundSpeeds) {
            val on = abs(a.speed - v) < 0.001
            Text(Fmt.speed(v), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 textAlign = TextAlign.Center, maxLines = 1,
                 modifier = Modifier.weight(1f).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable { model.setAudioSpeed(a.id, v) }.padding(vertical = 8.dp))
        }
    }
    Text(loc("Hold and slide the sound on the timeline to move it; drag its edges to trim."), color = Theme.muted,
         fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
}
