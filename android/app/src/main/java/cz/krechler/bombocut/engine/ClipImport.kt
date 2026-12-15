// A picked video or picture as a clip (iOS makeClips): videos are copied in as they are, a picture becomes a still
// video (StillVideo) so it plays like any clip, Settings > Defaults decides how long.
package cz.krechler.bombocut.engine

import android.content.Context
import android.net.Uri
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.Media
import cz.krechler.bombocut.model.Probe
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext

object ClipImport {
    suspend fun clip(context: Context, uri: Uri): Pair<Clip, Probe>? {
        val type = context.contentResolver.getType(uri) ?: ""
        // an animated GIF: a movie that repeats it (iOS 1.5 05 GifVideo), its loop remembered
        if (type == "image/gif") {
            val gif = Media.copyIn(context, uri)
            val made = gif?.let { GifVideo.make(context, it) }
            gif?.delete()
            if (made != null) {
                val len = GifVideo.startLength(made.loop, cz.krechler.bombocut.model.Defaults.stillLength, made.length)
                val c = cz.krechler.bombocut.model.Clip(mediaFile = made.file.name, sourceDuration = made.length, outPoint = len,
                                                        aspect = made.w.toDouble() / made.h, loop = made.loop).copy(fill = Defaults.fillNewClips)
                return c to Probe(made.length, made.w, made.h)
            }
        }
        if (type.startsWith("image/")) {
            // decoded the right way up (ImageDecoder applies the photo's rotation flag)
            val bmp = withContext(Dispatchers.IO) {
                runCatching {
                    android.graphics.ImageDecoder.decodeBitmap(android.graphics.ImageDecoder.createSource(context.contentResolver, uri)) { d, _, _ ->
                        d.allocator = android.graphics.ImageDecoder.ALLOCATOR_SOFTWARE
                    }
                }.getOrNull()
            } ?: return null
            val f = StillVideo.make(context, bmp) ?: return null
            val c = StillVideo.clip(f, bmp.width, bmp.height).copy(fill = Defaults.fillNewClips)
            return c to Probe(c.duration, bmp.width, bmp.height)
        }
        val f = Media.copyIn(context, uri) ?: return null
        val made = Media.videoClip(f)
        if (made == null) f.delete()
        return made
    }
}
