// Ported from Bombocut/Editor/CaptionExportActions.swift (iOS 1.4, CAP-01): the Export button in the caption tools.
// Share file (SRT) writes "<project>.srt" and opens Android's share sheet (Drive, Files, mail, Nearby Share); Copy as
// text puts just the words on the clipboard. With several caption tracks each option asks which one. The text
// itself comes from model/CaptionExport.kt.
package cz.krechler.bombocut.editor

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.content.Intent
import androidx.compose.foundation.layout.Box
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.IosShare
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.IosShare
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.CaptionExport
import cz.krechler.bombocut.model.CaptionLanguage
import cz.krechler.bombocut.model.Captions
import java.io.File
import java.util.UUID

/** Caption tracks with a name each (the language; "Čeština 2" when two tracks share one), first to last. */
val EditorModel.captionExportTracks: List<Pair<Int, String>>
    get() {
        val tracks = project.captionTracks
        return tracks.indices.map { it to CaptionExport.trackName(tracks, it) { c -> CaptionLanguage.item(c)?.name ?: c.uppercase() } }
    }

/** The track to export: the one asked for, else the one being edited; its name only when there are several. */
private fun EditorModel.exportTrack(index: Int?): Pair<Captions, String?>? {
    val tracks = project.captionTracks
    val i = index ?: if (project.activeCaption in tracks.indices) project.activeCaption else 0
    if (i !in tracks.indices) return null
    val name = if (tracks.size > 1) captionExportTracks.firstOrNull { it.first == i }?.second else null
    return tracks[i] to name
}

/** Share file (SRT): writes "<project>.srt" into the share folder and opens the share sheet. */
fun EditorModel.shareCaptionsSRT(context: Context, track: Int? = null) {
    val pick = exportTrack(track) ?: return
    val text = CaptionExport.srt(pick.first, project.duration)
    if (text.isEmpty()) { layerUi.note = loc("No caption lines to export."); return }
    val file = runCatching {
        // a fresh folder each time, so the other app sees the plain file name; older ones go first
        val root = File(context.cacheDir, "share/captions").apply { deleteRecursively() }
        val dir = File(root, UUID.randomUUID().toString()).apply { mkdirs() }
        File(dir, CaptionExport.fileName(project.name, pick.second)).apply { writeText(text, Charsets.UTF_8) }
    }.getOrNull()
    if (file == null) { layerUi.note = loc("Could not make the file."); return }
    val uri = androidx.core.content.FileProvider.getUriForFile(context, context.packageName + ".files", file)
    val send = Intent(Intent.ACTION_SEND).apply {
        type = "application/x-subrip"
        putExtra(Intent.EXTRA_STREAM, uri)
        putExtra(Intent.EXTRA_TITLE, file.name)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    runCatching {
        context.startActivity(Intent.createChooser(send, file.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
    }.onFailure { layerUi.note = loc("Could not make the file.") }
}

/** Copy as text: just the words as plain text (for a post or a description). */
fun EditorModel.copyCaptionsText(context: Context, track: Int? = null) {
    val pick = exportTrack(track) ?: return
    val text = CaptionExport.plainText(pick.first)
    if (text.isEmpty()) { layerUi.note = loc("No caption lines to export."); return }
    val board = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
    board.setPrimaryClip(ClipData.newPlainText(project.name, text))
    layerUi.note = loc("Copied")
}

/**
 * The Export button in the caption tools. With one caption track it exports that one; with several, each option
 * opens the list of languages (iOS: a submenu).
 */
@Composable
fun CaptionExportButton(model: EditorModel, pause: () -> Unit) {
    val context = LocalContext.current
    var menu by remember { mutableStateOf(false) }
    /** With several tracks: the option picked, waiting for the track (0 = share, 1 = copy). */
    var asking by remember { mutableStateOf<Int?>(null) }
    fun run(what: Int, track: Int?) {
        menu = false; asking = null
        if (what == 0) model.shareCaptionsSRT(context, track) else model.copyCaptionsText(context, track)
    }
    Box {
        ToolButton(Icons.Outlined.IosShare, "Export") { pause(); asking = null; menu = true }
        DropdownMenu(expanded = menu, onDismissRequest = { menu = false; asking = null }) {
            val tracks = model.captionExportTracks
            val what = asking
            if (what == null) {
                DropdownMenuItem(text = { Text(loc("Share file (SRT)")) }, leadingIcon = { Icon(Icons.Filled.Description, null) },
                                 onClick = { if (tracks.size > 1) asking = 0 else run(0, null) })
                DropdownMenuItem(text = { Text(loc("Copy as text")) }, leadingIcon = { Icon(Icons.Filled.ContentCopy, null) },
                                 onClick = { if (tracks.size > 1) asking = 1 else run(1, null) })
            } else {
                DropdownMenuItem(text = { Text(loc(if (what == 0) "Share file (SRT)" else "Copy as text")) },
                                 leadingIcon = { Icon(Icons.AutoMirrored.Filled.ArrowBack, null) }, onClick = { asking = null })
                for ((i, name) in tracks) DropdownMenuItem(text = { Text(name) }, onClick = { run(what, i) })
            }
        }
    }
}
