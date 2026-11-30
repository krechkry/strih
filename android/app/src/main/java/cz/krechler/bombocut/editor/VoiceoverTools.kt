// Ported from Bombocut/Editor/VoiceoverEdits.swift (iOS 1.4, AUD-02): the Voiceover button puts the editor into
// recording mode. The bottom bar becomes ✕, a hint, the big record button and the options; record counts 3-2-1,
// plays the video from the playhead and records the mic. A red block grows on a sound row under the timeline. Tap
// again (or let the video end) and the take becomes a normal sound item "Voice n", one undo step per take. The mode
// stays open for the next take until ✕; a take over an existing sound lands on its own row.
package cz.krechler.bombocut.editor

import android.content.Context
import android.media.AudioManager
import android.os.Handler
import android.os.Looper
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.VoiceoverRecorder
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.VoiceoverTiming
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** Voiceover mode while the editor is open (null state: not in the mode). */
class VoiceUi {
    sealed class Phase { object Ready : Phase(); data class Countdown(val n: Int) : Phase(); object Recording : Phase() }
    data class State(
        val phase: Phase = Phase.Ready,
        /** Where the picture started playing for this take (timeline seconds). */
        val from: Double = 0.0,
        /** The video's sound off while recording (default without headphones: the speaker would leak in). */
        val muteSound: Boolean,
        val countdownOn: Boolean,
    ) {
        val recording: Boolean get() = phase == Phase.Recording
        val busy: Boolean get() = phase != Phase.Ready
    }
    var state by mutableStateOf<State?>(null)
    var recorder: VoiceoverRecorder? = null
    /** The take's live loudness, one value a buffer. */
    val levels = mutableStateListOf<Float>()
    /** One reading of the player: (timeline seconds, clock seconds). */
    var anchor: Pair<Double, Double>? = null
    var job: Job? = null
}

private const val countdownKey = "voiceoverCountdown"
private val voiceScope = MainScope()
private val main = Handler(Looper.getMainLooper())

/** The Voiceover button (the mic permission already given): enters the mode, nothing picked. */
fun EditorModel.openVoiceover(context: Context) {
    if (locked || project.clips.isEmpty()) return
    selectedClipID = null; selectedOverlayID = null; selectedAudioID = null; selectedCue = null
    val am = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    voiceUi.state = VoiceUi.State(muteSound = !VoiceoverRecorder.headphones(am),
                                  countdownOn = Defaults.store.bool(countdownKey) ?: true)
}

/** ✕: a take being recorded is kept, the normal sound comes back. */
fun EditorModel.closeVoiceover(preview: PreviewState) {
    if (voiceUi.state == null) return
    stopVoiceover(preview, keep = true)
    voiceUi.state = null
}

/** The big button: record, cancel the countdown, or stop. */
fun EditorModel.toggleVoiceover(preview: PreviewState) {
    val v = voiceUi.state ?: return
    when (v.phase) {
        VoiceUi.Phase.Ready -> beginVoiceover(preview)
        is VoiceUi.Phase.Countdown -> stopVoiceover(preview, keep = false)
        VoiceUi.Phase.Recording -> stopVoiceover(preview, keep = true)
    }
}

fun EditorModel.setVoiceoverMute(preview: PreviewState, on: Boolean) {
    val v = voiceUi.state ?: return
    voiceUi.state = v.copy(muteSound = on)
    if (v.recording) preview.player?.volume = if (on) 0f else 1f
}

fun EditorModel.setVoiceoverCountdown(on: Boolean) {
    val v = voiceUi.state ?: return
    voiceUi.state = v.copy(countdownOn = on)
    Defaults.store.set(countdownKey, on)
}

private fun EditorModel.beginVoiceover(preview: PreviewState) {
    val v = voiceUi.state ?: return
    if (v.phase != VoiceUi.Phase.Ready || project.clips.isEmpty()) return
    val rec = VoiceoverRecorder()
    val ui = voiceUi
    rec.onLevel = { l -> main.post { if (ui.state?.recording == true) ui.levels.add(l) } }
    // the mic taken away (a call, another app): keep what was recorded
    rec.onBroken = { main.post { if (ui.state?.busy == true) stopVoiceover(preview, keep = true) } }
    try { rec.start() } catch (e: Exception) {
        android.util.Log.w("Bombocut", "mic didn't start", e)
        runCatching { rec.cancel() }
        layerUi.note = loc("Could not start the microphone.")
        return
    }
    ui.recorder = rec
    ui.levels.clear()
    ui.anchor = null
    ui.state = v.copy(phase = if (v.countdownOn) VoiceUi.Phase.Countdown(3) else VoiceUi.Phase.Recording)
    ui.job = voiceScope.launch {
        if (v.countdownOn) for (n in listOf(3, 2, 1)) {
            ui.state = ui.state?.copy(phase = VoiceUi.Phase.Countdown(n)) ?: return@launch
            delay(1000)
        }
        if (ui.state == null || ui.recorder !== rec) return@launch
        val p = preview.player ?: return@launch
        // the preview may still be building (a change just before): the take starts once it can play
        var waited = 0
        while (p.playbackState == androidx.media3.common.Player.STATE_BUFFERING && waited < 15_000) { delay(50); waited += 50 }
        if (waited > 0) android.util.Log.i("Bombocut", "voiceover: waited $waited ms for the player (state ${p.playbackState})")
        if (ui.state == null || ui.recorder !== rec) return@launch
        // the mic writes from a moment before the picture moves; the pre-roll is skipped with the in point
        rec.arm()
        p.volume = if (ui.state?.muteSound == true) 0f else 1f
        // at the end it starts from 0, like Play does
        if (currentTime >= duration - 0.05) { preview.seek(0.0); currentTime = 0.0 }
        ui.state = ui.state?.copy(phase = VoiceUi.Phase.Recording, from = currentTime)
        if (!p.isPlaying) { if (p.playbackState == androidx.media3.common.Player.STATE_ENDED) p.seekTo(0); p.play() }
        android.util.Log.i("Bombocut", "voiceover: play from $currentTime, state ${p.playbackState}, playWhenReady ${p.playWhenReady}")
        // read the player's clock once it really moves (the first frames can take a moment)
        val startPos = p.currentPosition
        repeat(200) {
            if (p.isPlaying && p.currentPosition != startPos) {
                ui.anchor = p.currentPosition / 1000.0 to System.nanoTime() / 1e9
                android.util.Log.i("Bombocut", "voiceover: anchored at ${ui.anchor}")
                return@launch
            }
            delay(25)
        }
        android.util.Log.w("Bombocut", "voiceover: the player didn't move (state ${p.playbackState}, playing ${p.isPlaying}, error ${p.playerError?.message})")
    }
}

/** Playback stopped while recording (the end of the video, a tap on pause): the take ends there. */
fun EditorModel.voiceoverPlaybackStopped(preview: PreviewState) {
    if (voiceUi.state?.recording == true && voiceUi.anchor != null) stopVoiceover(preview, keep = true)
}

/** Ends the countdown or the take. `keep`: the take becomes a sound item (one undo step); else it's thrown away. */
fun EditorModel.stopVoiceover(preview: PreviewState, keep: Boolean) {
    val ui = voiceUi
    val v = ui.state ?: return
    ui.job?.cancel(); ui.job = null
    val wasRecording = v.recording
    ui.state = v.copy(phase = VoiceUi.Phase.Ready)
    val anchor = ui.anchor
    ui.anchor = null
    val rec = ui.recorder
    ui.recorder = null
    preview.player?.let { if (it.isPlaying) it.pause(); it.volume = 1f }
    ui.levels.clear()
    rec ?: return
    if (!keep || !wasRecording) { rec.cancel(); return }
    val take = rec.finish() ?: return
    android.util.Log.i("Bombocut", "voiceover: take ${take.duration} s, anchor $anchor")
    if (anchor == null) {
        take.file.delete()
        layerUi.note = loc("Could not line up the recording with the video.")
        return
    }
    val first = VoiceoverTiming.timeline(take.firstHeard, anchor.first, anchor.second)
    val spot = VoiceoverTiming.place(first, v.from, take.duration, duration)
    if (spot == null) { take.file.delete(); return }
    val item = AudioItem(file = take.file.name, name = locf("Voice %lld", VoiceoverTiming.nextNumber(project)),
                         sourceDuration = take.duration, inPoint = spot.inPoint, start = spot.start, duration = spot.duration)
    mutate { p -> p.copy(audio = p.audio + item) }
}

// MARK: UI

/** The bottom bar in voiceover mode (iOS VoiceoverBar). */
@Composable
fun VoiceoverBar(model: EditorModel, preview: PreviewState) {
    val st = model.voiceUi.state ?: return
    var menu by remember { mutableStateOf(false) }
    Row(Modifier.fillMaxWidth().padding(horizontal = 10.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(46.dp).background(Theme.panel2, CircleShape).clickable { model.closeVoiceover(preview) },
            contentAlignment = Alignment.Center) { Icon(Icons.Filled.Close, loc("Close"), tint = Color.White) }
        Text(loc(when (st.phase) {
            VoiceUi.Phase.Ready -> "Tap to record your voice over the video"
            is VoiceUi.Phase.Countdown -> "Get ready…"
            VoiceUi.Phase.Recording -> "Recording, tap to stop"
        }), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, textAlign = TextAlign.Center,
            maxLines = 2, modifier = Modifier.weight(1f))
        // the record button: a red dot, a red square while busy
        Box(Modifier.size(56.dp).border(3.dp, Color.White, CircleShape).clickable { model.toggleVoiceover(preview) }
            .semantics { contentDescription = loc(if (st.busy) "Stop" else "Record") }, contentAlignment = Alignment.Center) {
            if (st.busy) Box(Modifier.size(22.dp).background(Color.Red, RoundedCornerShape(5.dp)))
            else Box(Modifier.size(40.dp).background(Color.Red, CircleShape))
        }
        Box {
            Box(Modifier.size(46.dp).background(Theme.panel2, CircleShape).clickable { menu = true }
                .semantics { contentDescription = loc("Options") }, contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Tune, null, tint = Color.White)
            }
            DropdownMenu(menu, { menu = false }) {
                DropdownMenuItem(text = { Text((if (st.muteSound) "✓ " else "") + loc("Mute project sound")) },
                                 onClick = { menu = false; model.setVoiceoverMute(preview, !st.muteSound) })
                DropdownMenuItem(text = { Text((if (st.countdownOn) "✓ " else "") + loc("Countdown")) },
                                 onClick = { menu = false; model.setVoiceoverCountdown(!st.countdownOn) })
            }
        }
    }
}

/** Over the picture: 3-2-1, then a red REC with the take's length (iOS VoiceoverStatusView). */
@Composable
fun VoiceoverStatus(model: EditorModel, now: Double) {
    val st = model.voiceUi.state ?: return
    when (val ph = st.phase) {
        is VoiceUi.Phase.Countdown -> Text("${ph.n}", color = Color.White, fontSize = 96.sp, fontWeight = FontWeight.Black)
        VoiceUi.Phase.Recording -> Row(Modifier.background(Color.Black.copy(alpha = 0.75f), RoundedCornerShape(50))
            .padding(horizontal = 14.dp, vertical = 8.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            Box(Modifier.size(10.dp).background(Color.Red, CircleShape))
            Text("REC", color = Color.White, fontWeight = FontWeight.Black)
            Text(VoiceoverTiming.clock(now - st.from), color = Color.White, fontWeight = FontWeight.SemiBold)
        }
        else -> {}
    }
}

/** The take while it records: a red block on its own sound row, growing with the playhead, with the live level. */
@Composable
fun VoiceoverLiveBlock(model: EditorModel, x0: Dp, px: Float, y: Dp, height: Dp) {
    val st = model.voiceUi.state ?: return
    if (!st.recording) return
    val w = maxOf(4f, ((model.currentTime - st.from) * px).toFloat()).dp
    val levels = model.voiceUi.levels
    Box(Modifier.offset(x = x0 + (st.from * px).dp, y = y).size(w, height)
        .background(Color.Red.copy(alpha = 0.85f), RoundedCornerShape(5.dp))) {
        Canvas(Modifier.matchParentSize()) {
            if (levels.isEmpty()) return@Canvas
            val col = 1.5f * density
            val cols = maxOf(1, (size.width / col).toInt())
            for (c in 0 until cols) {
                val lo = c * levels.size / cols; val hi = maxOf(lo + 1, (c + 1) * levels.size / cols)
                var peak = 0f
                for (i in lo until minOf(hi, levels.size)) peak = maxOf(peak, levels[i])
                val h = maxOf(1f, peak * size.height * 0.7f)
                drawRect(Color.Black.copy(alpha = 0.45f), Offset(c * col, size.height - h), Size(col, h))
            }
        }
        Text("REC", color = Color.White, fontSize = 9.sp, fontWeight = FontWeight.Black, modifier = Modifier.padding(start = 5.dp).align(Alignment.CenterStart))
    }
}
