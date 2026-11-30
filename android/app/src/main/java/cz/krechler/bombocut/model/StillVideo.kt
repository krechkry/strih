// Ported from Bombocut/Engine/StillVideo.swift (iOS 1.3.2): the stored side of photos and freeze frames.
// Like iOS, a photo becomes a "still video": the picture held for a minute, one frame a second, saved in Media/
// (engine/StillMaker.kt makes it). The clip is a normal clip with `still = true`, 2 s long, the rest of the minute
// there to stretch into. A project with stills opens the same on both phones: iOS plays the video, Android too.
// Android also keeps the picture itself next to it (a cache, Paths.stills), because Media3 plays a picture at the
// project's frame rate while a 1 fps video would hold texts, captions and transitions on it to one frame a second.
package cz.krechler.bombocut.model

import java.io.File
import kotlin.math.floor

object StillVideo {
    /** Length of the still video (seconds): the longest a still clip can be held. */
    const val length = 60.0
    const val defaultDuration = 2.0
    /** The longest side of the picture (4K). */
    const val maxSide = 3840

    private val imageExtensions = setOf("jpg", "jpeg", "png", "heic", "heif", "webp", "gif", "bmp", "dng", "avif", "tif", "tiff")

    /** A picture file (by its extension or its MIME type), not a video. */
    fun isImage(name: String, mime: String? = null): Boolean {
        if (mime != null) {
            if (mime.startsWith("image/")) return true
            if (mime.startsWith("video/")) return false
        }
        return name.substringAfterLast('.', "").lowercase() in imageExtensions
    }

    /** The picture's size in the still video: at most 4K, both sides even (encoders want that). */
    fun videoSize(w0: Int, h0: Int): Pair<Int, Int> {
        val k = minOf(1.0, maxSide.toDouble() / maxOf(w0, h0, 1))
        fun even(v: Double) = maxOf(2, floor(v * k / 2 + 0.5).toInt() * 2)
        return even(w0.toDouble()) to even(h0.toDouble())
    }

    /** iOS names its still videos `still-<UUID>.mov`; Android's are `still-<UUID>.mp4`. */
    fun newName(): String = "still-" + java.util.UUID.randomUUID().toString().uppercase() + ".mp4"

    /**
     * A clip for a still video: 2 s long (Settings > Defaults > Photo length), the rest of the minute there to stretch
     * into. `duration`: a freeze frame is always 2 s.
     */
    fun clip(mediaFile: String, width: Int, height: Int, duration: Double? = null): Clip {
        val c = Clip.new(mediaFile, length)
        return c.copy(
            outPoint = minOf(length, maxOf(0.2, duration ?: Defaults.stillLength)),
            still = true,
            aspect = if (height > 0) width.toDouble() / height else null,
        )
    }

    /** Where the picture of a still video is kept (rebuilt from the video when it is missing). */
    fun picture(mediaFile: String): File? = Paths.stills?.let { File(it, "$mediaFile.jpg") }
}
