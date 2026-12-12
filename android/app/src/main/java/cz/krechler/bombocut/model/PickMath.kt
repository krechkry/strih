// Custom mask (painted objects), the parts without a model. iOS lets Apple Vision split every frame into objects and
// keeps the ones the strokes touch (InstanceMap.pick); Android asks EfficientSAM for the object under a point instead
// (engine/PickMatter.kt). Each keep point that is not inside an object found already asks for one more object, with
// the remove points as "not this" points, so every object you touch is picked whole, like on iOS. Following through
// the clip works like iOS PickFollower: a few points well inside each picked object (its middle and its quarters) are
// the points of the next frame.
package cz.krechler.bombocut.model

/** A point on the upright source picture, 0...1 from the top-left. */
typealias Pt = Pair<Double, Double>

object PickMath {
    /** At most this many objects are asked for per frame (keep), and per frame for removed ones (following). */
    const val MAX_KEEP = 6
    const val MAX_DROP = 3
    /** An object covering nearly the whole frame is a miss (the point was on the background): it is left out. */
    const val MAX_AREA = 0.9

    /** At most `max` of the points, spread evenly along the list (a stroke's start, middle and end all count). */
    fun thin(pts: List<Pt>, max: Int): List<Pt> {
        if (pts.size <= max || max <= 0) return if (max <= 0) emptyList() else pts
        return (0 until max).map { pts[Math.round(it * (pts.size - 1).toDouble() / (max - 1).coerceAtLeast(1)).toInt()] }
    }

    /** Larger than this, the model's whole-object guess is the background around the point, not an object. */
    const val WHOLE_MAX = 0.6

    /**
     * Which of the model's three guesses to take (`areas`: share of the frame each covers, `ious`: how sure it is).
     * The first guess is the whole object (EfficientSAM orders them whole, part, sub-part), which is what iOS picks
     * (Vision's objects are whole: a rider, a dog); when it spreads over most of the frame the point was on the
     * background, so the surest of the smaller guesses is taken. -1: none fits.
     */
    fun choose(areas: DoubleArray, ious: FloatArray): Int {
        if (areas.isEmpty()) return -1
        if (areas[0] > 0.0 && areas[0] <= WHOLE_MAX) return 0
        return areas.indices.drop(1).filter { areas[it] > 0.0 && areas[it] <= WHOLE_MAX }.maxByOrNull { ious[it] } ?: -1
    }

    /** A model logit to 0...1: inside from 0 on (SAM's cut), steep so only the edge is soft. */
    fun edge(logit: Float): Float = (1.0 / (1.0 + Math.exp(-8.0 * logit))).toFloat()

    /** The mask value at a point (nearest pixel). */
    fun at(m: FloatArray, w: Int, h: Int, p: Pt): Float {
        val x = (p.first * w).toInt().coerceIn(0, w - 1)
        val y = (p.second * h).toInt().coerceIn(0, h - 1)
        return m[y * w + x]
    }

    private fun area(m: FloatArray): Double = m.count { it >= 0.5f }.toDouble() / maxOf(1, m.size)

    /**
     * The objects under `pts`, one per point not inside an object found already (at most `max`). `obj` asks the model
     * for the object under a point with `not` as points that are not on it (null: nothing found). Returns each object
     * (0...1, `w` x `h`) in order.
     */
    fun objects(pts: List<Pt>, not: List<Pt>, w: Int, h: Int, max: Int, obj: (Pt, List<Pt>) -> FloatArray?): List<FloatArray> {
        val found = ArrayList<FloatArray>()
        val union = FloatArray(w * h)
        for (p in thin(pts, 24)) {
            if (found.size >= max) break
            if (at(union, w, h, p) >= 0.5f) continue
            val m = obj(p, thin(not, 8)) ?: continue
            val a = area(m)
            if (a <= 0.0 || a > MAX_AREA) continue
            found.add(m)
            for (i in union.indices) if (m[i] > union[i]) union[i] = m[i]
        }
        return found
    }

    /**
     * The removed objects (for following): the objects under the remove points that are not inside a kept object. A
     * remove point on a kept object (a bag on a person, taken whole) leaves the object kept, as iOS does when an object
     * has more keep points than remove points.
     */
    fun dropped(drop: List<Pt>, keep: List<Pt>, kept: List<FloatArray>, w: Int, h: Int, obj: (Pt, List<Pt>) -> FloatArray?): List<FloatArray> {
        val k = union(kept, w * h)
        return objects(drop.filter { at(k, w, h, it) < 0.5f }, keep, w, h, MAX_DROP, obj)
    }

    /** All objects as one mask (the brightest wins). */
    fun union(objs: List<FloatArray>, size: Int): FloatArray {
        val u = FloatArray(size)
        for (m in objs) for (i in u.indices) if (m[i] > u[i]) u[i] = m[i]
        return u
    }

    /** The picked objects' mask for one frame: the objects under the keep points, the remove points left out. */
    fun mask(keep: List<Pt>, drop: List<Pt>, w: Int, h: Int, obj: (Pt, List<Pt>) -> FloatArray?): FloatArray =
        union(objects(keep, drop, w, h, MAX_KEEP, obj), w * h)

    /** Coarse grid the points are chosen on (iOS PickFollower.g). */
    const val G = 64

    /**
     * A few points well inside one object (iOS PickFollower.points): the cell nearest its middle, and the same for
     * each quarter around it with at least 3 cells (a rider with a bike is not round, so one middle point could miss
     * it). Flat x, y, rounded to 4 places like iOS.
     */
    fun points(m: FloatArray, w: Int, h: Int): List<Double> {
        val cells = ArrayList<Int>()
        for (gy in 0 until G) for (gx in 0 until G) {
            val x = ((gx + 0.5) / G * w).toInt().coerceIn(0, w - 1)
            val y = ((gy + 0.5) / G * h).toInt().coerceIn(0, h - 1)
            if (m[y * w + x] >= 0.5f) cells.add(gy * G + gx)
        }
        if (cells.isEmpty()) return emptyList()
        fun xy(i: Int) = (i % G + 0.5) to (i / G + 0.5)
        fun middle(list: List<Int>): Pt {
            var sx = 0.0; var sy = 0.0
            for (i in list) { val p = xy(i); sx += p.first; sy += p.second }
            return sx / list.size to sy / list.size
        }
        fun nearest(list: List<Int>, c: Pt): Int? = list.minByOrNull { val p = xy(it); Math.hypot(p.first - c.first, p.second - c.second) }
        val c = middle(cells)
        val picked = ArrayList<Int>()
        nearest(cells, c)?.let { picked.add(it) }
        val quarters = listOf(
            cells.filter { xy(it).first < c.first && xy(it).second < c.second }, cells.filter { xy(it).first >= c.first && xy(it).second < c.second },
            cells.filter { xy(it).first < c.first && xy(it).second >= c.second }, cells.filter { xy(it).first >= c.first && xy(it).second >= c.second },
        )
        for (q in quarters) if (q.size >= 3) nearest(q, middle(q))?.let { if (it !in picked) picked.add(it) }
        return picked.flatMap { i -> val p = xy(i); listOf(Math.round(p.first / G * 10000) / 10000.0, Math.round(p.second / G * 10000) / 10000.0) }
    }

    /** Flat x, y to points. */
    fun pts(f: List<Double>): List<Pt> = (0 until f.size - 1 step 2).map { f[it] to f[it + 1] }
}

/**
 * Follows the picked objects frame to frame (iOS PickFollower): the points of the last frame find the objects in the
 * next one, and their middles become the next points. When no kept object is found (it left the frame, or the model
 * missed it), the last places are kept.
 */
/**
 * Following on a still shot (Android, to save time: the encoder is the slow part): once a frame gives (almost) the
 * same mask as the one worked out before it, the next frame is left out, one at a time; the stored masks blend over
 * it (MaskTrack.at). When the picture moves, every frame is worked out again.
 */
class PickPace(private val same: Double = 0.98) {
    private var last: FloatArray? = null
    private var still = false
    private var skipped = 0

    /** Whether to leave this frame out. */
    fun skip(): Boolean {
        if (still && skipped < 1) { skipped++; return true }
        skipped = 0
        return false
    }

    /** The mask of a frame that was worked out. */
    fun done(m: FloatArray) {
        still = last?.let { iou(it, m) >= same } ?: false
        last = m
    }

    companion object {
        /** How much two soft masks overlap (1: the same, both empty: 1). */
        fun iou(a: FloatArray, b: FloatArray): Double {
            var inter = 0.0; var uni = 0.0
            for (i in a.indices) { inter += minOf(a[i], b[i]); uni += maxOf(a[i], b[i]) }
            return if (uni <= 0.0) 1.0 else inter / uni
        }
    }
}

class PickTrail(var keep: List<Double>, var drop: List<Double>) {
    fun copy() = PickTrail(keep, drop)

    /** One frame: `objs(keep, drop)` finds the kept and the removed objects; returns the frame's mask. */
    fun step(w: Int, h: Int, objs: (List<Pt>, List<Pt>) -> Pair<List<FloatArray>, List<FloatArray>>): FloatArray {
        val (k, d) = objs(PickMath.pts(keep), PickMath.pts(drop))
        val mask = PickMath.union(k, w * h)
        val nk = k.flatMap { PickMath.points(it, w, h) }
        if (nk.isNotEmpty()) {
            keep = nk
            drop = d.flatMap { PickMath.points(it, w, h) }
        }
        return mask
    }

    fun sample(t: Double) = PickSample(Math.round(t * 1000) / 1000.0, keep, drop)
}
