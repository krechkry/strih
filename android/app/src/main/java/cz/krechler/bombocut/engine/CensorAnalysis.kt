// The analyses behind Censor Blur and Censor Bar (iOS 1.5 09 and 11, CensorTracker / CensorFaces / CensorEyes with
// Apple's Vision). Android-obdoba, all offline in the phone: the drawn area (or the picked target) is followed with the
// same point tracker as Track (Analyzer.pin), faces and eyes come from Android's own face finder (android.media.
// FaceDetector: the middle between the eyes and their distance), a few times a second, joined into paths like iOS.
// The results are stored with the effect exactly like iOS's, so a clip analysed on either phone plays the same.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.graphics.PointF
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
import kotlin.math.cos
import kotlin.math.sin

object CensorAnalysis {
    /** The drawn box followed from `anchor` through t0...t1 (normalized upright source, top-left origin). */
    suspend fun area(file: String, t0: Double, t1: Double, anchor: Double, box: CensorBox, progress: (Double) -> Unit): CensorAreaTrack {
        val pins = Analyzer.pin(cz.krechler.bombocut.model.Paths.mediaFile(file), t0, t1, anchor, listOf(box.x, box.y, box.w, box.h), progress)
        val samples = pins.map { TrackSample(it.t, it.x, it.y, box.w * it.z, box.h * it.z) }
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

    /** One frame: the faces (boxes as TrackSample centers) and the eyes, normalized. */
    fun find(img: RgbImage): Pair<List<TrackSample>, List<EyeSample>> {
        // the face finder wants an even width and RGB 565
        val w = img.w / 2 * 2; val h = img.h
        if (w < 8 || h < 8) return emptyList<TrackSample>() to emptyList()
        val px = if (w == img.w) img.px else IntArray(w * h) { i -> img.px[(i / w) * img.w + i % w] }
        val bm = Bitmap.createBitmap(px, w, h, Bitmap.Config.ARGB_8888).copy(Bitmap.Config.RGB_565, false)
        val out = arrayOfNulls<FaceDetector.Face>(8)
        val n = runCatching { FaceDetector(w, h, out.size).findFaces(bm, out) }.getOrDefault(0)
        bm.recycle()
        val boxes = ArrayList<TrackSample>(); val pairs = ArrayList<EyeSample>()
        val mid = PointF()
        for (i in 0 until n) {
            val f = out[i] ?: continue
            if (f.confidence() < 0.3f) continue
            f.getMidPoint(mid)
            val ed = f.eyesDistance().toDouble()
            val turn = runCatching { f.pose(FaceDetector.Face.EULER_Z).toDouble() }.getOrDefault(0.0) * Math.PI / 180
            val dx = cos(turn) * ed / 2; val dy = sin(turn) * ed / 2
            val cx = mid.x.toDouble(); val cy = mid.y.toDouble()
            pairs += EyeSample(0.0, (cx - dx) / w, (cy - dy) / h, (cx + dx) / w, (cy + dy) / h)
            // the face around the eyes (Vision's face box is about twice the eyes' distance wide, a bit taller, lower)
            boxes += TrackSample(0.0, cx / w, (cy + 0.35 * ed) / h, 2.0 * ed / w, 2.3 * ed / h)
        }
        return boxes to pairs
    }
}
