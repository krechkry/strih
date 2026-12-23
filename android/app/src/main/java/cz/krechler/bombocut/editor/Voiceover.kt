// Ported from Bombocut/Editor/VoiceoverEdits.swift (iOS b0b0c78, AUD-02): the Voiceover button puts the editor into
// recording mode. The bottom bar becomes ✕, a hint, the big record button and the options; tapping record counts
// 3-2-1, plays the video from the playhead and records the mic. A red block grows on a sound row under the timeline
// while it records. Tap again (or let the video end) and the take becomes a normal sound item, one undo step per take.
// The mode stays open for the next take until ✕; a take over an existing sound lands on its own row.
package cz.krechler.bombocut.editor

import android.content.Context
import android.media.AudioAttributes
import android.media.AudioFocusRequest
import android.media.AudioManager
import android.view.HapticFeedbackConstants
import android.view.View
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.wrapContentSize
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Check
import androidx.compose.material.icons.filled.Close
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shadow
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.media3.common.Player
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.VoiceRecorder
import cz.krechler.bombocut.engine.VoiceoverTiming
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Defaults
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/** What the bar, the timeline and the picture draw (EditorModel.voiceover; null when the mode is closed). */
data class VoiceoverState(
    val phase: Phase = Phase.Ready,
    /** Where the picture started playing for this take (timeline seconds). */
    val from: Double = 0.0,
    /** The video's sound off while recording (default when there are no headphones: the speaker would leak in). */
    val muteSound: Boolean = true,
    val countdownOn: Boolean = true,
) {
    sealed class Phase { data object Ready : Phase(); data class Countdown(val n: Int) : Phase(); data object Recording : Phase() }
    val recording: Boolean get() = phase == Phase.Recording
    val busy: Boolean get() = phase != Phase.Ready
}

/** The countdown switch, remembered (iOS voiceoverCountdown). */
var voiceoverCountdown: Boolean
    get() = Defaults.store.bool("voiceoverCountdown") ?: true
    set(v) = Defaults.store.set("voiceoverCountdown", v)

/** A take as a sound item ("Voice 1", "Voice 2"...), one undo step. False: too short to be a take. */
fun EditorModel.addVoiceTake(file: String, length: Double, firstTimeline: Double, from: Double): Boolean {
    val spot = VoiceoverTiming.place(firstTimeline, from, length, duration) ?: return false
    // (takes recorded before 1.5.2 are named "voice-")
    val n = project.audio.count { it.file.startsWith("voice") } + 1
    val a = AudioItem(file = file, name = locf("Voice %lld", n), sourceDuration = length, start = spot.start,
                      duration = spot.duration, inPoint = spot.inPoint)
    mutate { p -> p.copy(audio = p.audio + a) }
    return true
}

/** The mode's workings: the mic, the countdown and the player's clock. One per open editor. */
class VoiceoverControl(private val context: Context, private val view: View, private val model: EditorModel,
                       private val preview: PreviewState, private val scope: CoroutineScope) {
    private var recorder: VoiceRecorder? = null
    private var anchor: VoiceoverTiming.Anchor? = null
    private var job: Job? = null
    private val sound = context.getSystemService(Context.AUDIO_SERVICE) as AudioManager
    /** A call or another app's sound ends the take (what was recorded stays). */
    private val focus = AudioFocusRequest.Builder(AudioManager.AUDIOFOCUS_GAIN)
        .setAudioAttributes(AudioAttributes.Builder().setUsage(AudioAttributes.USAGE_MEDIA).setContentType(AudioAttributes.CONTENT_TYPE_MOVIE).build())
        .setWillPauseWhenDucked(false)
        .setOnAudioFocusChangeListener { change -> if (change == AudioManager.AUDIOFOCUS_LOSS || change == AudioManager.AUDIOFOCUS_LOSS_TRANSIENT) stop(keep = true) }
        .build()

    val busy: Boolean get() = model.voiceover?.busy == true

    /** The Voiceover button, once the mic is allowed. */
    fun open() {
        preview.player?.pause()
        model.selectedClipID = null; model.selectedStackID = null; model.selectOverlay(null); model.selectAudio(null); model.selectedCue = null
        model.voiceover = VoiceoverState(muteSound = !VoiceRecorder.headphones(context), countdownOn = voiceoverCountdown)
        // (the player taking the sound for itself would end the take)
        cz.krechler.bombocut.engine.AudioMix.lend(preview.player, true)
        sound.requestAudioFocus(focus)
    }

    /** ✕: a take being recorded is kept, the normal sound comes back. */
    fun close() {
        if (model.voiceover == null) return
        stop(keep = true)
        model.voiceover = null
        sound.abandonAudioFocusRequest(focus)
        cz.krechler.bombocut.engine.AudioMix.lend(preview.player, false)
    }

    /** The big button: record, cancel the countdown, or stop. */
    fun toggle() {
        when (model.voiceover?.phase ?: return) {
            VoiceoverState.Phase.Ready -> begin()
            is VoiceoverState.Phase.Countdown -> stop(keep = false)
            VoiceoverState.Phase.Recording -> stop(keep = true)
        }
    }

    fun setMute(on: Boolean) {
        model.voiceover = model.voiceover?.copy(muteSound = on)
        if (model.voiceover?.recording == true) preview.player?.volume = if (on) 0f else 1f
    }

    fun setCountdown(on: Boolean) { model.voiceover = model.voiceover?.copy(countdownOn = on); voiceoverCountdown = on }

    private fun phase(p: VoiceoverState.Phase) { model.voiceover = model.voiceover?.copy(phase = p) }

    private fun begin() {
        val v = model.voiceover ?: return
        if (v.busy || model.project.clips.isEmpty()) return
        preview.player?.pause()
        val rec = VoiceRecorder(context)
        rec.onLevel = { l -> if (recorder === rec && model.voiceover?.recording == true) model.voiceLevels.add(l) }
        // the mic gone: keep what was recorded
        rec.onBroken = { if (recorder === rec) stop(keep = true) }
        // another app may have taken the sound since the mode opened
        sound.requestAudioFocus(focus)
        try { rec.start() } catch (e: Exception) {
            android.util.Log.w("Bombocut", "voiceover: the mic did not start", e)
            rec.cancel(); model.toast(loc("Could not start the microphone.")); return
        }
        recorder = rec; model.voiceLevels.clear(); anchor = null
        phase(if (v.countdownOn) VoiceoverState.Phase.Countdown(3) else VoiceoverState.Phase.Recording)
        job = scope.launch {
            if (v.countdownOn) for (n in 3 downTo 1) {
                phase(VoiceoverState.Phase.Countdown(n))
                view.performHapticFeedback(HapticFeedbackConstants.CLOCK_TICK)
                delay(1000)
            }
            if (model.voiceover == null || recorder !== rec) return@launch
            view.performHapticFeedback(HapticFeedbackConstants.LONG_PRESS)
            // the mic writes from a moment before the picture moves; the pre-roll is skipped with the in point
            rec.arm()
            val p = preview.player
            // at the very end Play starts over
            val from = if (p?.playbackState == Player.STATE_ENDED) 0.0 else model.currentTime
            model.voiceover = model.voiceover?.copy(phase = VoiceoverState.Phase.Recording, from = from)
            p?.volume = if (model.voiceover?.muteSound == true) 0f else 1f
            if (p?.isPlaying == false) preview.toggle()
            readClock(from)
        }
    }

    /** The player's clock once it really moves (the first frames can take a moment); its first readings still settle,
     *  so the one two seconds in is what counts. */
    private suspend fun readClock(from: Double) {
        var moved = 0L
        for (i in 0 until 400) {
            val p = preview.player ?: return
            val at = p.currentPosition / 1000.0; val clock = System.nanoTime()
            if (p.isPlaying && at > from + 0.02) {
                anchor = VoiceoverTiming.Anchor(at, clock / 1e9)
                if (moved == 0L) moved = clock
                if (clock - moved > 2_000_000_000L) return
            }
            delay(25)
        }
    }

    /** Playback stopped while recording (the end of the video, Pause): the take ends there. */
    fun playbackStopped() {
        if (model.voiceover?.recording != true) return
        val p = preview.player
        // a picture that only waits for its next frames goes on by itself
        if (p != null && p.playWhenReady && p.playbackState == Player.STATE_BUFFERING) return
        stop(keep = true)
    }

    /** Ends the countdown or the take. `keep`: the take becomes a sound item (one undo step); else it's thrown away. */
    fun stop(keep: Boolean) {
        val v = model.voiceover ?: return
        if (!v.busy) return
        job?.cancel(); job = null
        phase(VoiceoverState.Phase.Ready)
        val at = anchor; anchor = null
        val rec = recorder; recorder = null
        if (preview.player?.isPlaying == true) preview.player?.pause()
        preview.player?.volume = 1f
        model.voiceLevels.clear()
        if (rec == null) return
        if (!keep || !v.recording) { rec.cancel(); return }
        val take = rec.finish() ?: return
        if (at == null) { take.file.delete(); model.toast(loc("Could not line up the recording with the video.")); return }
        val first = VoiceoverTiming.timeline(take.firstHeard, at)
        android.util.Log.i("Bombocut", "voiceover: ${take.duration} s, first sample at $first, the picture from ${v.from}")
        if (model.addVoiceTake(take.file.name, take.duration, first, v.from)) view.performHapticFeedback(
            if (android.os.Build.VERSION.SDK_INT >= 30) HapticFeedbackConstants.CONFIRM else HapticFeedbackConstants.LONG_PRESS)
        else take.file.delete()   // too short to be a take
    }
}

/** Watches what ends a take by itself: the video's end, leaving the app, closing the editor. */
@Composable
fun VoiceoverWatch(voice: VoiceoverControl, preview: PreviewState) {
    LaunchedEffect(preview.playing) { if (!preview.playing) voice.playbackStopped() }
    val owner = LocalLifecycleOwner.current
    DisposableEffect(voice, owner) {
        var left = false
        val o = LifecycleEventObserver { _, e ->
            if (e == Lifecycle.Event.ON_PAUSE && voice.busy) { voice.stop(keep = true); left = true }
            // the player got the take while its picture was going away and then waited for frames forever: built again
            else if (e == Lifecycle.Event.ON_RESUME && left) { left = false; preview.rebuild++ }
        }
        owner.lifecycle.addObserver(o)
        onDispose { owner.lifecycle.removeObserver(o); voice.close() }
    }
}

// MARK: UI

/** The bar that replaces the tools while the mode is open. */
@Composable
fun VoiceoverBar(state: VoiceoverState, voice: VoiceoverControl) {
    Row(Modifier.fillMaxWidth().height(76.dp).padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Box(Modifier.size(44.dp).background(Theme.panel2, CircleShape).clip(CircleShape).clickable { voice.close() }, contentAlignment = Alignment.Center) {
            Icon(Icons.Filled.Close, loc("Close"), tint = Color.White, modifier = Modifier.size(20.dp))
        }
        Text(when (state.phase) {
                VoiceoverState.Phase.Ready -> loc("Tap to record your voice over the video")
                is VoiceoverState.Phase.Countdown -> loc("Get ready…")
                VoiceoverState.Phase.Recording -> loc("Recording, tap to stop")
             }, color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, textAlign = TextAlign.Center, maxLines = 2,
             modifier = Modifier.weight(1f))
        // the big record button: a red dot, a red square while it's busy
        val label = loc(if (state.busy) "Stop" else "Record")
        Box(Modifier.size(56.dp).clip(CircleShape).clickable { voice.toggle() }.semantics { contentDescription = label }, contentAlignment = Alignment.Center) {
            Box(Modifier.size(54.dp).border(3.dp, Color.White, CircleShape))
            Box(if (state.busy) Modifier.size(22.dp).background(RecordRed, RoundedCornerShape(5.dp)) else Modifier.size(40.dp).background(RecordRed, CircleShape))
        }
        Box {
            var menu by remember { mutableStateOf(false) }
            Box(Modifier.size(44.dp).background(Theme.panel2, CircleShape).clip(CircleShape).clickable { menu = true }, contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Tune, loc("Options"), tint = Color.White, modifier = Modifier.size(20.dp))
            }
            DropdownMenu(menu, { menu = false }) {
                for ((text, on, set) in listOf(Triple("Mute project sound", state.muteSound, voice::setMute),
                                               Triple("Countdown", state.countdownOn, voice::setCountdown)))
                    DropdownMenuItem({ Text(loc(text)) }, { menu = false; set(!on) },
                                     leadingIcon = { if (on) Icon(Icons.Filled.Check, null, tint = Theme.accent) })
            }
        }
    }
}

private val RecordRed = Color(0xFFFF3B30)

/** The take while it records: a red block on its own sound row, growing with the playhead, with the live level. */
@Composable
fun VoiceoverLiveRow(model: EditorModel, px: Float, y: Dp, height: Dp) {
    val v = model.voiceover?.takeIf { it.recording } ?: return
    val w = maxOf(4f, (model.currentTime - v.from).coerceAtLeast(0.0).toFloat() * px).dp
    Box(Modifier.wrapContentSize(Alignment.TopStart, unbounded = true).offset(x = (v.from * px).dp, y = y).size(w, height).clip(RoundedCornerShape(5.dp)).background(RecordRed.copy(alpha = 0.85f))) {
        Canvas(Modifier.matchParentSize()) {
            model.currentTime   // (the levels are a plain list: drawn again with the playhead)
            val levels = model.voiceLevels
            if (levels.isEmpty()) return@Canvas
            val col = 1.5.dp.toPx(); val cols = maxOf(1, (size.width / col).toInt())
            for (c in 0 until cols) {
                val lo = (c.toLong() * levels.size / cols).toInt(); val hi = maxOf(lo + 1, ((c + 1L) * levels.size / cols).toInt())
                var peak = 0f
                for (k in lo until minOf(hi, levels.size)) peak = maxOf(peak, levels[k])
                val h = maxOf(1.dp.toPx(), peak * size.height * 0.7f)
                drawRect(Color.Black.copy(alpha = 0.45f), Offset(c * col, size.height - h), Size(col, h))
            }
        }
        Row(Modifier.wrapContentSize(Alignment.TopStart, unbounded = true).height(height).padding(horizontal = 5.dp), verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp)) {
            Icon(Icons.Filled.Mic, null, tint = Color.White, modifier = Modifier.size(11.dp))
            Text("REC", color = Color.White, fontWeight = FontWeight.Black, fontSize = 9.sp, maxLines = 1, softWrap = false)
        }
    }
}

/** Over the picture: 3-2-1, then a red REC with the take's length. */
@Composable
fun VoiceoverStatusView(model: EditorModel, modifier: Modifier = Modifier) {
    val state = model.voiceover ?: return
    when (val p = state.phase) {
        VoiceoverState.Phase.Ready -> {}
        is VoiceoverState.Phase.Countdown ->
            Text("${p.n}", color = Color.White, fontSize = 96.sp, fontWeight = FontWeight.Black, modifier = modifier,
                 style = TextStyle(shadow = Shadow(Color.Black.copy(alpha = 0.5f), Offset.Zero, 24f)))
        VoiceoverState.Phase.Recording ->
            Row(modifier.background(Color.Black.copy(alpha = 0.75f), CircleShape).padding(horizontal = 14.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                Box(Modifier.size(10.dp).background(RecordRed, CircleShape))
                Text("REC", color = Color.White, fontWeight = FontWeight.Black, fontSize = 15.sp)
                Text(voiceoverClock(model.currentTime - state.from), color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 15.sp,
                     style = TextStyle(fontFeatureSettings = "tnum"))
            }
    }
}

fun voiceoverClock(s: Double): String { val t = maxOf(0.0, s).toInt(); return "%d:%02d".format(java.util.Locale.US, t / 60, t % 60) }
