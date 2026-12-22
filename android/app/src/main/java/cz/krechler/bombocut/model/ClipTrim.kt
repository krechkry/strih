// Ported from Bombocut/Model/Models.swift (Clip.withEdge, trimLengthRange, trimmed(toLength:)): a ripple trim worked out
// from the length the clip should get, for the popup where you type it.
package cz.krechler.bombocut.model

/** This clip with one edge moved to `edge` (source seconds), the way a ripple trim does it. */
fun Clip.withEdge(edge: Double, leading: Boolean): Clip {
    val c = if (leading) copy(inPoint = edge) else copy(outPoint = edge)
    return if (hasCurve && sticksCurve) c.copy(speedCurve = c.stuckCurve(this)) else c
}

/** Where a trimmed edge can go (source seconds): from the shortest clip (a tenth of a second of footage) to all the
 *  footage on that side. */
fun Clip.trimEdgeRange(leading: Boolean): ClosedFloatingPointRange<Double> =
    if (leading) 0.0..maxOf(0.0, outPoint - 0.1)
    else minOf(inPoint + 0.1, sourceDuration)..maxOf(sourceDuration, inPoint + 0.1)

/** Shortest and longest the clip can get by trimming one edge (timeline seconds). */
fun Clip.trimLengthRange(leading: Boolean): ClosedFloatingPointRange<Double> {
    val r = trimEdgeRange(leading)
    val a = withEdge(r.start, leading).duration
    val b = withEdge(r.endInclusive, leading).duration
    return minOf(a, b)..maxOf(a, b)
}

/** Ripple-trimmed on one edge so it lasts `length` timeline seconds (as close as its footage allows). Searches the
 *  edge, so speed curves, Stick to frames and a Stack's speed all count. */
fun Clip.trimmedTo(length: Double, leading: Boolean): Clip {
    val r = trimEdgeRange(leading)
    var lo = r.start; var hi = r.endInclusive
    for (k in 0 until 60) {
        val mid = (lo + hi) / 2
        val tooLong = withEdge(mid, leading).duration > length
        if (leading == tooLong) lo = mid else hi = mid
        if (hi - lo < 1e-7) break
    }
    return withEdge((lo + hi) / 2, leading)
}
