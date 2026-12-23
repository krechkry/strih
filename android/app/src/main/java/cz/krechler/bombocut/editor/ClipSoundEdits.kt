// Ported from Bombocut/Editor/EditorModel.swift extractClipAudio and StackEdits.swift extractStackAudio: Sound from video,
// the clip's own sound (or that of every clip in the Stack) on the sound lane right under it, the clip muted.
package cz.krechler.bombocut.editor

import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.engine.ClipSound
import cz.krechler.bombocut.engine.CompositionBuilder
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.UUID

/**
 * A clip's sound as a sound item starting at `start`, with the clip's Speech settings. Android plays it straight from the
 * clip's file (Media3 drops the picture); a clip with a speed curve needs `retimed`, its sound already written along the
 * curve (null: not made).
 */
fun clipSoundItem(c: Clip, start: Double, volume: Double, retimed: Pair<String, Double>?): AudioItem? {
    val speech = c.speech?.takeIf { it.isActive }
    if (!c.hasCurve) return AudioItem(file = c.mediaFile, name = loc("Clip sound"), sourceDuration = c.sourceDuration, inPoint = c.inPoint,
                                      start = start, duration = c.duration, speed = c.rate, volume = volume, speech = speech)
    val (file, length) = retimed ?: return null
    return AudioItem(file = file, name = loc("Clip sound"), sourceDuration = length, start = start, duration = minOf(length, c.duration),
                     volume = volume, speech = speech)
}

/** The picked clip's sound out onto the lane. `retimed`: the sounds of clips with a speed curve, by clip. */
fun EditorModel.soundFromVideo(retimed: Map<UUID, Pair<String, Double>> = emptyMap()): Boolean {
    val i = selectedIndex ?: return false
    val c = project.clips[i]
    if (c.still) return false
    val a = clipSoundItem(c, project.clipStarts[i], c.volume, retimed[c.id]) ?: return false
    mutate { p -> p.copy(audio = p.audio + a, clips = p.clips.map { if (it.id == c.id) it.copy(volume = 0.0) else it }) }
    selectAudio(a.id)
    return true
}

/** The same for every clip of the picked Stack, its volume goes into the sounds. False when no clip has sound to give. */
fun EditorModel.stackSoundFromVideo(retimed: Map<UUID, Pair<String, Double>> = emptyMap(), silent: Set<UUID> = emptySet()): Boolean {
    val st = selectedStack ?: return false
    val starts = project.clipStarts
    val items = mutableListOf<AudioItem>()
    val muted = mutableSetOf<UUID>()
    for (id in st.clipIDs) {
        val i = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: continue
        val c = project.clips[i]
        if (c.still || c.volume <= 0.001 || id in silent) continue
        items += clipSoundItem(c, starts[i], c.volume * st.volume, retimed[id]) ?: continue
        muted += id
    }
    if (items.isEmpty()) return false
    mutate { p ->
        p.copy(audio = p.audio + items, clips = p.clips.map { if (it.id in muted) it.copy(volume = 0.0) else it },
               stacks = p.stacks.map { if (it.id == st.id) it.copy(volume = 1.0) else it })
    }
    selectedStackID = null
    selectAudio(items.last().id)
    return true
}

/** The Sound from video button: the sounds of clips with a speed curve are written first, the editor waits for them. */
suspend fun EditorModel.takeSoundOut(context: Context) {
    if (audioBusy) return
    val st = selectedStack
    val clips = if (st != null) st.clipIDs.mapNotNull { id -> project.clips.firstOrNull { it.id == id } }
                else listOfNotNull(selectedIndex?.let { project.clips[it] })
    audioBusy = true
    val done = try {
        val silent = withContext(Dispatchers.IO) { clips.filter { it.still || !CompositionBuilder.hasAudio(it.mediaFile) }.map { it.id }.toSet() }
        val made = HashMap<UUID, Pair<String, Double>>()
        for (c in clips) if (c.hasCurve && c.id !in silent && (st == null || c.volume > 0.001))
            ClipSound.retimed(context, c)?.let { made[c.id] = it }
        if (st != null) stackSoundFromVideo(made, silent)
        else if (clips.all { it.id in silent }) false
        else if (!soundFromVideo(made)) { toast(loc("Could not read the audio.")); return }
        else true
    } finally { audioBusy = false }
    if (!done) toast(loc("This video has no sound."))
}

/** "Getting the sound…" over the editor, which waits meanwhile (iOS audioBusy). */
@Composable
fun AudioBusyOverlay() {
    Box(Modifier.fillMaxSize().pointerInput(Unit) { detectTapGestures { } }, contentAlignment = Alignment.Center) {
        Column(Modifier.background(Theme.panel2, RoundedCornerShape(16.dp)).padding(24.dp), horizontalAlignment = Alignment.CenterHorizontally,
               verticalArrangement = Arrangement.spacedBy(12.dp)) {
            CircularProgressIndicator(color = Color.White, strokeWidth = 3.dp)
            Text(loc("Getting the sound…"), color = Theme.muted, fontWeight = FontWeight.SemiBold)
        }
    }
}
