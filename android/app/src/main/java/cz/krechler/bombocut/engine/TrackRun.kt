// Following a subject one way, stopping where it is lost (iOS Analyzer.trackRun, SubjectTracker ColorPrint / TrackFix):
// the shaky last frames are dropped and the editor goes to the frame where the box has to be fixed.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.FollowMode
import cz.krechler.bombocut.model.GrayImage
import cz.krechler.bombocut.model.PatchFollower
import cz.krechler.bombocut.model.TrackSample
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID
import kotlin.coroutines.coroutineContext
import kotlin.math.abs
import kotlin.math.exp

/** One run of the subject tracker: what it followed, and where it lost the subject (null: it got to the end). */
class TrackRun(val samples: List<TrackSample>, val lostAt: Double?)

/** Tracking stopped where it lost the subject: the box is fixed there, then it goes on the way it was going. */
data class TrackFix(val clipID: UUID, val forward: Boolean, val pending: List<Lost>, val settings: Settings) {
    data class Settings(val mode: FollowMode, val smooth: Double, val noBorders: Boolean?)
    /** `box` (source, [x, y, w, h]): not tracked yet (tracking stopped before this way was tried), nothing to fix here. */
    data class Lost(val t: Double, val forward: Boolean, val box: List<Double>? = null)
}

/**
 * The subject's colors, to notice when a tracker slides off it onto something that looks alike in grey but not in color.
 * A small histogram of the middle of the box: 12 hues for colored pixels, 3 greys for the rest.
 */
class ColorPrint(val h: FloatArray) {
    /** 0 (nothing alike) to 1 (the same colors): the Bhattacharyya coefficient of the two histograms. */
    fun likeness(o: ColorPrint): Float { var s = 0f; for (i in h.indices) s += kotlin.math.sqrt(h[i] * o.h[i]); return s }
    /** Moved a little towards `o` (light changes slowly). */
    fun blended(o: ColorPrint, k: Float) = ColorPrint(FloatArray(h.size) { h[it] * (1 - k) + o.h[it] * k })

    companion object {
        const val bins = 15
        /** `box`: [x, y, w, h] normalized, top left. Only the middle 70 % counts (the edges are often background). */
        fun of(img: RgbImage, box: List<Double>): ColorPrint? {
            val x0 = maxOf(0.0, (box[0] + box[2] * 0.15) * img.w); val x1 = minOf(img.w.toDouble(), (box[0] + box[2] * 0.85) * img.w)
            val y0 = maxOf(0.0, (box[1] + box[3] * 0.15) * img.h); val y1 = minOf(img.h.toDouble(), (box[1] + box[3] * 0.85) * img.h)
            if (x1 - x0 < 3 || y1 - y0 < 3) return null
            val n = 20
            val hist = FloatArray(bins)
            for (j in 0 until n) for (i in 0 until n) {
                val p = img.px[minOf(img.h - 1, (y0 + (j + 0.5) / n * (y1 - y0)).toInt()) * img.w + minOf(img.w - 1, (x0 + (i + 0.5) / n * (x1 - x0)).toInt())]
                val r = ((p shr 16) and 255) / 255f; val g = ((p shr 8) and 255) / 255f; val b = (p and 255) / 255f
                val mx = maxOf(r, g, b); val c = mx - minOf(r, g, b)
                if (c < 0.1f || mx < 0.12f) { hist[12 + (if (mx < 0.35f) 0 else if (mx < 0.7f) 1 else 2)] += 1f; continue }
                var hue = (if (mx == r) (g - b) / c else if (mx == g) 2 + (b - r) / c else 4 + (r - g) / c) / 6
                hue %= 1f; if (hue < 0) hue += 1f
                hist[minOf(11, (hue * 12).toInt())] += 1f
            }
            return ColorPrint(FloatArray(bins) { hist[it] / (n * n) })
        }
    }
}

/** Says when the subject is gone: the follower gave up for 8 frames in a row, or the colors were clearly not the
 *  subject's for 6. */
class LostWatch {
    private var colors: ColorPrint? = null
    private var off = 0

    /** How many of the last frames to drop (more than 0: lost). */
    fun step(missed: Int, now: ColorPrint?): Int {
        if (now != null) {
            val ref = colors
            if (ref == null) colors = now
            else {
                val like = ref.likeness(now)
                off = if (like < 0.4f) off + 1 else 0
                if (like > 0.75f) colors = ref.blended(now, 0.05f)
            }
        }
        return maxOf(if (missed >= 8) missed else 0, if (off >= 6) off else 0)
    }
}

/** Follows the subject in `box` (source, [x, y, w, h] normalized, at source time `from`) towards `to` (either way). `live`
 *  gets every followed frame. */
suspend fun Analyzer.trackRun(file: File, from: Double, to: Double, box: List<Double>, live: (TrackSample) -> Unit,
                              progress: (Double) -> Unit): TrackRun = withContext(Dispatchers.Default) {
    val total = maxOf(abs(to - from), 0.01)
    val out = ArrayList<TrackSample>()
    val watch = LostWatch()
    var follower: PatchFollower? = null
    var lostAt: Double? = null
    /** One frame: false = stop here, the subject is gone. */
    fun take(t: Double, g: GrayImage, c: RgbImage?): Boolean {
        val f = follower ?: PatchFollower(box, g.w.toDouble(), g.h.toDouble()).also { follower = it }
        f.step(g)
        val p = f.sample(t); val k = exp(p.z)
        val s = TrackSample(t, p.x, p.y, box[2] * k, box[3] * k)
        out += s
        live(s)
        progress(minOf(1.0, abs(t - from) / total))
        val drop = minOf(watch.step(f.missed, c?.let { ColorPrint.of(it, listOf(s.x - s.w / 2, s.y - s.h / 2, s.w, s.h)) }), out.size - 1)
        if (drop <= 0) return true
        lostAt = out[out.size - drop].t
        repeat(drop) { out.removeAt(out.lastIndex) }
        return false
    }
    class Lost : Exception()
    if (to >= from) {
        try {
            FrameReader.readBoth(file, from, maxOf(to, from + 0.05), 640, 320, 30.0) { t, g, c -> if (t <= to + 1e-3 && !take(t, g, c)) throw Lost() }
        } catch (e: Lost) { }
    } else {
        // backward, one short chunk at a time (frames are read forward, followed in reverse)
        var end = from + 0.05
        var first = true
        chunks@ while (end - to > 0.01) {
            coroutineContext.ensureActive()
            val start = maxOf(to, end - 1.0)
            val frames = ArrayList<Triple<Double, GrayImage, RgbImage?>>()
            val e = end; val f0 = first
            FrameReader.readBoth(file, start, end, 640, 320, 30.0) { t, g, c -> if (if (f0) t <= from + 1e-3 else t < e - 1e-3) frames += Triple(t, g, c) }
            first = false
            for ((t, g, c) in frames.asReversed()) { coroutineContext.ensureActive(); if (!take(t, g, c)) break@chunks }
            end = start
        }
    }
    progress(1.0)
    TrackRun(out.sortedBy { it.t }, lostAt)
}
