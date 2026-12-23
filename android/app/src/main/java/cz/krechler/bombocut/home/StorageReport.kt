// Ported from StorageReport in Bombocut/Home/StorageView.swift: the sizes of everything BOMBOCUT keeps on the phone, what
// can go, and the quiet tidying at launch.
package cz.krechler.bombocut.home

import android.content.Context
import cz.krechler.bombocut.engine.SpeechModel
import cz.krechler.bombocut.engine.TranslationPacks
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.ProjectStore
import java.io.File

data class StorageReport(val temp: Long = 0, val caches: Long = 0, val unused: Long = 0, val leftovers: Long = 0, val model: Long = 0,
                         val media: Long = 0, val projects: Long = 0, val total: Long = 0) {
    /** What one tap frees: temporary files, unused videos, caches and unfinished downloads. */
    val junk: Long get() = temp + unused + caches + leftovers

    companion object {
        fun size(f: File?): Long = if (f == null || !f.exists()) 0 else if (f.isFile) f.length() else f.listFiles()?.sumOf { size(it) } ?: 0

        fun make(context: Context, store: ProjectStore): StorageReport {
            val cache = context.cacheDir
            val (kept, unused) = (Paths.media.listFiles() ?: emptyArray()).partition(store.usedMedia())
            return StorageReport(temp = temp(cache).sumOf { size(it) }, caches = caches(cache).sumOf { size(it) }, unused = unused.sumOf { size(it) },
                                 leftovers = leftovers().sumOf { size(it) }, model = size(SpeechModel.folder), media = kept.sumOf { size(it) },
                                 projects = size(Paths.projects), total = size(context.filesDir) + size(cache) + size(context.noBackupFilesDir))
        }

        // Android has one folder for temporary files and caches: the temporary ones go by their names
        private val tempNames = listOf("export-", "mask-", "Unpack-", "gif-", "still-", "captions-", "proxy-", "sound-", "mix-")
        fun isTemp(name: String) = name == "share" || tempNames.any { name.startsWith(it) }

        /** Exports, caption audio, imports in progress, files being shared. */
        fun temp(cache: File): List<File> = cache.listFiles()?.filter { isTemp(it.name) } ?: emptyList()
        /** Masks, cleaned speech, beats, the system's own caches: made again when needed. */
        fun caches(cache: File): List<File> = cache.listFiles()?.filter { !isTemp(it.name) } ?: emptyList()

        /** Empties the caches; their folders stay (whoever writes there made them once, at start). */
        fun clearCaches(cache: File) = caches(cache).forEach { f -> if (f.isDirectory) f.listFiles()?.forEach { it.deleteRecursively() } else f.delete() }

        /** Older speech models and translation packs that never finished (not while one is coming). */
        fun leftovers(): List<File> = leftovers(SpeechModel.folder, TranslationPacks.folder, TranslationPacks.progress != null)
        fun leftovers(model: File, packs: File?, downloading: Boolean): List<File> =
            (model.parentFile?.listFiles()?.filter { it.name != model.name } ?: emptyList()) +
                if (downloading) emptyList() else packs?.listFiles()?.filter { it.isDirectory && !File(it, "meta.json").exists() } ?: emptyList()

        /** Launch: temporary files older than a day go by themselves. */
        fun tidyTemp(cache: File, now: Long = System.currentTimeMillis()) = temp(cache).forEach { if (it.lastModified() < now - 24 * 3600_000L) it.deleteRecursively() }
    }
}
