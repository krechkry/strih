// Ported from Bombocut/Editor/CaptionsSheet.swift (iOS a28b16c), the generate page: the language, the speech model
// note (downloaded once), Generate captions / New captions track, what the run is doing, what went wrong.
// The model download is the app's one SpeechDownload: Pause / Resume here, asked first on mobile data (iOS alert).
// With captions made the panel shows its tabs instead (CaptionEditor.kt); Regenerate there comes back here. Typed names (SpellCheck.applyNames). Import SRT
// (CaptionImportActions.kt). All clips or picked clips (Listen to; Captions on a clip picks it). Not yet: translation.
package cz.krechler.bombocut.editor

import androidx.compose.ui.unit.sp

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.foundation.layout.heightIn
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
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.SpeechDownload
import cz.krechler.bombocut.engine.SpeechModel
import cz.krechler.bombocut.engine.Transcriber
import cz.krechler.bombocut.model.footage
import cz.krechler.bombocut.model.CaptionImport
import cz.krechler.bombocut.model.CaptionLanguage

@androidx.compose.runtime.Composable
fun CaptionGenerator(model: EditorModel) {
    val context = LocalContext.current
    val prefs = remember { PrefsSettings(context) }
    // iOS Prefs.languages: your languages (the phone's own when it is one of the 25, else English), the More menu adds
    var mine by remember { mutableStateOf(CaptionLanguage.mine(prefs)) }
    // iOS: @AppStorage("lastCaptionLanguage"), else the first of your languages
    var language by remember { mutableStateOf(prefs.string("lastCaptionLanguage") ?: mine.sorted().firstOrNull() ?: "en") }
    var more by remember { mutableStateOf(false) }
    // iOS: @AppStorage("captionNames"), names and slang that win over sound-alikes (SpellCheck.applyNames)
    var names by remember { mutableStateOf(prefs.string("captionNames") ?: "") }
    // iOS: "Download on mobile data?" once per panel; the next tap is the answer
    var askCellular by remember { mutableStateOf<Boolean?>(null) }
    val download = SpeechDownload.state
    val job = model.captionJob
    val running = job != null && job.error == null
    val hasTracks = model.project.captionTracks.isNotEmpty()
    // Import SRT with captions already there: the choice of where the lines go is showing
    var importChoice by remember { mutableStateOf(false) }
    val srt = rememberSrtPicker(model)

    // iOS: one clip's captions, a new track, or generating again over lines already made
    val newTrack = model.captionsNewTrack
    val scoped = model.captionScope != null
    val replaces = model.captionsGenerateReplaces
    Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        Text(loc(when {
            newTrack -> "New captions track"
            scoped -> "Captions for this clip"
            replaces -> "Generate again"
            else -> "Captions"
        }), color = Color.White, fontWeight = FontWeight.Black, modifier = Modifier.weight(1f))
        // Regenerate opened this page over captions already made: back to their tabs (iOS Cancel)
        if (hasTracks && model.captionsGenerator && !running)
            Text(loc("Cancel"), color = Color.White.copy(alpha = 0.85f), fontWeight = FontWeight.Bold, fontSize = 14.sp,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50))
                     .clickable { model.captionsGenerator = false; model.captionsNewTrack = false }
                     .padding(horizontal = 14.dp, vertical = 7.dp))
    }
    // your languages (names only) and the one in use, then More with all 25 and their flags (iOS)
    val shown = CaptionLanguage.all.filter { it.code in mine || it.code == language }
    Row(Modifier.helperAnchor(HelperAnchor.panelCaptionsLanguage).horizontalScroll(rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (l in shown) {
            val on = l.code == language
            Text(l.name, color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(50))
                     .clickable(enabled = !running) { language = l.code; prefs.set("lastCaptionLanguage", l.code) }
                     .padding(horizontal = 14.dp, vertical = 9.dp))
        }
        androidx.compose.foundation.layout.Box {
            Text("+ " + loc("More"), color = Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable(enabled = !running) { more = true }
                     .padding(horizontal = 14.dp, vertical = 9.dp))
            androidx.compose.material3.DropdownMenu(more, { more = false }) {
                for (l in CaptionLanguage.all) androidx.compose.material3.DropdownMenuItem(text = { Text("${l.flag} ${l.name}") }, onClick = {
                    // use it now and keep it among your languages (iOS pick)
                    more = false
                    language = l.code; prefs.set("lastCaptionLanguage", l.code)
                    mine = mine + l.code; CaptionLanguage.setMine(prefs, mine)
                })
            }
        }
    }

    // iOS: the names field right under the languages, then Listen to
    // a filled field, 46 high, corners 12 (iOS TextField on panel2)
    androidx.compose.foundation.text.BasicTextField(
        value = names,
        onValueChange = { names = it; prefs.set("captionNames", it) },
        enabled = !running,
        singleLine = true,
        textStyle = androidx.compose.ui.text.TextStyle(color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 16.sp),
        cursorBrush = androidx.compose.ui.graphics.SolidColor(Theme.accent),
        modifier = Modifier.fillMaxWidth().height(46.dp).background(Theme.panel2, RoundedCornerShape(12.dp)),
        decorationBox = { inner ->
            androidx.compose.foundation.layout.Box(Modifier.padding(horizontal = 14.dp), contentAlignment = androidx.compose.ui.Alignment.CenterStart) {
                if (names.isEmpty()) Text(loc("Names & slang, comma separated"), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 16.sp)
                inner()
            }
        },
    )

    // iOS listenTo: all clips, or only the clips you pick (the others are not listened to); from a clip's tools: that clip
    val some = model.captionClipsLive
    if (scoped) Text(loc("Listens to this clip only. Captions on the other clips stay as they are."), color = Theme.muted,
                     fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    else if (model.project.footage.size > 1 && !running) Text(loc("Listen to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
    if (!scoped && model.project.footage.size > 1 && !running) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for ((label, on, act) in listOf(
            Triple(loc("All clips"), some == null) { model.captionClips = null },
            Triple(some?.let { locf("Selected clips (%lld)", it.size) } ?: loc("Selected clips"), some != null) {
                model.captionPick = some ?: model.selectedClipID?.let { setOf(it) } ?: emptySet()
                model.selectedClipID = null
            })) {
            Text(label, color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
                 textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.weight(1f).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(14.dp))
                     .clickable(enabled = !running, onClick = act).padding(vertical = 12.dp))
        }
    }


    when {
        job?.error != null -> Text(job.error, color = Color(0xFFFF453A), fontWeight = FontWeight.SemiBold)
        running -> {
            val (text, f) = when (val p = job!!.phase) {
                is Transcriber.Phase.Downloading ->
                    (if (download is SpeechDownload.State.Paused) locf("Speech model paused at %lld %%", (p.fraction * 100).toInt())
                     else locf("Downloading speech model %lld %%", (p.fraction * 100).toInt())) to p.fraction
                Transcriber.Phase.PreparingAudio -> loc("Reading the audio…") to null
                Transcriber.Phase.LoadingModel -> loc("Warming up the model (first time can take a minute)…") to null
                is Transcriber.Phase.Listening -> locf("Listening %lld %%", (p.fraction * 100).toInt()) to p.fraction
            }
            Text(text, color = Color.White, fontWeight = FontWeight.SemiBold, modifier = Modifier.helperAnchor(HelperAnchor.editorWorking))
            if (f != null) LinearProgressIndicator(progress = { f.toFloat() }, color = Theme.accent, trackColor = Theme.panel2,
                                                   modifier = Modifier.fillMaxWidth())
            else LinearProgressIndicator(color = Theme.accent, trackColor = Theme.panel2, modifier = Modifier.fillMaxWidth())
            Text(loc("You can close this and keep editing. The pill at the top shows when they're ready."),
                 color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
        askCellular == true -> Text(loc("Download on mobile data?") + " " + loc("The speech model is about 650 MB. Wi-Fi is better."),
                                    color = Color.White, fontWeight = FontWeight.SemiBold)
        download is SpeechDownload.State.Paused ->
            Text(locf("Speech model paused at %lld %%", (download.fraction * 100).toInt()), color = Theme.muted)
        download is SpeechDownload.State.Downloading ->
            Text(locf("Downloading speech model %lld %%", (download.fraction * 100).toInt()), color = Theme.muted)
        // only when the speech model still has to be downloaded (ready: nothing to say)
        !SpeechModel.isReady -> Text(locf("First time downloads the speech model (%@). Wi-Fi recommended.", loc("about 650 MB")), color = Theme.muted,
                                     fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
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
        // what Generate will do (iOS: a note under the model note, orange when it replaces lines; Undo brings them back)
        if (askCellular != true) {
            if (newTrack) Text(loc("Goes onto a captions track of its own, with its own style. The other captions stay as they are."),
                               color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
            else if (replaces) Text(loc(if (model.captionClipsLive == null) "Replaces the captions and your text edits. Undo brings them back."
                                        else "Replaces the captions on the picked clips. Undo brings them back."),
                                    color = Color(0xFFFF9F0A), fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        }
        // the big lime button with the captions icon, 54 high, corners 16 (iOS); nothing to listen to without clips
        TextButton({
            if (!cellularOK()) return@TextButton
            model.captionsGenerator = false
            model.captionTab = 0
            model.startCaptions(context, language, newTrack = newTrack, names = names)
        }, enabled = model.project.clips.isNotEmpty(),
                   modifier = Modifier.fillMaxWidth().heightIn(min = 54.dp).helperAnchor(HelperAnchor.panelCaptionsGenerate).background(Theme.accent.copy(alpha = if (model.project.clips.isEmpty()) 0.4f else 1f), RoundedCornerShape(16.dp))) {
            androidx.compose.material3.Icon(Icons.Filled.ClosedCaption, null, tint = Color.Black,
                                             modifier = Modifier.padding(end = 8.dp))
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
        // subtitles made elsewhere (iOS: Import SRT under Generate captions). With captions already there it asks
        // where the lines go: in place of the active track's lines, added to them, or a track of their own.
        if (askCellular != true && !scoped) {
            // straight to where the lines go (iOS srtModeForGenerator): a new track when there are none or one is
            // being made, else in place of the active track's lines
            if (!importChoice) TextButton({
                    val k = model.project.activeCaption.coerceIn(0, maxOf(0, model.project.captionTracks.size - 1))
                    srt(if (!hasTracks || newTrack) CaptionImport.Mode.NewTrack else CaptionImport.Mode.Replace(k))
                }, modifier = Modifier.fillMaxWidth().heightIn(min = 48.dp).background(Theme.panel2, RoundedCornerShape(16.dp))) {
                Text(loc("Import SRT"), color = Color.White, fontWeight = FontWeight.Bold)
            } else {
                val k = model.project.activeCaption.coerceIn(0, maxOf(0, model.project.captionTracks.size - 1))
                for ((label, mode) in listOf("Replace the captions in this track" to CaptionImport.Mode.Replace(k),
                                             "Add to this track" to CaptionImport.Mode.Add(k),
                                             "New captions track" to CaptionImport.Mode.NewTrack)) {
                    TextButton({ importChoice = false; srt(mode) },
                               modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(14.dp))) {
                        Text(loc("Import SRT") + ": " + loc(label), color = Color.White, fontWeight = FontWeight.Bold)
                    }
                }
                TextButton({ importChoice = false }) { Text(loc("Cancel"), color = Theme.muted, fontWeight = FontWeight.Bold) }
            }
        }
    }
}
