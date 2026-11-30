// Ported from Media.makeClips in Bombocut/Model/Storage.swift and Media.importFiles / checkPicked in
// Bombocut/Import/LegacyImport.swift (iOS 1.3.2): picked videos and photos become clips, in the order picked. Photos
// become still clips (StillMaker). A file picked again whose copy is still here is used again (ImportedFiles):
// nothing is copied or turned into a clip twice. Old camera formats (AVCHD, AVI, MKV) aren't converted on Android yet.
package cz.krechler.bombocut.home

import android.content.Context
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.engine.StillMaker
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.ImportedFiles
import cz.krechler.bombocut.model.Media
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.StillVideo
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

object MediaImport {
    /** A picked file and what its provider says about it (for the import memory). */
    data class Picked(val uri: Uri, val name: String?, val mime: String?, val fingerprint: String?)

    /** The clips, the size of the first one, and how many picked files couldn't be used. */
    data class Made(val clips: List<Clip>, val firstW: Int?, val firstH: Int?, val failed: Int)

    /** Name, size and change date of each picked file (blocking: call it off the main thread). */
    fun describe(context: Context, uris: List<Uri>): List<Picked> = uris.map { u ->
        var name: String? = null; var size: Long? = null; var modified: Long? = null
        runCatching {
            context.contentResolver.query(u, null, null, null, null)?.use { c ->
                if (c.moveToFirst()) {
                    fun col(n: String) = c.getColumnIndex(n).takeIf { it >= 0 && !c.isNull(it) }
                    col(OpenableColumns.DISPLAY_NAME)?.let { name = c.getString(it) }
                    col(OpenableColumns.SIZE)?.let { size = c.getLong(it) }
                    col(DocumentsContract.Document.COLUMN_LAST_MODIFIED)?.let { modified = c.getLong(it) }
                }
            }
        }
        Picked(u, name, runCatching { context.contentResolver.getType(u) }.getOrNull(), ImportedFiles.fingerprint(name, size, modified))
    }

    /** The picked files imported before whose copy is still here. */
    fun already(picked: List<Picked>): List<Picked> = picked.filter { p -> p.fingerprint?.let { ImportedFiles.existing(it) } != null }

    /**
     * Turns picked files into clips (iOS Media.makeClips): videos copied in, photos held as long as Settings >
     * Defaults says. `status` gets what is happening, for the New project card.
     */
    suspend fun makeClips(context: Context, picked: List<Picked>, status: (String) -> Unit): Made {
        val clips = mutableListOf<Clip>()
        var firstW: Int? = null; var firstH: Int? = null
        var failed = 0
        for ((n, p) in picked.withIndex()) {
            status(locf("Importing %lld of %lld", n + 1, picked.size))
            val made = clipFor(context, p, status)
            if (made == null) { failed++; continue }
            if (firstW == null) { firstW = made.second; firstH = made.third }
            clips += made.first
        }
        return Made(clips, firstW, firstH, failed)
    }

    /** One picked file as a clip with its size, or null when it can't be opened. */
    private suspend fun clipFor(context: Context, p: Picked, status: (String) -> Unit): Triple<Clip, Int, Int>? {
        // imported before and its copy is still here: use that one
        p.fingerprint?.let { fp -> ImportedFiles.existing(fp) }?.let { name ->
            status(loc("Already in BOMBOCUT"))
            known(name)?.let { return it }
        }
        val f = Media.copyIn(context, p.uri) ?: return null
        if (StillVideo.isImage(p.name ?: f.name, p.mime)) {
            status(loc("Turning the photo into a clip…"))
            val made = StillMaker.fromImage(context, f)
            f.delete()
            made ?: return null
            p.fingerprint?.let { ImportedFiles.remember(it, made.name) }
            val c = StillVideo.clip(made.name, made.width, made.height).copy(fill = Defaults.fillNewClips)
            return Triple(c, made.width, made.height)
        }
        status(loc("Reading the clip…"))
        val made = withContext(Dispatchers.IO) { Media.videoClip(f) }
        if (made == null) { f.delete(); return null }
        p.fingerprint?.let { ImportedFiles.remember(it, f.name) }
        return Triple(made.first, made.second.width, made.second.height)
    }

    /** A clip of a file already in Media/: a still video made from a photo, or a video. */
    private suspend fun known(name: String): Triple<Clip, Int, Int>? = withContext(Dispatchers.IO) {
        val file = Paths.mediaFile(name)
        val info = Media.probe(file) ?: return@withContext null
        if (name.startsWith("still-")) {
            StillMaker.ensurePicture(name)
            Triple(StillVideo.clip(name, info.width, info.height).copy(fill = Defaults.fillNewClips), info.width, info.height)
        } else {
            Media.videoClip(file)?.let { Triple(it.first, it.second.width, it.second.height) }
        }
    }
}
