// Ported from Bombocut/Editor/MotionBlurSheet.swift SpeechSheet + EditorModel.setSpeech / setAudioSpeech (iOS 1.4):
// Remove noise with its strength for a clip, a Stack (every clip in it) or a sound item. Android has no Enhance voice
// (the Sidon model) and no Apple Audio Mix: those settings stay on the clip untouched when the project comes from iOS.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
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
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.SpeechCleanup
import cz.krechler.bombocut.engine.speechSource
import cz.krechler.bombocut.model.SpeechFX

/** Speech settings of the picked clip (a Stack: every clip in it). Off is stored as nothing, like iOS. */
fun EditorModel.setSpeech(fx: SpeechFX) {
    val v = fx.takeIf { it.isActive }
    selectedStack?.let { st ->
        val ids = st.clipIDs.toSet()
        if (project.clips.none { it.id in ids && it.speech != v }) return
        mutate { p -> p.copy(clips = p.clips.map { if (it.id in ids) it.copy(speech = v) else it }) }
        return
    }
    val i = selectedIndex ?: return
    if (project.clips[i].speech == v) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(speech = v) }) }
}

/** Apply to all: the same speech settings on every clip with sound. */
fun EditorModel.setSpeechAll(fx: SpeechFX) {
    val v = fx.takeIf { it.isActive }
    if (project.clips.none { !it.still && it.speech != v }) return
    mutate { p -> p.copy(clips = p.clips.map { if (it.still) it else it.copy(speech = v) }) }
}

fun EditorModel.setAudioSpeech(fx: SpeechFX) {
    val id = selectedAudioID ?: return
    val v = fx.takeIf { it.isActive }
    if (project.audio.firstOrNull { it.id == id }?.speech == v) return
    changeAudio(id) { it.copy(speech = v) }
}

/** The panel (iOS SpeechSheet): Remove noise on / off and its strength, what is being made, Apply to all. */
@Composable
fun SpeechSheet(model: EditorModel) {
    val audio = model.selectedAudio
    val stackFirst = model.selectedStack?.clipIDs?.firstOrNull()?.let { id -> model.project.clips.firstOrNull { it.id == id } }
    val clip = model.selectedIndex?.let { model.project.clips[it] } ?: stackFirst
    val fx = audio?.let { it.speech ?: SpeechFX() } ?: clip?.let { it.speech ?: SpeechFX() } ?: return
    val src = audio?.speechSource ?: clip?.speechSource
    fun set(f: SpeechFX) { if (audio != null) model.setAudioSpeech(f) else model.setSpeech(f) }
    var strength by remember(audio?.id, clip?.id) { mutableStateOf<Double?>(null) }
    // reading the counter: the panel updates when a cleaned sound is ready
    SpeechCleanup.made
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Speech"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp, modifier = Modifier.weight(1f))
        val working = SpeechCleanup.working(src)
        val status = when {
            src == null -> null
            working != null -> cz.krechler.bombocut.app.locf("Cleaning… %lld %%", Math.round(working * 100))
            SpeechCleanup.ready(src) != null -> loc("Ready")
            SpeechCleanup.failed(src) -> loc("Couldn't clean this sound.")
            else -> loc("Waiting…")
        }
        status?.let { Text(it, color = if (working == null && SpeechCleanup.ready(src) != null) Theme.accent else Theme.muted, fontWeight = FontWeight.Bold, fontSize = 13.sp) }
    }
    Column(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp)).padding(vertical = 6.dp)) {
        OnOffRow("Remove noise", "Wind, traffic, hum and room echo out, the voice stays.", fx.denoise > 0.001) { on ->
            set(fx.copy(denoise = if (on) 1.0 else 0.0))
        }
        if (fx.denoise > 0.001) {
            Row(Modifier.padding(horizontal = 14.dp)) {
                Text(loc("Strength"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                Text("${Math.round((strength ?: fx.denoise) * 100)} %", color = Color.White, fontWeight = FontWeight.Bold)
            }
            Row(Modifier.padding(horizontal = 8.dp)) {
                BSlider(strength ?: fx.denoise, 0.1..1.0, { strength = it }) {
                    strength?.let { set(fx.copy(denoise = it)) }; strength = null
                }
            }
        }
    }
    if (fx.restore > 0.001 || fx.mix != null)
        Text(loc("Enhance voice and Audio Mix from the iPhone stay on the clip, Android plays it without them."),
             color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    Text(loc("Everything runs on your phone. The cleaned sound is made once and kept, so playback and export use it right away."),
         color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    when {
        audio != null -> {}
        model.selectedStack != null -> Text(loc("Goes to every clip in the stack."), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        else -> Row(horizontalArrangement = Arrangement.End, modifier = Modifier.fillMaxWidth()) {
            Text(loc("Apply to all"), color = Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { model.setSpeechAll(fx) }
                     .padding(horizontal = 14.dp, vertical = 8.dp))
        }
    }
}
