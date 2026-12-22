// Crop > Curve on the preview (iOS 1.5.2 30, CurveMask.swift): what a tap does, and how one finger stroke becomes an
// outline. Works in screen points (dp, what the finger sees), so the reach and the detail feel the same at any zoom.
package cz.krechler.bombocut.model

import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.roundToInt

private typealias P = Pair<Double, Double>

object CurveMask {
    /** What a tap on the curve editor does. */
    sealed class Tap {
        /** An open outline: the next point, after the last one. */
        data object Append : Tap()
        /** On the first point of an open outline (three points or more): it is finished. */
        data object Close : Tap()
        /** A finished outline: a new point on its line, at this index. */
        data class Insert(val at: Int) : Tap()
        data object None : Tap()
    }

    /** How far from a point or the line a finger still counts as on it. */
    const val reach = 24.0

    /** A tap at `p`. Open: on the first point it closes the outline, anywhere else the point goes after the last one, so
     *  the line carries on from where it was. Closed: on the line a point goes in there, elsewhere nothing. */
    fun tap(p: P, points: List<P>, closed: Boolean, reach: Double = CurveMask.reach): Tap {
        if (!closed || points.size < 3) {
            if (points.size >= 3 && far(p, points[0]) <= reach) return Tap.Close
            return Tap.Append
        }
        val (i, d) = nearestSide(p, points) ?: return Tap.None
        return if (d <= reach) Tap.Insert(i) else Tap.None
    }

    private fun far(a: P, b: P) = hypot(a.first - b.first, a.second - b.second)

    /** The side of a closed outline nearest to `p`: the index a point put there gets, and how far it is. */
    fun nearestSide(p: P, pts: List<P>): Pair<Int, Double>? {
        if (pts.size < 2) return null
        return pts.indices.map { i -> i + 1 to segmentDistance(p, pts[i], pts[(i + 1) % pts.size]) }.minByOrNull { it.second }
    }

    fun segmentDistance(p: P, a: P, b: P): Double {
        val dx = b.first - a.first; val dy = b.second - a.second
        val len2 = dx * dx + dy * dy
        val t = if (len2 > 0) (((p.first - a.first) * dx + (p.second - a.second) * dy) / len2).coerceIn(0.0, 1.0) else 0.0
        return hypot(a.first + t * dx - p.first, a.second + t * dy - p.second)
    }

    // MARK: Drawing with one finger

    /** The fewest and the most points a drawn outline gets: a short, simple stroke gets the fewest, a long or jagged one
     *  more, never past the most (enough to follow a person, few enough to drag one by one). */
    const val fewest = 12
    const val most = 40

    /** One finger stroke around something (screen points, in the order drawn) to a closed outline of a sensible number of
     *  points: the wobble is smoothed out, then Ramer-Douglas-Peucker keeps the points that carry the shape. Null for a
     *  stroke too short to be an outline. */
    fun outline(stroke: List<P>): List<P>? {
        // drop the points the finger barely moved between
        var pts = ArrayList<P>()
        for (p in stroke) if (pts.isEmpty() || far(p, pts.last()) >= 2) pts.add(p)
        // the end where it met the start again (the stroke closes itself)
        while (pts.size > 3 && far(pts.last(), pts[0]) < 4) pts.removeAt(pts.size - 1)
        val length = perimeter(pts)
        if (pts.size < 3 || length < 40) return null
        // something to keep inside: a straight swipe or a scribble back and forth has (almost) no area
        if (abs(area(pts)) < maxOf(150.0, 0.002 * length * length)) return null
        val even = smoothed(evenly(pts, maxOf(2.0, length / 400)), 2)

        // how close the outline stays to the stroke: a few points on screen, a little more for a longer outline; so a
        // longer or more jagged stroke keeps more points, kept within fewest...most
        var eps = maxOf(1.5, minOf(6.0, length * 0.004))
        var out = simplify(even, eps)
        var tries = 0
        while (tries < 40 && out.size > most) { eps *= 1.2; out = simplify(even, eps); tries++ }
        while (tries < 80 && out.size < fewest && eps > 0.05) { eps *= 0.8; out = simplify(even, eps); tries++ }
        if (out.size > most) out = (0 until most).map { out[it * out.size / most] }
        if (out.size < fewest) out = evenly(even, fewest)
        return out.takeIf { it.size >= 3 }
    }

    /** Ramer-Douglas-Peucker on a closed outline: split at the point farthest from the first, simplify both halves. */
    fun simplify(pts: List<P>, eps: Double): List<P> {
        if (pts.size <= 3) return pts
        val split = pts.indices.maxByOrNull { far(pts[it], pts[0]) } ?: 0
        if (split == 0) return pts
        return rdp(pts.subList(0, split + 1), eps).dropLast(1) + rdp(pts.subList(split, pts.size) + listOf(pts[0]), eps).dropLast(1)
    }

    /** Ramer-Douglas-Peucker on an open line: its ends always stay. */
    fun rdp(pts: List<P>, eps: Double): List<P> {
        if (pts.size <= 2) return pts
        val keep = BooleanArray(pts.size); keep[0] = true; keep[pts.size - 1] = true
        val stack = ArrayDeque(listOf(0 to pts.size - 1))
        while (stack.isNotEmpty()) {
            val (s, e) = stack.removeLast()
            if (e <= s + 1) continue
            var best = s; var bd = -1.0
            for (i in s + 1 until e) { val d = segmentDistance(pts[i], pts[s], pts[e]); if (d > bd) { bd = d; best = i } }
            if (bd > eps) { keep[best] = true; stack.addLast(s to best); stack.addLast(best to e) }
        }
        return pts.filterIndexed { i, _ -> keep[i] }
    }

    /** Each point moved toward the middle of its neighbours (around the closed outline): the finger's wobble goes, the
     *  shape stays. */
    fun smoothed(pts: List<P>, passes: Int): List<P> {
        val n = pts.size
        if (n < 5) return pts
        var cur = pts
        repeat(passes) {
            val c = cur
            cur = List(n) { i ->
                fun mix(v: (P) -> Double) = (v(c[(i - 2 + n) % n]) + 2 * v(c[(i - 1 + n) % n]) + 3 * v(c[i]) + 2 * v(c[(i + 1) % n]) + v(c[(i + 2) % n])) / 9
                mix { it.first } to mix { it.second }
            }
        }
        return cur
    }

    /** Length around the closed outline. */
    fun perimeter(pts: List<P>): Double = if (pts.size < 2) 0.0 else pts.indices.sumOf { far(pts[it], pts[(it + 1) % pts.size]) }

    /** The area inside the closed outline (shoelace; its sign says which way it was drawn). */
    fun area(pts: List<P>): Double =
        if (pts.size < 3) 0.0 else pts.indices.sumOf { i -> val p = pts[i]; val q = pts[(i + 1) % pts.size]; p.first * q.second - q.first * p.second } / 2

    /** The closed outline walked at equal steps (so a slow and a fast part of the stroke weigh the same). */
    fun evenly(pts: List<P>, step: Double): List<P> = evenly(pts, maxOf((perimeter(pts) / maxOf(step, 0.1)).roundToInt(), 3))

    /** `count` points at equal distances around the closed outline. */
    fun evenly(pts: List<P>, count: Int): List<P> {
        val total = perimeter(pts)
        if (pts.size < 2 || total <= 0 || count < 1) return pts
        val step = total / count
        val out = ArrayList<P>(count)
        var i = 0
        var into = 0.0     // how far along side i the next point is
        while (out.size < count) {
            var a = pts[i % pts.size]; var b = pts[(i + 1) % pts.size]
            while (into > far(a, b) && i < pts.size) { into -= far(a, b); i++; a = pts[i % pts.size]; b = pts[(i + 1) % pts.size] }
            val side = far(a, b)
            val t = if (side > 0) minOf(into / side, 1.0) else 0.0
            out += (a.first + (b.first - a.first) * t) to (a.second + (b.second - a.second) * t)
            into += step
        }
        return out
    }
}
