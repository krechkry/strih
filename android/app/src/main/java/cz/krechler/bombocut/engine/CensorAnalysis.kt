// The analyses behind Censor Blur and Censor Bar (iOS 1.5 09 and 11, CensorTracker / CensorFaces / CensorEyes with
// Apple's Vision). Android-obdoba, all offline in the phone: the drawn area (or the picked target) is followed with the
// same point tracker as Track (Analyzer.pin), faces and eyes come from a small face model (FaceFinder), a few times a
// second, joined into paths like iOS.
// The results are stored with the effect exactly like iOS's, so a clip analysed on either phone plays the same.
package cz.krechler.bombocut.engine

import android.content.Context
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
    suspend fun facesAndEyes(context: Context, file: String, t0: Double, t1: Double, rate: Double = 8.0,
                             progress: (Double) -> Unit): Pair<CensorFaceTrack, CensorEyeTrack> {
        val faces = ArrayList<Pair<Double, List<TrackSample>>>()
        val eyes = ArrayList<Pair<Double, List<EyeSample>>>()
        val total = maxOf(t1 - t0, 0.01)
        FrameReader.readRgb(cz.krechler.bombocut.model.Paths.mediaFile(file), t0, maxOf(t1, t0 + 0.05), 480, rate) { t, img ->
            if (t > t1 + 1e-3) return@readRgb
            val found = find(context, img)
            faces += t to found.first
            eyes += t to found.second
            progress(((t - t0) / total).coerceIn(0.0, 1.0))
        }
        progress(1.0)
        return CensorFaceTrack(file, t0, t1, CensorFaces.link(faces)) to CensorEyeTrack(file, t0, t1, CensorEyes.link(eyes))
    }

    /** One frame: the faces (boxes as TrackSample centers) and the eyes, normalized. */
    fun find(context: Context, img: RgbImage): Pair<List<TrackSample>, List<EyeSample>> {
        val w = img.w.toDouble(); val h = img.h.toDouble()
        val faces = FaceFinder.shared(context).find(img)
        // (Vision's face box, which the iPhone uses, is the same square, 5 % bigger)
        return faces.map { TrackSample(0.0, it.x / w, it.y / h, 1.05 * it.w / w, 1.05 * it.h / h) } to
            faces.map { f -> FaceFinder.eyes(f).let { (l, r) -> EyeSample(0.0, l.first / w, l.second / h, r.first / w, r.second / h) } }
    }
}
