// Photos and freeze frames in the Composition (CompositionBuilder.item). iOS plays the still video (one frame a
// second): AVFoundation's compositor draws every output frame anyway. Media3 makes output frames from its inputs, so
// a 1 fps video would show texts, captions and transitions over it at one frame a second. So Android plays the
// picture itself as a Media3 image input at the project's frame rate, with the clip's look and fit / fill like video.
// The picture comes from StillMaker (made at import, or taken from the still video before the editor opens). Without
// it the still video plays as it is.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.net.Uri
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.effect.Presentation
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.Effects
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.StillVideo
import java.io.File
import kotlin.math.roundToLong

/** The picture to play for a still clip, when it is there. */
internal fun stillPicture(c: Clip): File? =
    if (!c.still) null else StillVideo.picture(c.mediaFile)?.takeIf { it.exists() && it.length() > 0 }

/** A still clip as an image input `length` seconds long, `fps` frames a second, placed like a video clip. */
internal fun stillItem(c: Clip, picture: File, length: Double, width: Int, height: Int, fps: Int): EditedMediaItem {
    val ms = maxOf(1L, (length * 1000).roundToLong())
    val media = MediaItem.Builder()
        .setUri(Uri.fromFile(picture))
        .setMimeType(MimeTypes.IMAGE_JPEG)
        .setImageDurationMs(ms)
        .build()
    val layout = if (c.fill) Presentation.LAYOUT_SCALE_TO_FIT_WITH_CROP else Presentation.LAYOUT_SCALE_TO_FIT
    val video = listOfNotNull(LookLut.effect(c.look(c.inPoint).effects), Presentation.createForWidthAndHeight(width, height, layout))
    return EditedMediaItem.Builder(media)
        .setFrameRate(fps)
        .setDurationUs(ms * 1000)
        .setEffects(Effects(emptyList(), video))
        .build()
}
