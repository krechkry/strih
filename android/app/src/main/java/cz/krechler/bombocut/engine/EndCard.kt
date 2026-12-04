// Ported from Bombocut/Engine/EndCard.swift (iOS 1.4): the BOMBOCUT end card, added after the last clip when
// exporting (switch on the export page). The iOS app's own outro (Resources/EndCard.mp4: 1 s, the green guy says
// "Bombocut", "Made with BOMBOCUT" under him, 9:16), copied into the app's assets at build time and fitted into the
// canvas like any clip.
package cz.krechler.bombocut.engine

import android.content.Context
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Project
import java.util.UUID

object EndCard {
    /** Same id as iOS: the card's clip in an export. */
    val clipID: UUID = UUID.fromString("B0B0CA7D-0000-4000-8000-00000000E0DC")
    /** The card's length (the export size estimate; the real length is read from the file). */
    const val length = 1.0
    /** Where the card sits among the media files (copied there once from the assets). */
    const val file = "endcard-v1.mp4"

    /** The card ready as a media file: copied from the assets the first time. False if it could not be. */
    fun prepare(context: Context): Boolean {
        val out = Paths.mediaFile(file)
        if (out.exists() && out.length() > 0) return true
        return runCatching {
            out.parentFile?.mkdirs()
            val tmp = java.io.File(out.parentFile, "$file.part")
            context.assets.open("endcard/EndCard.mp4").use { i -> tmp.outputStream().use { i.copyTo(it) } }
            tmp.renameTo(out)
        }.getOrDefault(false)
    }

    /** The card's real length, from the file (the usual length when it can't be read). */
    fun fileLength(): Double = runCatching {
        val r = android.media.MediaMetadataRetriever()
        try {
            r.setDataSource(Paths.mediaFile(file).path)
            r.extractMetadata(android.media.MediaMetadataRetriever.METADATA_KEY_DURATION)?.toDouble()?.div(1000)
        } finally { r.release() }
    }.getOrNull()?.takeIf { it > 0.1 } ?: length

    /** The project as exported with the card: one more clip after the last one, plain cut, nothing else moves. */
    fun appended(project: Project, length: Double = EndCard.length): Project {
        if (project.clips.isEmpty()) return project
        val card = Clip(mediaFile = file, sourceDuration = length).copy(id = clipID)
        return project.copy(clips = project.clips + card)
    }
}
