// Ported from Bombocut/Editor/CaptionImportActions.swift (iOS 25e51bd): Import SRT. Captions panel: a new track
// (or, with captions already there, replace / add to the active track / a new track). A caption line's panel:
// replace this track's lines or add to them. One undo step; a file that can't be read says why.
package cz.krechler.bombocut.editor

import android.content.Context
import android.net.Uri
import android.widget.Toast
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import cz.krechler.bombocut.app.PrefsSettings
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.CaptionImport
import cz.krechler.bombocut.model.CaptionLanguage
import cz.krechler.bombocut.model.CaptionTemplate
import cz.krechler.bombocut.model.LanguageGuess

/** Reads the .srt and puts its lines into the captions (iOS importCaptionsSRT). True when it went in. */
fun EditorModel.importCaptionsSrt(context: Context, uri: Uri, mode: CaptionImport.Mode): Boolean {
    if (locked) return false
    return try {
        val data = context.contentResolver.openInputStream(uri)?.use { it.readBytes() } ?: throw CaptionImport.Failure(CaptionImport.Failure.NOT_SRT)
        val cues = CaptionImport.parse(data)
        // the language the lines are written in, when it can be told (iOS guessLanguage)
        val guessed = LanguageGuess.guess(cues.take(200).joinToString(" ") { it.text })
        val language = guessed ?: project.captions?.language ?: PrefsSettings(context).string("lastCaptionLanguage")
            ?: CaptionLanguage.mine(PrefsSettings(context)).sorted().firstOrNull() ?: "en"
        val duration = project.duration
        var count = cues.size
        when (mode) {
            CaptionImport.Mode.NewTrack -> {
                val used = project.captionTracks.mapNotNull { it.templateID }.toSet()
                val fresh = CaptionTemplate.builtIns.firstOrNull { it.id !in used } ?: CaptionTemplate.builtIns[minOf(1, CaptionTemplate.builtIns.size - 1)]
                var style = cz.krechler.bombocut.model.CaptionPrefs.forNewTrack(fresh.style, project.canvas, PrefsSettings(context))
                project.captions?.style?.let { a ->
                    // it would sit right on the other captions, so it goes a line above them (iOS)
                    if (kotlin.math.abs(a.y - style.y) < 0.12) style = style.copy(y = maxOf(0.08, a.y - maxOf(0.08, a.size * a.lines * 1.35)))
                }
                val caps = CaptionImport.captions(cues, language, style, fresh.id, duration)
                count = caps.cues.size
                mutate { p -> p.copy(captionTracks = p.captionTracks + caps, activeCaption = p.captionTracks.size) }
            }
            is CaptionImport.Mode.Replace -> {
                val old = project.captionTracks.getOrNull(mode.track) ?: return false
                val caps = CaptionImport.captions(cues, guessed ?: old.language, old.style, old.templateID, duration).copy(disabled = old.disabled)
                count = caps.cues.size
                mutate { p -> p.copy(captionTracks = p.captionTracks.toMutableList().also { it[mode.track] = caps }, activeCaption = mode.track) }
            }
            is CaptionImport.Mode.Add -> {
                val old = project.captionTracks.getOrNull(mode.track) ?: return false
                val caps = CaptionImport.adding(cues, old, duration)
                mutate { p -> p.copy(captionTracks = p.captionTracks.toMutableList().also { it[mode.track] = caps }, activeCaption = mode.track) }
            }
        }
        selectedCue = null
        Toast.makeText(context, locf("Imported %lld subtitle lines", count), Toast.LENGTH_SHORT).show()
        true
    } catch (e: CaptionImport.Failure) {
        Toast.makeText(context, e.message, Toast.LENGTH_LONG).show()
        false
    } catch (e: Exception) {
        android.util.Log.w("Bombocut", "srt import failed", e)
        Toast.makeText(context, loc("Could not read the file."), Toast.LENGTH_LONG).show()
        false
    }
}

/** The system file picker for an .srt; call the result with where the lines should go. */
@Composable
fun rememberSrtPicker(model: EditorModel, done: () -> Unit = {}): (CaptionImport.Mode) -> Unit {
    val context = LocalContext.current
    var mode by remember { mutableStateOf<CaptionImport.Mode?>(null) }
    // .srt has no reliable MIME type on Android: any file, the parser says when it isn't subtitles
    val launcher = rememberLauncherForActivityResult(ActivityResultContracts.OpenDocument()) { uri ->
        val m = mode
        mode = null
        if (uri != null && m != null && model.importCaptionsSrt(context, uri, m)) done()
    }
    return { m -> mode = m; launcher.launch(arrayOf("application/x-subrip", "text/*", "application/octet-stream", "*/*")) }
}
