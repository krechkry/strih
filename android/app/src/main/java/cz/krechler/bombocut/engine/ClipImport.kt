// Picked videos and pictures as clips (iOS Media.importFiles + makeClips): videos are copied in as they are, a picture
// becomes a still video (StillVideo) so it plays like any clip, Settings > Defaults decides how long. A file imported
// before uses the copy that is here. Every file reports to its row of the checklist (WorkSteps).
package cz.krechler.bombocut.engine

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.WorkSteps
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.DiskSpace
import cz.krechler.bombocut.model.ImportedFiles
import cz.krechler.bombocut.model.Media
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Probe
import cz.krechler.bombocut.model.ProjectFile
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

object ClipImport {
    /** A picked file the way the picker describes it. */
    data class Picked(val uri: Uri, val name: String, val size: Long, val modified: Long, val type: String, val seconds: Double? = null) {
        val fingerprint: String? get() = ImportedFiles.fingerprint(name, size, modified)
        val isGif: Boolean get() = type == "image/gif"
        val isImage: Boolean get() = type.startsWith("image/")
    }

    /** `problems`: what to tell at the end, null when all of it came in. */
    class Result(val clips: List<Clip>, val first: Probe?, val problems: String?)

    private class Cancelled : Exception()

    suspend fun look(context: Context, uris: List<Uri>): List<Picked> = withContext(Dispatchers.IO) { uris.map { look(context, it) } }

    private fun look(context: Context, uri: Uri): Picked {
        var name: String? = null; var size = -1L; var modified = 0L; var ms: Long? = null
        runCatching {
            context.contentResolver.query(uri, null, null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    fun col(n: String) = c.getColumnIndex(n).takeIf { it >= 0 && !c.isNull(it) }
                    name = col(OpenableColumns.DISPLAY_NAME)?.let { c.getString(it) }
                    size = col(OpenableColumns.SIZE)?.let { c.getLong(it) } ?: -1L
                    // Files says when it was changed, the photo picker when it was taken
                    modified = (col("last_modified") ?: col("date_taken_ms") ?: col("datetaken"))?.let { c.getLong(it) } ?: 0L
                    ms = (col("duration_millis") ?: col("duration"))?.let { c.getLong(it) }
                }
            }
        }
        val type = runCatching { context.contentResolver.getType(uri) }.getOrNull()
        val title = name ?: uri.lastPathSegment?.substringAfterLast('/') ?: ""
        return Picked(uri, title, size, modified, type?.takeIf { it != "application/octet-stream" } ?: byName(title) ?: "", ms?.takeIf { it > 0 }?.let { it / 1000.0 })
    }

    private fun ext(name: String) = name.substringAfterLast('.', "").lowercase()
    private fun byName(name: String): String? = MimeTypeMap.getSingleton().getMimeTypeFromExtension(ext(name))

    /** One checklist row per file: its name, or "Video 1 · 14.0s" and "Photo 2" for the gallery's (their names say nothing). */
    fun steps(picked: List<Picked>, gallery: Boolean): WorkSteps = WorkSteps("Importing media", picked.mapIndexed { k, p -> title(p, k, gallery) })

    fun title(p: Picked, k: Int, gallery: Boolean): String = when {
        !gallery && p.name.isNotEmpty() -> p.name
        p.isImage -> locf("Photo %lld", k + 1)
        p.seconds != null -> locf("Video %lld · %@", k + 1, Fmt.duration(p.seconds))
        else -> locf("Item %lld", k + 1)
    }

    /** The files as clips, one after another in the picked order; null when it was cancelled (its copies are gone then). */
    suspend fun clips(context: Context, picked: List<Picked>, work: WorkSteps): Result? {
        val fresh = mutableSetOf<String>()
        val clips = mutableListOf<Clip>()
        var first: Probe? = null
        val failed = mutableListOf<String>()
        var noSpace: Long? = null
        var told = 0
        fun stop() {
            fresh.forEach { Paths.mediaFile(it).delete() }
            ImportedFiles.forget(fresh)
        }
        try {
            for ((k, p) in picked.withIndex()) {
                if (work.cancelled) throw Cancelled()
                val made = try { one(context, p, k, work) { fresh += it.name } } catch (e: java.io.IOException) {
                    if (DiskSpace.isFull(e)) noSpace = maxOf(noSpace ?: 0, DiskSpace.margin)
                    if (e is Full) noSpace = maxOf(noSpace ?: 0, e.bytes)
                    work.failed(k, loc("Couldn't copy it")); null
                }
                // (one with a longer reason is in work.problems)
                if (made == null) { if (work.problems.size == told) failed += work.steps[k].title; told = work.problems.size; continue }
                if (first == null) first = made.second
                clips += made.first
                work.done(k, WorkSteps.clipInfo(made.second.width, made.second.height))
            }
            if (work.cancelled) throw Cancelled()
        } catch (e: Cancelled) {
            stop(); return null
        } catch (e: CancellationException) {
            stop(); throw e
        }
        return Result(clips, first, problems(clips.size, failed, noSpace, work.problems))
    }

    /** What didn't come in, by name (only the reason when nothing did). `why`: files left out for a reason of their own. */
    fun problems(clips: Int, failed: List<String>, noSpace: Long?, why: List<String> = emptyList()): String? {
        if (failed.isEmpty() && why.isEmpty()) return null
        val space = noSpace?.let { locf("Not enough free space. Free up %@ and try again.", ProjectFile.Failure.size(it)) }
        val what = when {
            failed.isEmpty() -> null
            clips == 0 && space == null && why.isEmpty() -> loc("None of the picked files could be opened as video or picture.")
            else -> locf("%lld files couldn't be opened.", failed.size) + "\n" + failed.joinToString("\n")
        }
        return (why + listOfNotNull(space, what)).joinToString("\n\n")
    }

    private class Full(val bytes: Long) : java.io.IOException("ENOSPC")

    private suspend fun one(context: Context, p: Picked, k: Int, work: WorkSteps, made: (File) -> Unit): Pair<Clip, Probe>? {
        // imported before and its copy is still here: use that one, nothing copied twice
        p.fingerprint?.let { ImportedFiles.existing(it) }?.let { known ->
            work.working(k, loc("Already in BOMBOCUT"), 1.0)
            withContext(Dispatchers.IO) { Media.videoClip(known) }?.let { return if (undecodable(known, k, work)) null else it }
        }
        // an animated GIF: a movie that repeats it (iOS 1.5 05 GifVideo), its loop remembered
        if (p.isGif) {
            work.working(k, loc("Turning the GIF into a clip…"))
            val gif = copyIn(context, p, work) { }
            val movie = try { GifVideo.make(context, gif) } finally { gif.delete() }
            if (movie != null) {
                made(movie.file)
                val len = GifVideo.startLength(movie.loop, Defaults.stillLength, movie.length)
                val c = Clip(mediaFile = movie.file.name, sourceDuration = movie.length, outPoint = len,
                             aspect = movie.w.toDouble() / movie.h, loop = movie.loop).copy(fill = Defaults.fillNewClips)
                return c to Probe(movie.length, movie.w, movie.h)
            }
        }
        if (p.isImage) {
            work.working(k, loc("Turning the photo into a clip…"))
            // decoded the right way up (ImageDecoder applies the photo's rotation flag)
            val bmp = withContext(Dispatchers.IO) {
                runCatching {
                    android.graphics.ImageDecoder.decodeBitmap(android.graphics.ImageDecoder.createSource(context.contentResolver, p.uri)) { d, _, _ ->
                        d.allocator = android.graphics.ImageDecoder.ALLOCATOR_SOFTWARE
                    }
                }.getOrNull()
            }
            val f = bmp?.let { StillVideo.make(context, it) }
            if (f == null) { work.failed(k, loc("Couldn't open it")); return null }
            made(f)
            val c = StillVideo.clip(f, bmp.width, bmp.height).copy(fill = Defaults.fillNewClips)
            return c to Probe(c.duration, bmp.width, bmp.height)
        }
        work.working(k, loc("Copying into BOMBOCUT…"), if (p.size > 0) 0.0 else null)
        val f = copyIn(context, p, work) { work.working(k, null, it) }
        made(f)
        work.working(k, loc("Reading the clip…"))
        val clip = withContext(Dispatchers.IO) { Media.videoClip(f) }
        if (undecodable(f, k, work)) { f.delete(); return null }
        if (clip == null) { f.delete(); work.failed(k, loc("Couldn't open it")); return null }
        p.fingerprint?.let { ImportedFiles.remember(it, f) }
        return clip
    }

    /** A camera format this phone has no decoder for: said out loud instead of a black clip. */
    private suspend fun undecodable(f: File, k: Int, work: WorkSteps): Boolean {
        val why = withContext(Dispatchers.IO) { CameraVideo.problem(f) } ?: return false
        work.failed(k, loc("Couldn't open it"), why)
        return true
    }

    /** Copies the file into Media/ under a new name; throws an IOException when it can't, Cancelled when that was tapped. */
    private suspend fun copyIn(context: Context, p: Picked, work: WorkSteps, progress: (Double) -> Unit): File = withContext(Dispatchers.IO) {
        Paths.ensure()
        if (p.size > 0) DiskSpace.short(p.size + DiskSpace.margin, DiskSpace.free(Paths.media))?.let { throw Full(it) }
        val ext = MimeTypeMap.getSingleton().getExtensionFromMimeType(p.type) ?: ext(p.name).ifEmpty { "mp4" }
        val dest = Paths.mediaFile(UUID.randomUUID().toString().uppercase() + "." + ext.lowercase())
        try {
            (context.contentResolver.openInputStream(p.uri) ?: throw java.io.IOException("no stream")).use { input ->
                dest.outputStream().use { out ->
                    val b = ByteArray(1 shl 18)
                    var done = 0L; var told = 0L
                    while (true) {
                        if (work.cancelled) throw Cancelled()
                        coroutineContext[kotlinx.coroutines.Job]?.let { if (!it.isActive) throw CancellationException("left") }
                        val n = input.read(b)
                        if (n < 0) break
                        out.write(b, 0, n)
                        done += n
                        // the ring moves in whole percents
                        if (p.size > 0 && done - told > p.size / 100) { told = done; progress(done.toDouble() / p.size) }
                    }
                }
            }
            dest
        } catch (e: Exception) {
            dest.delete()
            // a file its app won't hand out counts as one that can't be copied
            if (e is SecurityException || e is IllegalArgumentException || e is IllegalStateException && e !is CancellationException) throw java.io.IOException(e)
            throw e
        }
    }
}
