// Ported from Bombocut/Editor/VoiceoverEdits.swift (iOS b0b0c78, AUD-02): the Voiceover button puts the editor into
// recording mode. The bottom bar becomes ✕, a hint, the big record button and the options; tapping record counts
// 3-2-1, plays the video from the playhead and records the mic. Tap again (or let the video end) and the take
// becomes a normal sound item, one undo step per take. The mode stays open for the next take until ✕.
package cz.krechler.bombocut.editor

import android.content.Context
import android.media.MediaRecorder
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Close
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Paths
import java.io.File
import java.util.UUID

data class VoiceoverState(
    val phase: Phase = Phase.Ready,
    /** Where the picture started playing for this take (timeline seconds). */
    val from: Double = 0.0,
    /** The video's sound off while recording (the speaker would leak into the mic). */
    val muteSound: Boolean = true,
    val countdownOn: Boolean = true,
) {
    sealed class Phase { data object Ready : Phase(); data class Countdown(val n: Int) : Phase(); data object Recording : Phase() }
    val busy: Boolean get() = phase != Phase.Ready
}

/** One take from the mic into Media/ (AAC in .m4a). */
class VoiceRecorder(context: Context) {
    val file: File = Paths.mediaFile("voice-" + UUID.randomUUID().toString().uppercase() + ".m4a")
    private val rec = (if (android.os.Build.VERSION.SDK_INT >= 31) MediaRecorder(context) else @Suppress("DEPRECATION") MediaRecorder()).apply {
        setAudioSource(MediaRecorder.AudioSource.MIC)
        setOutputFormat(MediaRecorder.OutputFormat.MPEG_4)
        setAudioEncoder(MediaRecorder.AudioEncoder.AAC)
        setAudioSamplingRate(48_000)
        setAudioEncodingBitRate(192_000)
        setOutputFile(file.path)
    }
    private var started = 0L

    fun start() { Paths.ensure(); rec.prepare(); rec.start(); started = System.nanoTime() }

    /** Stops; the take's length in seconds (null when nothing was recorded). */
    fun stop(): Double? = runCatching { rec.stop(); rec.release(); (System.nanoTime() - started) / 1e9 }.getOrNull()
}

/** The take as a sound item where the picture started ("Voice 1", "Voice 2"...), one undo step. */
fun EditorModel.addVoiceTake(file: String, from: Double, length: Double) {
    if (length < 0.2) return
    val n = project.audio.count { it.file.startsWith("voice-") } + 1
    val a = AudioItem(file = file, name = locf("Voice %lld", n), sourceDuration = length, start = from,
                      duration = minOf(length, maxOf(0.2, duration - from)))
    mutate { p -> p.copy(audio = p.audio + a) }
}

/** The bar that replaces the tools while the mode is open. */
@Composable
fun VoiceoverBar(state: VoiceoverState, close: () -> Unit, record: () -> Unit, set: (VoiceoverState) -> Unit) {
    Column(Modifier.fillMaxWidth().padding(horizontal = 14.dp, vertical = 6.dp), verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Row(Modifier.fillMaxWidth().height(64.dp), verticalAlignment = Alignment.CenterVertically) {
            Box(Modifier.size(44.dp).clickable(enabled = !state.busy, onClick = close), contentAlignment = Alignment.Center) {
                Icon(Icons.Filled.Close, loc("Close"), tint = Color.White)
            }
            Text(when (state.phase) {
                    VoiceoverState.Phase.Ready -> loc("Tap to record your voice over the video")
                    is VoiceoverState.Phase.Countdown -> loc("Get ready…")
                    VoiceoverState.Phase.Recording -> loc("Recording, tap to stop")
                 }, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, modifier = Modifier.weight(1f).padding(horizontal = 8.dp))
            // the big record button: a red dot, a red square while it records, the count while it counts
            Box(Modifier.size(60.dp).border(3.dp, Color.White, CircleShape).padding(6.dp)
                    .background(Color(0xFFF2453F), if (state.phase == VoiceoverState.Phase.Recording) RoundedCornerShape(8.dp) else CircleShape)
                    .clickable(onClick = record),
                contentAlignment = Alignment.Center) {
                (state.phase as? VoiceoverState.Phase.Countdown)?.let { Text("${it.n}", color = Color.White, fontWeight = FontWeight.Black, fontSize = 22.sp) }
            }
        }
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for ((label, on, flip) in listOf(
                Triple("Mute project sound", state.muteSound) { s: VoiceoverState -> s.copy(muteSound = !s.muteSound) },
                Triple("Countdown", state.countdownOn) { s: VoiceoverState -> s.copy(countdownOn = !s.countdownOn) })) {
                Text(loc(label), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, fontSize = 13.sp,
                     modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                         .clickable(enabled = !state.busy) { set(flip(state)) }.padding(horizontal = 12.dp, vertical = 6.dp))
            }
        }
    }
}
