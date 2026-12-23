// The Spin-That-Shit trigger on the 3D tab, ported from Bombocut/Editor/TransformEdits.swift (SpinTriggerPill,
// setSpinTrigger): on listens to the timeline's sound and spins the picture wherever "spin that shit" is said within
// what is picked, off takes the spins away. The spins themselves are in model/Spin.kt.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Cyclone
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.Transcriber
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SpinPhrase
import cz.krechler.bombocut.model.SpinTrigger
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch
import java.util.UUID

/** Listening for the phrase: one at a time, `item` is what gets the spins. */
object SpinListen {
    var progress by mutableStateOf<Double?>(null)
    var note by mutableStateOf<String?>(null)
    var item by mutableStateOf<UUID?>(null)
    var job: Job? = null
    private val scope = MainScope()
    fun run(block: suspend () -> Unit) { job = scope.launch { block() } }
    fun stop() { job?.cancel(); job = null; progress = null; note = null; item = null }
}

/** What gets the spins: the picked Stack, layer or clip. */
val EditorModel.spinItem: UUID?
    get() = selectedStackID ?: selectedOverlay?.let { o -> if (o.isAdjustment) return null else o.id } ?: selectedClipID?.takeIf { selectedIndex != null }

val EditorModel.spinTrigger: SpinTrigger?
    get() = selectedStack?.spinTrigger ?: selectedOverlay?.spinTrigger ?: selectedIndex?.let { project.clips[it].spinTrigger }

/** Timeline times of the phrase that fall on `id`, in its own time (clips: source seconds). */
fun Project.spinTimes(id: UUID, times: List<Double>): List<Double> {
    stacks.firstOrNull { it.id == id }?.let { s ->
        val (a, b) = stackTime(s) ?: return emptyList()
        return times.filter { it >= a - 0.01 && it < b }.map { it - a }
    }
    overlays.firstOrNull { it.id == id }?.let { o -> return times.filter { it >= o.start - 0.01 && it < o.end }.map { it - o.start } }
    val i = clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return emptyList()
    val c = clips[i]; val start = clipStarts[i]
    return times.filter { it >= start - 0.01 && it < start + c.duration }.map { c.retime.source(it - start) }
}

fun EditorModel.storeSpin(id: UUID, v: SpinTrigger?) {
    val n = project.let { p -> p.copy(stacks = p.stacks.map { if (it.id == id) it.copy(spinTrigger = v) else it },
                                      overlays = p.overlays.map { if (it.id == id) it.copy(spinTrigger = v) else it },
                                      clips = p.clips.map { if (it.id == id) it.copy(spinTrigger = v) else it }) }
    if (n != project) mutate { n }
}

fun EditorModel.setSpinTrigger(on: Boolean, context: android.content.Context, found: () -> Unit) {
    SpinListen.stop()
    val id = spinItem ?: return
    if (!on) { storeSpin(id, null); return }
    // what is picked right now gets the spins, even if the selection changes while listening
    val heard = project
    SpinListen.progress = 0.0
    SpinListen.item = id
    SpinListen.run {
        try {
            // captions already written: their words are what was said (no listening needed when they have it)
            var times = SpinPhrase.starts(heard.captionTracks.flatMap { it.words })
            if (times.isEmpty()) {
                val words = Transcriber.run(context, heard, language = "en") { p ->
                    SpinListen.progress = when (p) {
                        is Transcriber.Phase.Downloading -> p.fraction * 0.5
                        Transcriber.Phase.PreparingAudio -> 0.55
                        Transcriber.Phase.LoadingModel -> 0.65
                        is Transcriber.Phase.Listening -> 0.7 + p.fraction * 0.3
                    }
                }
                times = SpinPhrase.starts(words)
            }
            SpinListen.progress = null
            val own = heard.spinTimes(id, times)
            if (own.isEmpty()) { SpinListen.note = loc("Nobody says “spin that shit” here."); return@run }
            storeSpin(id, SpinTrigger(times = own))
            SpinListen.note = if (own.size == 1) loc("1 spin") else locf("%lld spins", own.size)
            found()
        } catch (e: CancellationException) {
            throw e
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "listening for the spin failed", e)
            SpinListen.progress = null
            SpinListen.note = loc("Could not listen to the sound.")
        }
    }
}

@Composable
fun SpinTriggerPill(model: EditorModel) {
    val context = LocalContext.current.applicationContext
    val haptic = LocalHapticFeedback.current
    val mine = SpinListen.item == null || SpinListen.item == model.spinItem
    val f = SpinListen.progress.takeIf { mine }
    val on = model.spinTrigger != null || f != null
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(Modifier.fillMaxWidth().height(46.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                .clickable {
                    haptic.performHapticFeedback(HapticFeedbackType.ContextClick)
                    model.setSpinTrigger(!on, context) { haptic.performHapticFeedback(HapticFeedbackType.Confirm) }
                }.padding(horizontal = 16.dp),
            verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            val ink = if (on) Color.Black else Color.White
            Icon(Icons.Filled.Cyclone, null, tint = ink, modifier = Modifier.size(18.dp))
            Text(loc("Spin-That-Shit trigger"), color = ink, fontWeight = FontWeight.Black, fontSize = 15.sp, maxLines = 1,
                 overflow = TextOverflow.Ellipsis, modifier = Modifier.weight(1f))
            if (f != null) LinearProgressIndicator({ f.toFloat() }, Modifier.width(54.dp), color = Color.Black, trackColor = Color.Black.copy(alpha = 0.2f))
            else Text(loc(if (on) "On" else "Off"), color = ink, fontWeight = FontWeight.Black, fontSize = 13.sp)
        }
        PanelNote(if (f != null) "Listening to the timeline…" else SpinListen.note?.takeIf { mine }
            ?: "Say “spin that shit” in the video: the picture spins for a second on every axis and lands where it was.")
    }
}
