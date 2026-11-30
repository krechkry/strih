// Ported from Bombocut/Editor/CaptionsSheet.swift (iOS 1.3.2), the generate page: the language, the speech model
// note (downloaded once), Generate captions / Generate again / the new track, what the run is doing, what went wrong.
// The model download is the app's one SpeechDownload: Pause / Resume here, asked first on mobile data (iOS alert).
// Opened from one clip: it listens to that clip only, onto the track picked here (CaptionTrackPicker's chips).
// With captions there (and not Regenerate): the Text / Style / Presets panel (CaptionsPanel.kt), one panel everywhere.
// Typed names (SpellCheck.applyNames). Not yet: picking several clips ("Selected clips"), Translate (needs Apple's
// Translation framework; not ported).
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.PrefsSettings
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.SpeechDownload
import cz.krechler.bombocut.engine.SpeechModel
import cz.krechler.bombocut.engine.Transcriber
import cz.krechler.bombocut.model.CaptionLanguage
import cz.krechler.bombocut.model.captionTrackName

/** The captions panel: the generate page, or (captions there, nothing running, not Regenerate) their editor. */
@Composable
fun CaptionsSheet(model: EditorModel, scrub: (Double) -> Unit) {
    val ui = model.captionUi
    // closing the captions panel leaves the generate page and the clip it was opened from
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { ui.generator = false; ui.newTrack = false; ui.closeClipCaptions() } }
    // the captions came (while the panel is open): back to their editor
    val ready = model.captionsReady
    var was by remember { mutableStateOf(ready) }
    androidx.compose.runtime.LaunchedEffect(ready) {
        if (ready && !was) { ui.generator = false; ui.newTrack = false }
        was = ready
    }
    val job = model.captionJob
    val running = job != null && job.error == null
    if (model.project.captions != null && !running && !ui.generator) CaptionsEditor(model, scrub)
    else CaptionsGenerator(model)
}

@Composable
private fun CaptionsGenerator(model: EditorModel) {
    val context = LocalContext.current
    val prefs = remember { PrefsSettings(context) }
    // iOS: @AppStorage("lastCaptionLanguage"); the phone's language first time, Czech when it isn't one of the 25
    var language by remember {
        mutableStateOf(prefs.string("lastCaptionLanguage")
            ?: java.util.Locale.getDefault().language.takeIf { CaptionLanguage.item(it) != null } ?: "cs")
    }
    var more by remember { mutableStateOf(false) }
    // iOS: @AppStorage("captionNames"), names and slang that win over sound-alikes (SpellCheck.applyNames)
    var names by remember { mutableStateOf(prefs.string("captionNames") ?: "") }
    // iOS: "Download on mobile data?" once per panel; the next tap is the answer
    var askCellular by remember { mutableStateOf<Boolean?>(null) }
    val download = SpeechDownload.state
    val job = model.captionJob
    val running = job != null && job.error == null
    val hasTracks = model.project.captionTracks.isNotEmpty()
    val ui = model.captionUi
    // a new track: nothing of the other tracks is replaced
    val newTrack = ui.newTrack && hasTracks
    val replaces = model.captionsGenerateReplaces

    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(loc(when {
            newTrack -> "New captions track"
            ui.scope != null -> "Captions for this clip"
            ui.generator && replaces -> "Generate again"
            else -> "Captions"
        }), color = Color.White, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
        if (model.project.captions != null && ui.generator && !running) {
            Text(loc("Cancel"), color = Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50))
                     .clickable { ui.generator = false; ui.newTrack = false; if (model.captionJob?.error != null) model.captionJob = null }
                     .padding(horizontal = 14.dp, vertical = 8.dp))
        }
    }
    // opened from a clip with captions elsewhere: which track its captions go onto (iOS CaptionTrackPicker)
    if (ui.scope != null && hasTracks && !running) CaptionTrackChips(model)
    // your usual languages first, the rest behind "more"
    val mine = listOf("cs", "sk", "en", language).distinct()
    val shown = if (more) CaptionLanguage.all.map { it.code } else mine
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (code in shown) {
            val l = CaptionLanguage.item(code) ?: continue
            val on = code == language
            Text("${l.flag} ${l.name}", color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable(enabled = !running) { language = code; prefs.set("lastCaptionLanguage", code) }
                     .padding(horizontal = 14.dp, vertical = 8.dp))
        }
        if (!more) Text(loc("Subtitle languages") + " …", color = Theme.muted, fontWeight = FontWeight.Bold,
                        modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { more = true }
                            .padding(horizontal = 14.dp, vertical = 8.dp))
    }

    OutlinedTextField(
        value = names,
        onValueChange = { names = it; prefs.set("captionNames", it) },
        enabled = !running,
        singleLine = true,
        placeholder = { Text(loc("Names & slang, comma separated"), color = Theme.muted) },
        modifier = Modifier.fillMaxWidth(),
        colors = androidx.compose.material3.OutlinedTextFieldDefaults.colors(focusedTextColor = Color.White, unfocusedTextColor = Color.White,
                                                  focusedBorderColor = Theme.accent, cursorColor = Theme.accent),
    )

    if (ui.scope != null) Text(loc("Listens to this clip only. Captions on the other clips stay as they are."), color = Theme.muted)

    when {
        job?.error != null -> Text(job.error, color = Color(0xFFFF453A), fontWeight = FontWeight.SemiBold)
        running -> {
            val (text, f) = when (val p = job!!.phase) {
                is Transcriber.Phase.Downloading ->
                    (if (download is SpeechDownload.State.Paused) locf("Speech model paused at %lld %%", (p.fraction * 100).toInt())
                     else locf("Downloading speech model %lld %%", (p.fraction * 100).toInt())) to p.fraction
                Transcriber.Phase.PreparingAudio -> loc("Listening to the sound…") to null
                Transcriber.Phase.LoadingModel -> loc("Preparing the model…") to null
                is Transcriber.Phase.Listening -> locf("Listening %lld %%", (p.fraction * 100).toInt()) to p.fraction
            }
            Text(text, color = Color.White, fontWeight = FontWeight.SemiBold)
            if (f != null) LinearProgressIndicator(progress = { f.toFloat() }, color = Theme.accent, trackColor = Theme.panel2,
                                                   modifier = Modifier.fillMaxWidth())
            else LinearProgressIndicator(color = Theme.accent, trackColor = Theme.panel2, modifier = Modifier.fillMaxWidth())
        }
        model.captionsReady -> Text(loc("Captions ready"), color = Theme.accent, fontWeight = FontWeight.Bold)
        askCellular == true -> Text(loc("Download on mobile data?") + " " + loc("The speech model is about 650 MB. Wi-Fi is better."),
                                    color = Color.White, fontWeight = FontWeight.SemiBold)
        download is SpeechDownload.State.Paused ->
            Text(locf("Speech model paused at %lld %%", (download.fraction * 100).toInt()), color = Theme.muted)
        download is SpeechDownload.State.Downloading ->
            Text(locf("Downloading speech model %lld %%", (download.fraction * 100).toInt()), color = Theme.muted)
        !SpeechModel.isReady -> Text(loc("The speech model is about 650 MB. Wi-Fi is better."), color = Theme.muted)
    }

    /** The model isn't here and the phone is on mobile data: the first tap asks, the second downloads anyway. */
    fun cellularOK(): Boolean {
        if (SpeechModel.isReady || askCellular == true || askCellular == false) {
            if (askCellular == true) askCellular = false
            return true
        }
        if (SpeechDownload.onMobileData(context)) { askCellular = true; return false }
        return true
    }

    if (running) {
        // while the model downloads: pause / resume it (the run waits), or stop everything
        if (job!!.phase is Transcriber.Phase.Downloading) {
            val paused = download is SpeechDownload.State.Paused
            TextButton({ if (paused) SpeechDownload.start() else SpeechDownload.pause() },
                       modifier = Modifier.fillMaxWidth().background(if (paused) Theme.accent else Theme.panel2, RoundedCornerShape(14.dp))) {
                Text(loc(if (paused) "Resume download" else "Pause download"), color = if (paused) Color.Black else Color.White,
                     fontWeight = FontWeight.Bold)
            }
        }
        TextButton({ model.cancelCaptions() }, modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp))) {
            Text(loc("Cancel"), color = Color.White, fontWeight = FontWeight.Bold)
        }
    } else {
        if (newTrack) Text(loc("Goes onto a captions track of its own, with its own style. The other captions stay as they are."),
                           color = Theme.muted, fontWeight = FontWeight.SemiBold)
        else if (replaces) Text(loc(if (ui.scope == null) "Replaces the captions and your text edits. Undo brings them back."
                                    else "Replaces the captions on the picked clips. Undo brings them back."),
                                color = Color(0xFFFF9F0A), fontWeight = FontWeight.SemiBold)
        TextButton({
            if (!cellularOK()) return@TextButton
            model.startCaptions(context, language, newTrack = newTrack, names = names,
                                only = model.project.scopeClips(ui.scope))
        }, enabled = model.project.clips.isNotEmpty(),
                   modifier = Modifier.fillMaxWidth().background(Theme.accent, RoundedCornerShape(14.dp))) {
            Text(loc(when {
                askCellular == true -> "Download anyway"
                newTrack -> "Generate the new track"
                replaces -> "Generate again"
                else -> "Generate captions"
            }), color = Color.Black, fontWeight = FontWeight.Bold)
        }
        if (askCellular == true) TextButton({ askCellular = null },
                                            modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp))) {
            Text(loc("Cancel"), color = Color.White, fontWeight = FontWeight.Bold)
        }
        // a second kind of captions on a lane of its own (iOS: the lane's captions mark, New track)
        if (hasTracks && !newTrack && ui.scope == null && askCellular != true) TextButton({ ui.newTrack = true },
                                  modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp))) {
            Text(loc("New captions track"), color = Color.White, fontWeight = FontWeight.Bold)
        }
    }
    Text(loc("Automatic subtitles in 25 languages"), color = Theme.muted)
}

/** CaptionTrackPicker: a chip per captions track and one for a new track, and what the pick will do. */
@Composable
private fun CaptionTrackChips(model: EditorModel) {
    val ui = model.captionUi
    val p = model.project
    Text(loc("Pick a captions track or make a new one"), color = Theme.muted, fontWeight = FontWeight.SemiBold)
    Row(Modifier.horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (k in p.captionTracks.indices) {
            val on = !ui.newTrack && p.activeCaption == k
            Text(p.captionTrackName(k), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable { ui.newTrack = false; model.pickCaptionTrack(k) }
                     .padding(horizontal = 14.dp, vertical = 8.dp))
        }
        val on = ui.newTrack
        Text("+ " + loc("New track"), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                 .clickable { ui.newTrack = true }
                 .padding(horizontal = 14.dp, vertical = 8.dp))
    }
    Text(loc(when {
        ui.newTrack -> "Makes a new captions track with its own style, for this clip only."
        model.captionsGenerateReplaces -> "Replaces this clip's lines on this track. Undo brings them back."
        else -> "Adds this clip's captions to this track, in its style."
    }), color = if (!ui.newTrack && model.captionsGenerateReplaces) Color(0xFFFF9F0A) else Theme.muted, fontWeight = FontWeight.SemiBold)
}
