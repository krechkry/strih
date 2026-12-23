// One export from start to end (iOS ExportSheet's phases and start()): the checklist, the progress, and what the page
// shows when it's done, failed or was too heavy.
package cz.krechler.bombocut.editor

import android.content.ClipData
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.core.content.FileProvider
import cz.krechler.bombocut.app.WorkSteps
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.EndCard
import cz.krechler.bombocut.engine.ExportGuard
import cz.krechler.bombocut.engine.ExportSettings
import cz.krechler.bombocut.engine.Exporter
import cz.krechler.bombocut.model.EditEffort
import cz.krechler.bombocut.model.FileProgress
import cz.krechler.bombocut.model.Project
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import java.io.File

class ExportRun(private val context: Context, private val scope: CoroutineScope) {
    sealed class Phase {
        data object Setup : Phase()
        data object Exporting : Phase()
        /** `video`: to share it, in the gallery or (when it couldn't be saved) in the cache. */
        data class Done(val video: Uri?, val saved: Boolean, val notes: List<String>, val meme: String) : Phase()
        data class Failed(val message: String) : Phase()
        data object TooHeavy : Phase()
    }

    var phase by mutableStateOf<Phase>(Phase.Setup)
        private set
    var progress by mutableDoubleStateOf(0.0)
        private set
    var work by mutableStateOf<WorkSteps?>(null)
        private set
    private var job: Job? = null
    val running: Boolean get() = phase == Phase.Exporting

    fun start(project: Project, settings: ExportSettings) {
        if (running) return
        val w = WorkSteps("Exporting", listOf("Getting clips and sound ready", "Building the timeline", "Rendering the video", "Saving to Photos"))
        work = w
        progress = 0.0
        phase = Phase.Exporting
        val length = (settings.range?.clamped(project.duration)?.length ?: project.duration) + if (settings.endCard) EndCard.length else 0.0
        val frames = maxOf(1, (length * settings.fps).toInt())
        job = scope.launch {
            val r = Exporter.render(context, project, settings, work = w) { p ->
                if (running && p > progress) progress = p
                w.working(2, locf("Frame %lld of %lld", minOf(frames, (p * frames).toInt()), frames), p)
            }
            phase = when (r) {
                is Exporter.Result.Failed -> if (r.heavy) Phase.TooHeavy else Phase.Failed(r.message)
                is Exporter.Result.Saved -> {
                    progress = 1.0
                    w.done(2, locf("%lld frames", frames))
                    done(project, settings, r, w)
                }
            }
        }
    }

    /** The export stops and the page goes straight back to the settings (it never waits for the encoder to wind down). */
    fun cancel() { job?.cancel(); job = null; phase = Phase.Setup }

    fun back() { phase = Phase.Setup }

    private suspend fun done(project: Project, settings: ExportSettings, r: Exporter.Result.Saved, w: WorkSteps): Phase.Done {
        val name = project.name.replace(Regex("[/\\\\:*?\"<>|]"), "-").trim().ifEmpty { "BOMBOCUT" }
        w.working(3, loc("Copying the video into your library…"), 0.0)
        val uri = withContext(Dispatchers.IO) { Exporter.toGallery(context, r.file, name, FileProgress { w.working(3, null, it) }) }
        val notes = mutableListOf<String>()
        if (uri == null) notes += loc("Couldn't save the video.")
        if (r.sdrFallback) notes += loc("This phone can't record HDR video, so it was saved in standard color (SDR).")
        r.smaller?.let { (a, b) ->
            val upright = project.canvas.ratioH > project.canvas.ratioW
            notes += locf(if (settings.hevc) "This phone could only write %lldx%lld in this codec, smaller than asked. H.264 may go bigger."
                          else "This phone could only write %lldx%lld, smaller than asked.", if (upright) minOf(a, b) else maxOf(a, b), if (upright) maxOf(a, b) else minOf(a, b))
        }
        w.done(3)
        return Phase.Done(uri ?: withContext(Dispatchers.IO) { keep(r.file, name) }, uri != null, notes, EditEffort.doneMeme(project))
    }

    /** Not in the gallery: the video waits where it can be shared from, until the next export. */
    private fun keep(file: File, name: String): Uri? = runCatching {
        val f = File(ExportGuard.shareFolder(context).apply { mkdirs() }, "$name.mp4")
        if (!file.renameTo(f)) { file.copyTo(f, overwrite = true); file.delete() }
        FileProvider.getUriForFile(context, context.packageName + ".files", f)
    }.getOrNull()

    companion object {
        fun share(context: Context, video: Uri) {
            val i = Intent(Intent.ACTION_SEND).setType("video/mp4").putExtra(Intent.EXTRA_STREAM, video).addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            i.clipData = ClipData.newRawUri(null, video)
            context.startActivity(Intent.createChooser(i, null).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }
    }
}
