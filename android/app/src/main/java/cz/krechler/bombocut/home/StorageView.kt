// Ported from Bombocut/Home/StorageView.swift: everything BOMBOCUT keeps on the phone, with a way to delete each part.
// Clean up (all at once, or temporary files, unused videos, caches, unfinished downloads), the speech model (download /
// pause / resume / delete, asked first on mobile data), translation languages, and what is kept.
package cz.krechler.bombocut.home

import android.text.format.Formatter
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.safeDrawingPadding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.ArrowDownward
import androidx.compose.material.icons.filled.AutoAwesome
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Description
import androidx.compose.material.icons.filled.GraphicEq
import androidx.compose.material.icons.filled.History
import androidx.compose.material.icons.filled.Inventory2
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.Movie
import androidx.compose.material.icons.filled.Pause
import androidx.compose.material.icons.filled.PlayArrow
import androidx.compose.material.icons.filled.Translate
import androidx.compose.material.icons.filled.VideoLibrary
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import cz.krechler.bombocut.app.AppLanguage
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.SpeechDownload
import cz.krechler.bombocut.engine.TranslationPacks
import cz.krechler.bombocut.model.ProjectStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

/** What the question asks about. */
private sealed class Confirm(val title: String) {
    object Model : Confirm("Delete the %@ model?")
    object Leftovers : Confirm("Delete unfinished downloads?")
    object Temp : Confirm("Delete temporary files?")
    object Caches : Confirm("Clear caches?")
    object Unused : Confirm("Delete unused videos?")
    object All : Confirm("Clean up everything here?")
    class Translation(val direction: String) : Confirm("Delete %@?")
}

@Composable
fun StorageView(store: ProjectStore, onDone: () -> Unit) {
    val context = LocalContext.current
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    var report by remember { mutableStateOf(StorageReport()) }
    var confirm by remember { mutableStateOf<Confirm?>(null) }
    var busy by remember { mutableStateOf(false) }
    var askCellular by remember { mutableStateOf(false) }
    val download = SpeechDownload.state
    val running = download is SpeechDownload.State.Downloading
    fun size(b: Long) = Formatter.formatShortFileSize(context, b)
    // again whenever the model's state moves on (and every few seconds while it downloads)
    LaunchedEffect(download, TranslationPacks.installed) { report = withContext(Dispatchers.IO) { StorageReport.make(context, store) } }
    // a download starting while a delete question is open: the question goes
    LaunchedEffect(running) { if (running) confirm = null }

    Dialog(onDone, DialogProperties(usePlatformDefaultWidth = false)) { cz.krechler.bombocut.app.LightBarIcons(); cz.krechler.bombocut.helper.HelperHost(dialog = true, close = onDone) {
        Column(Modifier.fillMaxSize().background(Theme.bg).safeDrawingPadding()) {
            Row(Modifier.fillMaxWidth().padding(horizontal = 8.dp, vertical = 6.dp), verticalAlignment = Alignment.CenterVertically) {
                Spacer(Modifier.width(88.dp))
                Text(loc("Storage"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp,
                     modifier = Modifier.weight(1f), textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                TextButton(onDone, Modifier.width(88.dp).helperAnchor(HelperAnchor.storageDone)) { Text(loc("Done"), color = Theme.accent, fontWeight = FontWeight.Bold) }
            }
            Column(Modifier.verticalScroll(rememberScrollState()).padding(16.dp), verticalArrangement = Arrangement.spacedBy(22.dp)) {
                Column(Modifier.helperAnchor(HelperAnchor.storageTotal)) {
                    Text(loc("BOMBOCUT uses"), color = Theme.muted, fontWeight = FontWeight.Bold)
                    Text(size(report.total), color = Color.White, fontWeight = FontWeight.Black, fontSize = 40.sp)
                }
                Section(loc("Clean up"), HelperAnchor.storageClean) {
                    @Composable fun junk(icon: ImageVector, title: String, detail: String, bytes: Long, what: Confirm) =
                        StorageRow(icon, loc(title), loc(detail), size(bytes), locked = running, onDelete = if (bytes > 0) ({ confirm = what }) else null)
                    CleanAllButton(size(report.junk), enabled = !running && !busy && report.junk > 0) { confirm = Confirm.All }
                    junk(Icons.Filled.History, "Temporary files", "Old exports, caption audio, imports in progress", report.temp, Confirm.Temp)
                    junk(Icons.Filled.VideoLibrary, "Unused videos", "Imported videos no project uses any more", report.unused, Confirm.Unused)
                    junk(Icons.Filled.Layers, "Caches", "Thumbnails, playback copies of 4K clips and system caches, rebuilt when needed", report.caches, Confirm.Caches)
                    if (report.leftovers > 0) junk(Icons.Filled.Inventory2, "Unfinished downloads", "Leftovers from stopped downloads", report.leftovers, Confirm.Leftovers)
                    if (running) Text(loc("Deleting is off while the voice model downloads."), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
                }
                Section(loc("AI Models"), HelperAnchor.storageModels) {
                    val detail = when (download) {
                        SpeechDownload.State.Ready -> loc("Downloaded")
                        is SpeechDownload.State.Downloading -> locf("Downloading %lld %%", (download.fraction * 100).toInt())
                        is SpeechDownload.State.Paused -> locf("Paused at %lld %%", (download.fraction * 100).toInt())
                        is SpeechDownload.State.Failed -> loc("Download failed. Tap to try again, it continues where it stopped.")
                        SpeechDownload.State.Missing -> locf("Not downloaded (%@)", loc("about 650 MB"))
                    }
                    val action: Pair<ImageVector, () -> Unit>? = when (download) {
                        SpeechDownload.State.Ready -> null
                        is SpeechDownload.State.Downloading -> Icons.Filled.Pause to { SpeechDownload.pause() }
                        is SpeechDownload.State.Paused -> Icons.Filled.PlayArrow to { SpeechDownload.start() }
                        else -> Icons.Filled.ArrowDownward to {
                            if (SpeechDownload.onMobileData(context)) { askCellular = true } else { SpeechDownload.start() }
                        }
                    }
                    StorageRow(Icons.Filled.GraphicEq, loc("Automatic Captions"), detail,
                               if (download == SpeechDownload.State.Ready) size(report.model) else null,
                               action = action, green = true,
                               onDelete = if (!running && report.model > 0) ({ confirm = Confirm.Model }) else null)
                }
                val packs = TranslationPacks.installed.map { it to TranslationPacks.title(it, AppLanguage.current) }.sortedBy { it.second }
                if (packs.isNotEmpty()) Section(loc("Translation languages")) {
                    for ((d, title) in packs) StorageRow(Icons.Filled.Translate, title, loc("Translates captions offline"),
                        size(remember(d) { StorageReport.size(TranslationPacks.folder?.let { File(it, d) }) }), green = true, locked = running, onDelete = { confirm = Confirm.Translation(d) })
                }
                Section(loc("Kept")) {
                    StorageRow(Icons.Filled.Movie, loc("Videos in your projects"), loc("Delete a project to free this"), size(report.media))
                    StorageRow(Icons.Filled.Description, loc("Project files"), loc("Delete a project to free this"), size(report.projects))
                }
                Text(loc("Your originals in the gallery are never touched. Deleting here is permanent, there is no trash bin."),
                     color = Theme.muted, fontWeight = FontWeight.SemiBold)
            }
        }
    } }

    confirm?.let { what ->
        AlertDialog(
            onDismissRequest = { confirm = null },
            title = { Text(when (what) {
                Confirm.Model -> locf(what.title, loc("Automatic Captions"))
                is Confirm.Translation -> locf(what.title, TranslationPacks.title(what.direction, AppLanguage.current))
                else -> loc(what.title)
            }) },
            text = { Text(loc("This can't be undone.")) },
            confirmButton = {
                TextButton({
                    confirm = null
                    busy = true
                    scope.launch {
                        when (what) {
                            Confirm.Model -> { SpeechDownload.delete(); kotlinx.coroutines.delay(300) }
                            is Confirm.Translation -> TranslationPacks.delete(what.direction)
                            else -> withContext(Dispatchers.IO) {
                                // the junk: temporary files, unused videos, caches, unfinished downloads (not the models)
                                val all = what == Confirm.All
                                if (all || what == Confirm.Unused) store.cleanupMedia(keepRecent = false)
                                if (all || what == Confirm.Temp) StorageReport.temp(context.cacheDir).forEach { it.deleteRecursively() }
                                if (all || what == Confirm.Caches) StorageReport.clearCaches(context.cacheDir)
                                if (all || what == Confirm.Leftovers) StorageReport.leftovers().forEach { it.deleteRecursively() }
                            }
                        }
                        report = withContext(Dispatchers.IO) { StorageReport.make(context, store) }
                        busy = false
                    }
                }) { Text(loc("Delete"), color = Color(0xFFFF453A)) }
            },
            dismissButton = { TextButton({ confirm = null }) { Text(loc("Cancel")) } },
        )
    }
    if (askCellular) AlertDialog(
        onDismissRequest = { askCellular = false },
        title = { Text(loc("Download on mobile data?")) },
        text = { Text(loc("The speech model is about 650 MB. Wi-Fi is better.")) },
        confirmButton = { TextButton({ askCellular = false; SpeechDownload.start() }) { Text(loc("Download anyway")) } },
        dismissButton = { TextButton({ askCellular = false }) { Text(loc("Cancel")) } },
    )
}

@Composable
private fun Section(title: String, anchor: String = "", content: @Composable () -> Unit) {
    Column(Modifier.helperAnchor(anchor, on = anchor.isNotEmpty()), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(title.uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        content()
    }
}

/** Clean up: all the junk at once (the models and languages stay). */
@Composable
private fun CleanAllButton(bytes: String, enabled: Boolean, action: () -> Unit) =
    Row(Modifier.fillMaxWidth().alpha(if (enabled) 1f else 0.4f).background(Theme.accent, RoundedCornerShape(50)).clickable(enabled = enabled, onClick = action)
            .heightIn(min = 50.dp).padding(horizontal = 16.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        Icon(Icons.Filled.AutoAwesome, null, tint = Color.Black, modifier = Modifier.size(18.dp))
        Text(loc("Clean up all"), color = Color.Black, fontWeight = FontWeight.Black, fontSize = 17.sp, modifier = Modifier.weight(1f))
        Text(bytes, color = Color.Black, fontWeight = FontWeight.Bold)
    }

/** `green`: the AI models, a dim lime tint (space well spent, not junk). */
@Composable
private fun StorageRow(icon: ImageVector, title: String, detail: String?, bytes: String?,
                       action: Pair<ImageVector, () -> Unit>? = null, green: Boolean = false, locked: Boolean = false, onDelete: (() -> Unit)? = null) {
    Row(Modifier.fillMaxWidth().background(if (green) Theme.accent.copy(alpha = 0.08f) else Theme.panel, RoundedCornerShape(12.dp))
            .padding(12.dp),
        verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(12.dp)) {
        Icon(icon, null, tint = Color.White, modifier = Modifier.size(24.dp))
        Column(Modifier.weight(1f)) {
            Text(title, color = Color.White, fontWeight = FontWeight.Bold)
            if (detail != null) Text(detail, color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        }
        if (bytes != null) Text(bytes, color = Color.White, fontWeight = FontWeight.Bold)
        action?.let { (ic, go) ->
            val start = ic == Icons.Filled.ArrowDownward || ic == Icons.Filled.PlayArrow
            Box(Modifier.size(36.dp).background(if (start) Theme.accent else Theme.panel2, CircleShape), contentAlignment = Alignment.Center) {
                IconButton(go) {
                    Icon(ic, loc(when (ic) {
                        Icons.Filled.Pause -> "Pause download"
                        Icons.Filled.PlayArrow -> "Resume download"
                        else -> "Download now"
                    }), tint = if (start) Color.Black else Color.White)
                }
            }
        }
        if (onDelete != null) Box(Modifier.size(36.dp).background(Theme.panel2, CircleShape), contentAlignment = Alignment.Center) {
            IconButton(onDelete, enabled = !locked) { Icon(Icons.Filled.Delete, loc("Delete"), tint = if (locked) Theme.muted else Color(0xFFFF453A)) }
        }
    }
}
