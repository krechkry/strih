// Bringing picked files in, for Home and the editor (iOS HomeView / EditorView importFromFiles, importPickedFiles):
// files imported before get a question, then the checklist card with Cancel, then what didn't come in.
package cz.krechler.bombocut.home

import android.content.Context
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.KeepScreenOn
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.WorkSteps
import cz.krechler.bombocut.app.WorkStepsCard
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.ClipImport
import cz.krechler.bombocut.model.ImportedFiles
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.launch

/** `game`: a new project's import, with tips and the waiting game (ImportWait). `done` gets at least one clip. */
class ImportFlow(private val context: Context, private val scope: CoroutineScope, val game: Boolean, private val done: () -> (ClipImport.Result) -> Unit) {
    /** Picked files of which some were imported before. */
    class Already(val all: List<ClipImport.Picked>, val known: Set<Uri>)

    var work by mutableStateOf<WorkSteps?>(null)
        private set
    var already by mutableStateOf<Already?>(null)
    val logAsk = LogAsk()
    /** Title and message of what went wrong. */
    var trouble by mutableStateOf<Pair<String, String>?>(null)

    /** From the photo picker: a file that is here already is used again without asking (like Photos items on iOS). */
    fun photos(uris: List<Uri>) { if (uris.isNotEmpty() && work == null) scope.launch { run(ClipImport.look(context, uris), gallery = true) } }

    /** From Files: asks what to do with the ones imported before. */
    fun files(uris: List<Uri>) {
        if (uris.isEmpty() || work != null) return
        scope.launch {
            val all = ClipImport.look(context, uris)
            val known = all.filter { p -> p.fingerprint?.let { ImportedFiles.existing(it) } != null }.map { it.uri }.toSet()
            if (known.isEmpty()) run(all, gallery = false) else already = Already(all, known)
        }
    }

    fun answer(skip: Boolean) {
        val a = already ?: return
        already = null
        val files = if (skip) a.all.filter { it.uri !in a.known } else a.all
        if (files.isNotEmpty()) scope.launch { run(files, gallery = false) }
    }

    /** The job stops before its next step and its copies go; the card goes now. */
    fun cancel() { work?.cancel(); work = null }

    /** One picked file that becomes a layer or a sound: the card says what is happening, `failed` why nothing came. */
    fun one(title: String, uri: Uri, failed: String, job: suspend () -> Boolean) {
        if (work != null) return
        scope.launch {
            val w = WorkSteps(title, listOf(ClipImport.look(context, listOf(uri)).first().let { ClipImport.title(it, 0, gallery = it.name.isEmpty()) }))
            single = true; work = w
            w.working(0, loc("Copying into BOMBOCUT…"))
            val why = try { if (job()) null else loc(failed) } catch (e: Unplayable) { e.message }
                      finally { if (work === w) { work = null; single = false } }
            if (why != null) trouble = loc("Import failed") to why
        }
    }

    /** A file that came in, but this phone can't show it; the message says why. */
    class Unplayable(why: String) : Exception(why)

    /** `one`'s card goes before its job is done: a question comes over the screen. */
    fun cardGone() { work = null; single = false }
    var single by mutableStateOf(false)
        private set

    private suspend fun run(picked: List<ClipImport.Picked>, gallery: Boolean) {
        val w = ClipImport.steps(picked, gallery)
        work = w
        val r = try { ClipImport.clips(context, picked, w) } catch (e: Throwable) { if (work === w) work = null; throw e }
        // the waiting game is on: the ball goes into the card first
        if (r != null && r.clips.isNotEmpty() && work === w) w.waitForLanding()
        // cancelled while the ball was still flying: nothing comes of it (the copies go with the next clean-up)
        val on = work === w && !w.cancelled
        if (work === w) work = null
        if (r == null || !on) return
        if (r.clips.isEmpty()) { trouble = loc("Import failed") to (r.problems ?: ""); return }
        // the import card is gone by now, so the LOG question is the only thing on the screen
        val clips = logAsk.treat(r.clips)
        if (!game) r.problems?.let { trouble = loc("Not everything came in") to it }
        done()(ClipImport.Result(clips, r.first, r.problems))
    }
}

/** The photo picker for clips: they come in the order they are tapped, and it shows the numbers (iOS selectionBehavior ordered). */
fun pickClips() = androidx.activity.result.PickVisualMediaRequest(
    androidx.activity.result.contract.ActivityResultContracts.PickVisualMedia.ImageAndVideo, isOrderedSelection = true)

@Composable
fun rememberImportFlow(game: Boolean, done: (ClipImport.Result) -> Unit): ImportFlow {
    val context = LocalContext.current.applicationContext
    val scope = rememberCoroutineScope()
    val now = rememberUpdatedState(done)
    return remember { ImportFlow(context, scope, game) { now.value } }
}

/** The card and the questions, over the whole screen. */
@Composable
fun ImportLayer(flow: ImportFlow) {
    KeepScreenOn(flow.work != null)
    flow.work?.let { w ->
        BackHandler { if (!flow.single) flow.cancel() }
        if (flow.game) ImportWaitView(w) { flow.cancel() }
        else Box(Modifier.fillMaxSize().background(Color.Black.copy(alpha = 0.45f)).clickable(interactionSource = null, indication = null) {}, contentAlignment = Alignment.Center) {
            WorkStepsCard(w, Modifier.padding(24.dp), cancel = if (flow.single) null else ({ flow.cancel() }))
        }
    }
    LogAskLayer(flow.logAsk)
    flow.already?.let { a ->
        AlertDialog({ flow.already = null },
            title = { Text(locf("%lld of these are already in BOMBOCUT", a.known.size)) },
            text = { Text(loc("You imported them before. Skip them, or use them again: nothing gets converted or copied twice.")) },
            // three buttons, one under another like iOS
            confirmButton = {
                Column(Modifier.fillMaxWidth(), horizontalAlignment = Alignment.End) {
                    TextButton({ flow.answer(skip = true) }) { Text(loc("Skip them")) }
                    TextButton({ flow.answer(skip = false) }) { Text(loc("Use them again")) }
                    TextButton({ flow.already = null }) { Text(loc("Cancel"), color = Theme.muted) }
                }
            })
    }
    flow.trouble?.let { (title, message) ->
        AlertDialog({ flow.trouble = null }, { TextButton({ flow.trouble = null }) { Text(loc("OK")) } }, title = { Text(title) }, text = { Text(message) })
    }
}
