// Ported from Bombocut/Editor/EditorModel.swift (setSpeech, setAudioSpeech, speechChange, SpeechWait, reverseAudio),
// MotionBlurSheet.swift (SpeechSheet) and SpeechWaitCard.swift (iOS 1.3.2). Speech for a clip or a sound: Remove
// noise with its strength, Apply to all; a change that needs new cleaned sound waits behind a card (Stop undoes it).
// Enhance voice and Audio Mix are iPhone-only: shown as a note when a project from the iPhone has them.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.AudioReverser
import cz.krechler.bombocut.engine.SpeechCleanup
import cz.krechler.bombocut.model.SpeechEdits
import cz.krechler.bombocut.model.SpeechFX
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch

/** What Speech keeps while the editor is open. */
class SpeechUi {
    /** A voice change being made: the cleaned sounds it waits for, and the undo depth right after the change. */
    data class Wait(val keys: Set<String>, val undoDepth: Int)
    var wait by mutableStateOf<Wait?>(null)
    /** Making the reversed copy of a sound. */
    var reversingAudio by mutableStateOf(false)
    var audioError by mutableStateOf<String?>(null)
}

/** Runs a speech change and, if it needs new cleaned sound, waits for it (iOS speechChange). */
private fun EditorModel.speechChange(change: () -> Unit) {
    val keysOf = { SpeechCleanup.missing(project).mapNotNull { cz.krechler.bombocut.model.SpeechMath.key(it) }.toSet() }
    val before = keysOf()
    change()
    val new = keysOf() - before
    if (new.isEmpty()) return
    speechUi.wait = SpeechUi.Wait(new, undoDepth)
    // starts right away (the editor also asks for whatever is missing when the project changes)
    SpeechCleanup.process(SpeechCleanup.missing(project))
}

/** Speech settings of the selected clip (the cleaned sound is made in the background). */
fun EditorModel.setSpeech(fx: SpeechFX) {
    val i = selectedIndex ?: return
    val c = project.clips[i]
    if (c.speech == SpeechEdits.stored(fx)) return
    speechChange { mutate { p -> SpeechEdits.setClip(p, c.id, fx) } }
}

/** Speech settings of the selected sound. */
fun EditorModel.setAudioSpeech(fx: SpeechFX) {
    val a = selectedAudio ?: return
    if (a.speech == SpeechEdits.stored(fx)) return
    speechChange { mutate { p -> SpeechEdits.setSound(p, a.id, fx) } }
}

/** Apply to: every clip (or every sound) gets the picked one's speech settings. */
fun EditorModel.speechToAll() {
    val a = selectedAudio
    if (a != null) { speechChange { mutate { p -> SpeechEdits.soundToAll(p, a.id, p.audio.map { it.id }.toSet()) } }; return }
    val i = selectedIndex ?: return
    val id = project.clips[i].id
    speechChange { mutate { p -> SpeechEdits.clipToAll(p, id, p.clips.map { it.id }.toSet()) } }
}

/** Every awaited sound is made (or failed, or isn't wanted any more). */
fun EditorModel.speechWaitDone(w: SpeechUi.Wait): Boolean {
    val wanted = SpeechCleanup.keys(project)
    return w.keys.all { k ->
        k !in SpeechCleanup.progress && (k in SpeechCleanup.failed || k !in wanted || SpeechCleanup.file(k)?.exists() == true)
    }
}

/** Stop: the change is undone (its work is dropped as nobody wants it any more). */
fun EditorModel.stopSpeechWait() {
    val w = speechUi.wait ?: return
    speechUi.wait = null
    if (undoDepth == w.undoDepth) undo()
    SpeechCleanup.process(emptyList())
}

private val reverseScope = MainScope()

/**
 * Reverse for a sound: the same stretch of it plays backwards (a reversed copy of the file stands in), or forwards
 * again. Its place, length, speed, fades and speech settings stay.
 */
fun EditorModel.reverseAudio() {
    val a = selectedAudio ?: return
    if (speechUi.reversingAudio || locked) return
    if (a.reverse != null) { mutate { p -> p.copy(audio = p.audio.map { if (it.id == a.id) SpeechEdits.forward(it) else it }) }; return }
    speechUi.reversingAudio = true
    speechUi.audioError = null
    reverseScope.launch {
        try {
            val (file, length) = AudioReverser.reverse(a.file)
            if (project.audio.none { it.id == a.id }) { cz.krechler.bombocut.model.Paths.mediaFile(file).delete(); return@launch }
            mutate { p -> p.copy(audio = p.audio.map { if (it.id == a.id) SpeechEdits.reversed(it, file, length) else it }) }
        } catch (e: kotlinx.coroutines.CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "reverse sound failed", e)
            speechUi.audioError = e.message ?: loc("This file has no sound.")
        } finally {
            speechUi.reversingAudio = false
        }
    }
}

/** The Speech panel for the picked clip or sound (iOS SpeechSheet). */
@Composable
fun SpeechSheet(model: EditorModel) {
    val sound = model.selectedAudio
    val clip = if (sound == null) model.selectedIndex?.let { model.project.clips[it] } else null
    if (sound == null && clip == null) return
    val fx = sound?.speech ?: clip?.speech ?: SpeechFX()
    fun set(f: SpeechFX) { if (sound != null) model.setAudioSpeech(f) else model.setSpeech(f) }
    Row(verticalAlignment = Alignment.CenterVertically) {
        Text(loc("Speech"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 20.sp, modifier = Modifier.weight(1f))
        val key = if (sound != null) SpeechCleanup.key(sound) else SpeechCleanup.key(clip!!)
        val working = key?.let { SpeechCleanup.progress[it] }
        val ready = (if (sound != null) SpeechCleanup.readyFile(sound) else SpeechCleanup.readyFile(clip!!)) != null
        when {
            working != null -> Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                CircularProgressIndicator(Modifier.size(16.dp), color = Theme.accent, strokeWidth = 2.dp)
                Text("${(working * 100).toInt()} %", color = Theme.muted, fontWeight = FontWeight.Bold)
            }
            key != null && key in SpeechCleanup.failed -> Text(loc("Could not clean up"), color = Color(0xFFFF9F0A), fontWeight = FontWeight.Bold, fontSize = 13.sp)
            ready -> Text(loc("Ready"), color = Theme.accent, fontWeight = FontWeight.Bold, fontSize = 13.sp)
        }
    }
    // Remove noise, its strength while on (set when the finger lifts)
    Column(Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp)).padding(vertical = 8.dp)) {
        OnOffRow("Remove noise", "Wind, traffic, hum and room echo out, the voice stays.", fx.denoise > 0.001) { on ->
            set(fx.copy(denoise = if (on) 1.0 else 0.0))
        }
        if (fx.denoise > 0.001) {
            var strength by remember(fx.denoise) { mutableStateOf(fx.denoise) }
            Row(Modifier.padding(horizontal = 14.dp)) {
                Text(loc("Strength"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
                Text("${Math.round(strength * 100)} %", color = Color.White, fontWeight = FontWeight.Bold)
            }
            Box(Modifier.padding(horizontal = 14.dp)) {
                BSlider(strength, 0.1..1.0, { strength = it }, { set(fx.copy(denoise = strength)) })
            }
        }
    }
    // from the iPhone: kept in the project, not made here
    if (fx.restore > 0.001 || fx.mix != null) {
        Text(loc("Enhance voice and Audio Mix work on iPhone only. They stay in the project: the iPhone still plays them, Android plays the sound without them."),
             color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
    }
    Text(loc("Everything runs on your phone. The cleaned sound is made once and kept, so playback and export use it right away."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
    val others = if (sound != null) model.project.audio.size > 1 else model.project.clips.count { !it.still } > 1
    if (others) {
        Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        Text(loc(if (sound != null) "All sounds" else "All clips"), color = Color.White, fontWeight = FontWeight.Bold,
             textAlign = TextAlign.Center,
             modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(50))
                 .clickable { model.speechToAll() }.padding(vertical = 10.dp))
    }
}

/**
 * While a voice change you just made is being made: the editor waits. Nothing behind the card takes touches; Stop
 * undoes the change. Closes by itself when the sound is ready (iOS SpeechWaitCard).
 */
@Composable
fun SpeechWaitCard(model: EditorModel) {
    val w = model.speechUi.wait ?: return
    val progress = SpeechCleanup.progress
    val share = if (w.keys.isEmpty()) 1.0 else minOf(1.0, w.keys.sumOf { progress[it] ?: 1.0 } / w.keys.size)
    val left = w.keys.count { it in progress }
    LaunchedEffect(w, progress, SpeechCleanup.failed, SpeechCleanup.made) {
        if (model.speechUi.wait == w && model.speechWaitDone(w)) model.speechUi.wait = null
    }
    Box(
        Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f))
            .clickable(remember { MutableInteractionSource() }, null) {},
        contentAlignment = Alignment.Center,
    ) {
        Column(
            Modifier.widthIn(max = 320.dp).padding(16.dp).background(Theme.panel, RoundedCornerShape(24.dp)).padding(20.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            CircularProgressIndicator(color = Theme.accent)
            Text(loc("Working on the voice"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 17.sp)
            if (w.keys.size > 1) Text(locf("%lld of %lld sounds left", left, w.keys.size), color = Theme.muted, fontWeight = FontWeight.SemiBold)
            LinearProgressIndicator(progress = { share.toFloat() }, modifier = Modifier.fillMaxWidth(), color = Theme.accent, trackColor = Theme.panel2)
            Text(loc("It runs right on your phone. Playback and editing wait until it's done."), color = Theme.muted,
                 fontWeight = FontWeight.SemiBold, fontSize = 13.sp, textAlign = TextAlign.Center)
            Text(loc("Stop"), color = Color.White, fontWeight = FontWeight.Bold, textAlign = TextAlign.Center,
                 modifier = Modifier.fillMaxWidth().height(44.dp).background(Theme.panel2, RoundedCornerShape(50))
                     .clickable { model.stopSpeechWait() }.padding(top = 11.dp))
        }
    }
}
