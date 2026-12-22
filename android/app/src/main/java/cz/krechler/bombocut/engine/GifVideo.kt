// Ported in spirit from Bombocut/Engine/GifVideo.swift (iOS 1.5 05): an animated GIF picked as a clip becomes a movie
// that repeats it (about half a minute of whole loops), so it plays, trims and stretches like any clip, and the clip
// remembers one loop's length (`loop`) like iOS. Android-obdoba: the frames are read 15 times a second and laid on
// black (Android's video encoder has no see-through), made into H.264 with Media3 Transformer from the pictures.
@file:Suppress("DEPRECATION")
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import androidx.media3.common.MediaItem
import androidx.media3.common.MimeTypes
import androidx.media3.transformer.Composition
import androidx.media3.transformer.EditedMediaItem
import androidx.media3.transformer.EditedMediaItemSequence
import androidx.media3.transformer.ExportException
import androidx.media3.transformer.ExportResult
import androidx.media3.transformer.Transformer
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.suspendCancellableCoroutine
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID
import kotlin.coroutines.resume

object GifVideo {
    class Made(val file: File, val loop: Double, val length: Double, val w: Int, val h: Int)

    /** About this much of loops in the file (whole loops, at least 2). */
    const val room = 30.0
    private const val fps = 15

    /** The movie for an animated GIF at `gif`, null when it isn't one (then it goes in as a picture). */
    suspend fun make(context: Context, gif: File): Made? {
        val m = withContext(Dispatchers.IO) { GifFile.movie(gif) } ?: return null
        val loop = m.duration() / 1000.0
        val n = maxOf(1, minOf(300, Math.round(loop * fps).toInt()))
        val w = maxOf(2, m.width() / 2 * 2); val h = maxOf(2, m.height() / 2 * 2)
        val dir = File(context.cacheDir, "gif-" + UUID.randomUUID()).also { it.mkdirs() }
        val frames = withContext(Dispatchers.IO) {
            (0 until n).map { k ->
                val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
                val c = Canvas(b)
                c.drawColor(Color.BLACK)
                m.setTime((k * m.duration() / n))
                m.draw(c, 0f, 0f)
                val f = File(dir, "f$k.jpg")
                f.outputStream().use { b.compress(Bitmap.CompressFormat.JPEG, 92, it) }
                b.recycle()
                f
            }
        }
        val loops = maxOf(2, Math.round(room / loop).toInt())
        // each frame shown 1/15 s; the ms rounded so the loops don't drift
        val items = ArrayList<EditedMediaItem>()
        var at = 0L
        for (i in 0 until loops * n) {
            val next = Math.round((i + 1) * 1000.0 * loop / n)
            items += EditedMediaItem.Builder(MediaItem.Builder().setUri(android.net.Uri.fromFile(frames[i % n]))
                .setImageDurationMs(maxOf(1L, next - at)).build()).setFrameRate(30).build()
            at = next
        }
        Paths.ensure()
        val out = Paths.mediaFile("gif-" + UUID.randomUUID().toString().uppercase() + ".mp4")
        val ok = withContext(Dispatchers.Main) {
            suspendCancellableCoroutine { cont ->
                val t = Transformer.Builder(context).setVideoMimeType(MimeTypes.VIDEO_H264)
                    .addListener(object : Transformer.Listener {
                        override fun onCompleted(composition: Composition, exportResult: ExportResult) { if (cont.isActive) cont.resume(true) }
                        override fun onError(composition: Composition, exportResult: ExportResult, exportException: ExportException) {
                            android.util.Log.w("Bombocut", "gif video failed", exportException)
                            if (cont.isActive) cont.resume(false)
                        }
                    }).build()
                t.start(Composition.Builder(EditedMediaItemSequence.Builder(items).experimentalSetForceAudioTrack(true).build()).build(), out.path)
                cont.invokeOnCancellation { t.cancel() }
            }
        }
        dir.deleteRecursively()
        if (!ok) { out.delete(); return null }
        return Made(out, loop, loops * loop, w, h)
    }

    /** The first length of a new GIF clip or layer (iOS GifLoop.startLength): whole loops, at least `atLeast` seconds,
     *  never past `most` (then the whole loops that fit, or what room there is). */
    fun startLength(loop: Double, atLeast: Double, most: Double): Double {
        if (loop <= 0.02) return minOf(atLeast, most)
        var l = maxOf(1.0, Math.ceil(atLeast / loop - 1e-6)) * loop
        while (l > most + 1e-6 && l - loop > 0.02) l -= loop
        return minOf(l, most)
    }

    /** How long a frame shows as browsers play it: no delay, or a tiny one, is a tenth of a second (iOS GifLoop). */
    fun playedDelay(d: Double?): Double = if (d == null || d < 0.02) 0.1 else d
}
