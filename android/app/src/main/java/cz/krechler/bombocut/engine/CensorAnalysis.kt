// The analyses behind Censor Blur and Censor Bar (iOS 1.5 09 and 11, CensorTracker / CensorFaces / CensorEyes with
// Apple's Vision). Android-obdoba, all offline in the phone: the drawn area (or the picked target) is followed with the
// same point tracker as Track (Analyzer.pin), faces and eyes come from Android's own face finder (android.media.
// FaceDetector: the middle between the eyes and their distance), a few times a second, joined into paths like iOS.
// The results are stored with the effect exactly like iOS's, so a clip analysed on either phone plays the same.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.graphics.BitmapShader
import android.graphics.Canvas
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PointF
import android.graphics.Shader
import android.media.FaceDetector
import cz.krechler.bombocut.model.CensorAreaTrack
import cz.krechler.bombocut.model.CensorBox
import cz.krechler.bombocut.model.CensorEyeTrack
import cz.krechler.bombocut.model.CensorEyes
import cz.krechler.bombocut.model.CensorFaceTrack
import cz.krechler.bombocut.model.CensorFaces
import cz.krechler.bombocut.model.CensorPath
import cz.krechler.bombocut.model.EyeSample
import cz.krechler.bombocut.model.TrackSample
import java.io.File

object CensorAnalysis {
    /** The drawn box followed from `anchor` through t0...t1 (normalized upright source, top-left origin). */
    suspend fun area(file: String, t0: Double, t1: Double, anchor: Double, box: CensorBox, progress: (Double) -> Unit): CensorAreaTrack {
        val pins = Analyzer.pin(cz.krechler.bombocut.model.Paths.mediaFile(file), t0, t1, anchor, listOf(box.x, box.y, box.w, box.h), progress)
        val samples = cz.krechler.bombocut.model.ClipFollow.samples(pins, box.w, box.h)
        return CensorAreaTrack(file, t0, t1, anchor, box, CensorPath.steady(samples))
    }

    /** Faces and pairs of eyes, `rate` times a second. */
    suspend fun facesAndEyes(file: String, t0: Double, t1: Double, rate: Double = 8.0,
                             progress: (Double) -> Unit): Pair<CensorFaceTrack, CensorEyeTrack> {
        val faces = ArrayList<Pair<Double, List<TrackSample>>>()
        val eyes = ArrayList<Pair<Double, List<EyeSample>>>()
        val total = maxOf(t1 - t0, 0.01)
        FrameReader.readRgb(cz.krechler.bombocut.model.Paths.mediaFile(file), t0, maxOf(t1, t0 + 0.05), 480, rate) { t, img ->
            if (t > t1 + 1e-3) return@readRgb
            val found = find(img)
            faces += t to found.first
            eyes += t to found.second
            progress(((t - t0) / total).coerceIn(0.0, 1.0))
        }
        progress(1.0)
        return CensorFaceTrack(file, t0, t1, CensorFaces.link(faces)) to CensorEyeTrack(file, t0, t1, CensorEyes.link(eyes))
    }

    /** One frame: the faces (boxes as TrackSample centers) and the eyes, normalized. The phone's face finder is easily put
     *  off (a head a little on its side, a face cut by the edge of the picture), so it looks at the frame a few times:
     *  with a mirrored border around it, straight and tilted, in several sizes. What at least two looks agree on is a face. */
    fun find(img: RgbImage): Pair<List<TrackSample>, List<EyeSample>> {
        if (img.w < 8 || img.h < 8) return emptyList<TrackSample>() to emptyList()
        // the frames read from a file have no alpha (0xRRGGBB): without it the bitmap is black
        val src = Bitmap.createBitmap(IntArray(img.px.size) { img.px[it] or (0xFF shl 24) }, img.w, img.h, Bitmap.Config.ARGB_8888)
        val seen = ArrayList<FaceVotes.Eyes>()
        for ((tilt, side) in LOOKS) look(src, tilt, side, seen)
        src.recycle()
        val w = img.w.toDouble(); val h = img.h.toDouble()
        val eyes = FaceVotes.agreed(seen).filter { it.x > -0.02 * w && it.x < 1.02 * w && it.y > 0 && it.y < h }
        return eyes.map { e ->
            // the face around the eyes (Vision's face box is about twice the eyes' distance wide, a bit taller, lower)
            TrackSample(0.0, e.x / w, (e.y + 0.35 * e.apart) / h, 2.0 * e.apart / w, 2.3 * e.apart / h)
        } to eyes.map { e -> EyeSample(0.0, (e.x - e.apart / 2) / w, e.y / h, (e.x + e.apart / 2) / w, e.y / h) }
    }

    /** The looks at one frame: the tilt in degrees and the long side in pixels. */
    private val LOOKS = listOf(0f to 240, 0f to 360, 0f to 480, -12f to 360, 12f to 360, -12f to 480, 12f to 480)
    private const val BORDER = 0.3

    private fun look(src: Bitmap, tilt: Float, side: Int, into: ArrayList<FaceVotes.Eyes>) {
        val k = side.toFloat() / maxOf(src.width, src.height)
        // the face finder wants an even width and RGB 565
        val w = maxOf(8, (src.width * k * (1 + 2 * BORDER) / 2).toInt() * 2); val h = maxOf(8, (src.height * k * (1 + 2 * BORDER)).toInt())
        val there = Matrix().apply {
            setScale(k, k)
            postTranslate((w - src.width * k) / 2, (h - src.height * k) / 2)
            postRotate(tilt, w / 2f, h / 2f)
        }
        val back = Matrix().also { there.invert(it) }
        val bm = Bitmap.createBitmap(w, h, Bitmap.Config.RGB_565)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG).apply {
            shader = BitmapShader(src, Shader.TileMode.MIRROR, Shader.TileMode.MIRROR).apply { setLocalMatrix(there) }
        }
        Canvas(bm).drawRect(0f, 0f, w.toFloat(), h.toFloat(), paint)
        val out = arrayOfNulls<FaceDetector.Face>(8)
        val n = runCatching { FaceDetector(w, h, out.size).findFaces(bm, out) }.getOrDefault(0)
        bm.recycle()
        val mid = PointF(); val at = FloatArray(2)
        for (i in 0 until n) {
            val f = out[i] ?: continue
            if (f.confidence() < 0.3f) continue
            f.getMidPoint(mid)
            at[0] = mid.x; at[1] = mid.y
            back.mapPoints(at)
            into += FaceVotes.Eyes(at[0].toDouble(), at[1].toDouble(), f.eyesDistance().toDouble() / k)
        }
    }
}

/** Puts together what several looks at one frame saw (pixels of the frame). */
object FaceVotes {
    /** The middle between the eyes and how far apart they are. */
    data class Eyes(val x: Double, val y: Double, val apart: Double)

    /** The faces at least two looks agree on, averaged. A single sighting is almost always a mistake. */
    fun agreed(seen: List<Eyes>): List<Eyes> {
        val groups = ArrayList<ArrayList<Eyes>>()
        for (e in seen) {
            val g = groups.firstOrNull { same(it[0], e) }
            if (g != null) g += e else groups += arrayListOf(e)
        }
        return groups.filter { it.size >= 2 }.sortedByDescending { it.size }
            .map { g -> Eyes(g.sumOf { it.x } / g.size, g.sumOf { it.y } / g.size, g.sumOf { it.apart } / g.size) }
    }

    private fun same(a: Eyes, b: Eyes): Boolean {
        val big = maxOf(a.apart, b.apart)
        return kotlin.math.abs(a.x - b.x) < 0.5 * big && kotlin.math.abs(a.y - b.y) < 0.5 * big && minOf(a.apart, b.apart) > 0.55 * big
    }
}
