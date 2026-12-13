// Ported from Bombocut/Editor/AutotuneSheet.swift (iOS 29 to 29c): Autotune of a clip, a Stack (every clip in it) or
// a sound. On finds the key first (the project's music, else the voice), then the voice is made once into the same
// cleaned WAV as Speech (engine/SpeechCleanup), so the preview and the export play the same sound. Vocoder and Robo
// 0 to 100 %, the sound is made again when the finger lets go.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.AppLanguage
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.KeyDetect
import cz.krechler.bombocut.engine.SpeechCleanup
import cz.krechler.bombocut.engine.speechSource
import cz.krechler.bombocut.model.AutotuneFX
import cz.krechler.bombocut.model.MusicKey
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.SpeechFX
import kotlinx.coroutines.launch
import java.io.File

/** The first clip of the picked Stack (its speech settings stand for the Stack's). */
private val EditorModel.stackFirstClip get() =
    selectedStack?.clipIDs?.firstOrNull()?.let { id -> project.clips.firstOrNull { it.id == id } }

/** The picked voice's Autotune (a clip, a Stack's first clip, or a sound), null = off. */
val EditorModel.editedAutotune: AutotuneFX? get() {
    selectedAudio?.let { return it.speech?.autotune }
    val c = selectedIndex?.let { project.clips[it] } ?: stackFirstClip
    return c?.speech?.autotune
}

/** Something with a voice is picked (a clip that isn't a still, a Stack, a sound). */
val EditorModel.canAutotune: Boolean get() =
    selectedAudio != null || selectedStack != null || selectedIndex?.let { !project.clips[it].still } == true

/** Sets the picked voice's Autotune (null = off); its other speech settings stay. */
fun EditorModel.setAutotune(at: AutotuneFX?) {
    selectedAudio?.let { a -> setAudioSpeech((a.speech ?: SpeechFX()).copy(autotune = at)); return }
    val c = selectedIndex?.let { project.clips[it] } ?: stackFirstClip ?: return
    setSpeech((c.speech ?: SpeechFX()).copy(autotune = at))
}

/** Where Auto takes the key from (iOS autotuneKeySource). */
data class KeySource(val file: File, val from: Double, val seconds: Double, val music: Boolean)

/** The project's music when there is some (the longest other sound, not a tuned voice, 5 s or more), else the voice. */
fun EditorModel.autotuneKeySource(): KeySource? {
    val music = project.audio.filter { a -> !a.isOff && a.id != selectedAudioID && a.speech?.autotune == null && a.duration >= 5 }
        .maxByOrNull { it.duration }
    if (music != null) return KeySource(Paths.mediaFile(music.file), music.inPoint, music.duration * music.speed, true)
    selectedAudio?.let { return KeySource(Paths.mediaFile(it.file), it.inPoint, it.duration * it.speed, false) }
    val c = selectedIndex?.let { project.clips[it] } ?: stackFirstClip ?: return null
    return KeySource(Paths.mediaFile(c.mediaFile), c.inPoint, c.outPoint - c.inPoint, false)
}

/** The panel (iOS AutotuneSheet). */
@Composable
fun AutotuneSheet(model: EditorModel) {
    val czech = AppLanguage.current == "cs"
    val scope = rememberCoroutineScope()
    var finding by remember { mutableStateOf(false) }
    var dragVoc by remember { mutableStateOf<Double?>(null) }
    var dragRobo by remember { mutableStateOf<Double?>(null) }
    var keyMenu by remember { mutableStateOf(false) }
    val at = model.editedAutotune
    // reading the counter: the panel updates when the tuned sound is ready
    SpeechCleanup.made
    // a look every second as well: a sound nobody is making any more (the phone emptied the cache) is made again (iOS 1.4.1)
    androidx.compose.runtime.LaunchedEffect(Unit) { while (true) { kotlinx.coroutines.delay(1000); SpeechCleanup.process(model.project) } }

    fun turn(on: Boolean) {
        if (!on) { model.setAutotune(null); return }
        if (model.editedAutotune != null || finding) return
        val src = model.autotuneKeySource()
        val selection = listOf(model.selectedClipID, model.selectedStackID, model.selectedAudioID)
        finding = true
        scope.launch {
            val found = src?.let { s ->
                if (s.music) KeyDetect.keyOfMusicFile(s.file, from = s.from, seconds = s.seconds)
                else KeyDetect.keyOfVoiceFile(s.file, from = s.from, seconds = s.seconds)
            }
            finding = false
            // the selection moved on meanwhile: nothing to turn on
            if (selection != listOf(model.selectedClipID, model.selectedStackID, model.selectedAudioID)) return@launch
            model.setAutotune(AutotuneFX(found = found))
        }
    }

    fun autoTitle(a: AutotuneFX) = a.found?.let { locf("Auto · %@", it.title(czech)) } ?: loc("Auto")

    Row(verticalAlignment = Alignment.CenterVertically) {
        Text("Autotune", color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp, modifier = Modifier.weight(1f))
        val src = model.selectedAudio?.speechSource
            ?: (model.selectedIndex?.let { model.project.clips[it] } ?: model.stackFirstClip)?.speechSource
        if (at != null && src != null) {
            val working = SpeechCleanup.working(src)
            when {
                working != null -> Text("${Math.round(working * 100)} %", color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 13.sp)
                SpeechCleanup.failed(src) -> Text(loc("Could not make it"), color = Color(0xFFFF9F0A), fontWeight = FontWeight.Bold, fontSize = 13.sp)
                SpeechCleanup.ready(src) != null -> Text(loc("Ready"), color = Theme.accent, fontWeight = FontWeight.Bold, fontSize = 13.sp)
            }
        }
    }
    Card {
        OnOffRow("Autotune", "Every note of the voice snaps onto the key at once: the typical autotune sound. Add Vocoder or Robo for more.",
                 at != null || finding) { turn(it) }
    }
    if (finding && at == null) Row(verticalAlignment = Alignment.CenterVertically) {
        CircularProgressIndicator(Modifier.padding(end = 8.dp).heightIn(max = 16.dp), color = Theme.accent, strokeWidth = 2.dp)
        Text(loc("Finding the key…"), color = Theme.muted, fontWeight = FontWeight.Bold, fontSize = 14.sp)
    }
    if (at != null) {
        Card {
            Column(Modifier.padding(horizontal = 14.dp, vertical = 8.dp)) {
                Amount("Vocoder", "A synth plays your tuned notes, shaped by your voice.", dragVoc ?: at.vocoder, { dragVoc = it }) {
                    dragVoc?.let { v -> model.setAutotune(at.copy(vocoder = if (v < 0.02) 0.0 else v.coerceAtMost(1.0))) }; dragVoc = null
                }
                Amount("Robo", "Metallic robot voice.", dragRobo ?: at.robo, { dragRobo = it }) {
                    dragRobo?.let { v -> model.setAutotune(at.copy(robo = if (v < 0.02) 0.0 else v.coerceAtMost(1.0))) }; dragRobo = null
                }
            }
        }
        Card {
            Column(Modifier.padding(horizontal = 14.dp, vertical = 10.dp)) {
                Row(verticalAlignment = Alignment.CenterVertically) {
                    Text(loc("Song key"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                    Box {
                        Text((at.key?.title(czech) ?: autoTitle(at)) + "  ⌄", color = Color.White, fontWeight = FontWeight.Bold, fontSize = 14.sp,
                             modifier = Modifier.background(Theme.panel, RoundedCornerShape(18.dp)).clickable { keyMenu = true }
                                 .padding(horizontal = 14.dp, vertical = 8.dp))
                        DropdownMenu(keyMenu, { keyMenu = false }) {
                            DropdownMenuItem({ Text((if (at.key == null) "✓ " else "") + autoTitle(at)) }, {
                                keyMenu = false; model.setAutotune(at.copy(key = null))
                            })
                            HorizontalDivider()
                            for (k in MusicKey.all) DropdownMenuItem({ Text((if (at.key == k) "✓ " else "") + k.title(czech)) }, {
                                keyMenu = false; model.setAutotune(at.copy(key = k))
                            })
                        }
                    }
                }
                if (at.key == null)
                    Text(loc(if (model.autotuneKeySource()?.music == true) "Auto: found in the project's music."
                             else "Auto: found in the voice. Pick the key by hand if it sounds off."),
                         color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, modifier = Modifier.padding(top = 6.dp))
            }
        }
    }
    Text(loc("Works best on a voice on its own. Everything runs on your phone: the tuned voice is made once and kept, so playback and export play the same sound."),
         color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
}

@Composable
private fun Card(content: @Composable () -> Unit) {
    Column(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp)).padding(vertical = 6.dp)) { content() }
}

/** One 0 to 100 % slider with its caption (iOS amount). */
@Composable
private fun Amount(title: String, caption: String, value: Double, change: (Double) -> Unit, done: () -> Unit) {
    Column(Modifier.padding(vertical = 4.dp)) {
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text("${Math.round(value * 100)} %", color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(value, 0.0..1.0, change, done)
        Text(loc(caption), color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
    }
}
