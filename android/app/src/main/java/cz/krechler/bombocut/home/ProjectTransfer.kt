// Port of Bombocut/Home/ProjectShare.swift (iOS 1.5.2): packing projects to share them and adding the .bbc files that
// were opened, with one progress card (percent, Cancel), and files arriving from other apps. One for the whole app, so
// a job goes on when the screen changes. No Everything / Light question: light files need iCloud Photos.
package cz.krechler.bombocut.home

import android.content.Context
import android.content.Intent
import android.net.Uri
import android.provider.OpenableColumns
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.KeepScreenOn
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.fmt
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.FileProgress
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ProjectFile
import cz.krechler.bombocut.model.ProjectStore
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File

object ProjectTransfer {
    sealed class Job {
        data class Packing(val count: Int) : Job()
        data object Adding : Job()
        data object Reversing : Job()
    }

    /** The end of adding, shown as "Project added". */
    data class Added(val project: Project, val note: String?)

    var job by mutableStateOf<Job?>(null)
        private set
    var fraction by mutableDoubleStateOf(0.0)
        private set
    /** Title and message of what went wrong. */
    var error by mutableStateOf<Pair<String, String>?>(null)
    /** The last project added: offered to open. */
    var added by mutableStateOf<Added?>(null)
    private var progress: FileProgress? = null
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    val title: String get() = when (val j = job) {
        is Job.Packing -> loc(if (j.count == 1) "Packing your project…" else "Packing your projects…")
        Job.Adding -> loc("Adding the project…")
        Job.Reversing -> loc("Reversing clips again…")
        null -> ""
    }

    fun cancel() { progress?.cancel() }

    /** One bar over `count` files: file `i` reports 0...1. */
    private fun step(i: Int, count: Int, whole: FileProgress?): FileProgress {
        val p = FileProgress { f -> fraction = overall(i, count, f) }
        if (whole?.cancelled == true) p.cancel()
        progress = p
        return p
    }
    fun overall(i: Int, count: Int, f: Double): Double = (i + f.coerceIn(0.0, 1.0)) / maxOf(1, count)

    /** Files being shared live here until the next share (the app that takes them may read them later). */
    private fun outbox(context: Context) = File(context.cacheDir, "share/projects")

    /** Packs the projects, one file each, then opens the share sheet with all of them. */
    fun share(context: Context, projects: List<Project>) {
        if (job != null || projects.isEmpty()) return
        val app = context.applicationContext
        fraction = 0.0
        job = Job.Packing(projects.size)
        scope.launch {
            val folder = outbox(app).apply { deleteRecursively() }
            var p: FileProgress? = null
            try {
                val files = projects.mapIndexed { i, project -> step(i, projects.size, p).let { s -> p = s; ProjectFile.write(project, folder, s) } }
                finish()
                ProjectFile.share(context, files)
            } catch (e: Exception) {
                finish()
                folder.deleteRecursively()
                if (e !is FileProgress.Cancelled) error = loc("Sharing failed") to words(e)
            }
        }
    }

    /** Adds .bbc files as projects (each one a new project, a copy if it's already there). */
    fun add(context: Context, uris: List<Uri>, store: ProjectStore) {
        if (job != null || uris.isEmpty()) return
        val app = context.applicationContext
        fraction = 0.0
        job = Job.Adding
        scope.launch {
            var last: Project? = null
            val notes = mutableListOf<String>()
            val failures = mutableListOf<String>()
            var cancelled = false
            for ((i, uri) in uris.withIndex()) {
                val s = step(i, uris.size, null)
                try {
                    val got = ProjectFile.open(app, uri, store, s) { reversing -> scope.launch { if (job != null) job = if (reversing) Job.Reversing else Job.Adding } }
                    last = got.project
                    note(got)?.let { notes += it }
                } catch (e: Exception) {
                    if (e is FileProgress.Cancelled) { cancelled = true; break }
                    android.util.Log.w("Bombocut", "project file not added", e)
                    failures += fileTitle(app, uri) + ": " + words(e)
                }
            }
            finish()
            if (failures.isNotEmpty()) error = loc("Couldn't add the project") to failures.joinToString("\n")
            else if (last != null && !cancelled) added = Added(last, notes.joinToString("\n").ifEmpty { null })
        }
    }

    /** What to know about an added project: clips that weren't in the file, reversed clips that couldn't be made. */
    fun note(r: ProjectFile.Opened): String? {
        val lines = listOfNotNull(if (r.missing > 0) locf("%lld videos weren't in the file.", r.missing) else null,
                                  if (r.unmade > 0) locf("Reversed clips that couldn't be made again: %lld.", r.unmade) else null)
        return if (lines.isEmpty()) null else r.project.name + ": " + lines.joinToString(" ")
    }

    private fun words(e: Exception): String = when (e) {
        is ProjectFile.Failure -> e.message!!
        else -> loc("Could not read the file.")
    }

    private fun finish() { job = null; progress = null }

    /** The file's name as the app it comes from says it. */
    fun fileName(context: Context, uri: Uri): String = (runCatching {
        context.contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { if (it.moveToFirst()) it.getString(0) else null }
    }.getOrNull() ?: uri.lastPathSegment ?: "").substringAfterLast('/')

    /** The same without its extension. */
    private fun fileTitle(context: Context, uri: Uri): String = fileName(context, uri).substringBeforeLast('.').ifEmpty { "BOMBOCUT" }
}

/** .bbc files opened from other apps, waiting to be added: a file opened while the paywall or the first pages show, or
 *  while a video exports, isn't lost (iOS ProjectInbox). */
object ProjectInbox {
    val pending = mutableStateListOf<Uri>()

    /** Takes the files of an "Open with" or a share into BOMBOCUT; true when there were some. */
    fun receive(intent: Intent?): Boolean {
        val got = files(intent)
        pending.addAll(got.filter { it !in pending })
        return got.isNotEmpty()
    }

    @Suppress("DEPRECATION")
    private fun files(i: Intent?): List<Uri> = when (i?.action) {
        Intent.ACTION_VIEW -> listOfNotNull(i.data)
        Intent.ACTION_SEND -> listOfNotNull(i.getParcelableExtra(Intent.EXTRA_STREAM) as? Uri)
        Intent.ACTION_SEND_MULTIPLE -> i.getParcelableArrayListExtra<Uri>(Intent.EXTRA_STREAM) ?: emptyList()
        else -> emptyList()
    }
}

/** The progress card, the alerts, and files arriving from outside, over Home and the editor. `busy`: a video is being
 *  exported, so nothing may offer to leave the editor. */
@Composable
fun ProjectTransferLayer(store: ProjectStore, busy: Boolean, open: (Project) -> Unit) {
    val context = LocalContext.current
    val t = ProjectTransfer
    LaunchedEffect(ProjectInbox.pending.size, t.job, busy) {
        if (!busy && t.job == null && ProjectInbox.pending.isNotEmpty()) {
            val uris = ProjectInbox.pending.toList()
            ProjectInbox.pending.clear()
            t.add(context, uris, store)
        }
    }
    KeepScreenOn(t.job != null)
    if (t.job != null) {
        // Back does what Cancel does: nothing half done stays
        androidx.activity.compose.BackHandler { t.cancel() }
        Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)).clickable(interactionSource = null, indication = null) {}, contentAlignment = Alignment.Center) {
            Column(Modifier.padding(24.dp).widthIn(max = 320.dp).fillMaxWidth().background(Theme.panel, RoundedCornerShape(18.dp)).padding(22.dp),
                   verticalArrangement = Arrangement.spacedBy(14.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                Text(t.title, color = Color.White, fontWeight = FontWeight.SemiBold, fontSize = 17.sp)
                LinearProgressIndicator({ t.fraction.toFloat() }, Modifier.fillMaxWidth(), color = Theme.accent, trackColor = Theme.panel2)
                Text(fmt("%d %%", (t.fraction * 100).toInt()), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
                Text(loc("Cancel"), color = Color.White, fontWeight = FontWeight.Bold, fontSize = 15.sp,
                     modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { t.cancel() }.padding(horizontal = 18.dp, vertical = 10.dp))
            }
        }
    }
    t.error?.let { (title, message) ->
        AlertDialog({ t.error = null }, { TextButton({ t.error = null }) { Text(loc("OK")) } }, title = { Text(title) }, text = { Text(message) })
    }
    if (!busy) t.added?.let { a ->
        AlertDialog({ t.added = null }, { TextButton({ t.added = null; open(a.project) }) { Text(loc("Open")) } },
                    dismissButton = { TextButton({ t.added = null }) { Text(loc("OK")) } },
                    title = { Text(loc("Project added")) },
                    text = { Text(a.note?.let { locf("“%@” is in your projects now.", a.project.name) + "\n\n" + it }
                                      ?: locf("“%@” is in your projects now, with all its clips.", a.project.name)) })
    }
    SaveTrouble(store)
}

/** A change to a project didn't fit on the phone any more: said once, until saving works again. */
@Composable
private fun SaveTrouble(store: ProjectStore) {
    val unsaved by store.unsaved.collectAsState()
    var told by androidx.compose.runtime.remember { mutableStateOf(false) }
    LaunchedEffect(unsaved) { if (!unsaved) told = false }
    if (unsaved && !told) AlertDialog({ told = true }, { TextButton({ told = true }) { Text(loc("OK")) } }, title = { Text("BOMBOCUT") },
        text = { Text(locf("Not enough free space. Free up %@ and try again.", ProjectFile.Failure.size(cz.krechler.bombocut.model.DiskSpace.margin))) })
}
