// Ported from Bombocut/Model/TimelineSnap.swift (iOS 1.5.2 36).
package cz.krechler.bombocut.model

import java.util.UUID
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor

/**
 * Where a layer's edge lands when it is moved or trimmed on the timeline. The cuts between clips fall wherever the
 * clips' lengths put them, between the editor's 30 fps frames: an edge on a clip edge stays exactly on it, so no frame
 * after the cut is left without the layer. Everything else goes to whole frames.
 */
object TimelineSnap {
    /** The composition's clock: times compared in 1/60000 s, like the clips themselves. */
    const val timescale = 60_000.0
    /** A layer edge this close to a clip edge is on it. */
    const val onEdge = 0.002
    /** The editor's frames (iOS EditorModel.fps). */
    const val fps = 30.0
    /** How far (dp on screen) an edge pulls: clip edges and cuts pull harder than other edges. */
    const val reachPoints = 10.0
    const val clipReachPoints = 18.0
    /** A GIF's loop ends pull a little harder than other edges. */
    const val loopReachPoints = 14.0

    /** `t`: where the edge lands. `clip`: a clip edge (pulls harder, a firmer tick). `at`: where it catches the edge,
     *  when that is not where it lands (the playhead on the first frame after a cut lands on the cut). */
    data class Target(val t: Double, val clip: Boolean, val at: Double = t)

    /** A moved block: its new start and what it landed on. */
    data class Moved(val start: Double, val at: Target)

    fun ticks(s: Double): Long = Math.round(s * timescale)

    /** Is a layer from `start` to `end` on the frame at `t`? Compared in ticks, like the clips. */
    fun covers(t: Double, start: Double, end: Double): Boolean {
        val k = ticks(t)
        return k >= ticks(start) && k < ticks(end)
    }

    /** Every clip edge on the timeline: where each clip starts and ends. */
    fun clipEdges(starts: List<Double>, durations: List<Double>): List<Double> {
        val out = ArrayList<Double>(starts.size * 2)
        for (k in starts.indices) { out.add(starts[k]); out.add(starts[k] + durations[k]) }
        return out
    }

    /** The playhead dropped on a cut rests on the first whole frame after it: as a target it stands for the cut. */
    fun playhead(t: Double, clipEdges: List<Double>, fps: Double = TimelineSnap.fps): Double {
        val frame = 1 / fps
        val cut = clipEdges.filter { it <= t + 1e-9 && t - it < frame - 1e-6 }.maxOrNull() ?: return t
        return if (abs(ceil(cut * fps - 1e-6) / fps - t) < 1e-6) cut else t
    }

    /** The nearest target within reach of `t` (clip edges reach further and, at the same pull, win). */
    fun nearest(t: Double, targets: List<Target>, reach: Double, clipReach: Double): Target? {
        var best: Target? = null
        var score = Double.POSITIVE_INFINITY
        for (e in targets) {
            val r = if (e.clip) clipReach else reach
            val d = abs(e.at - t)
            if (d >= r) continue
            if (d / r < score) { score = d / r; best = e }
        }
        return best
    }

    /** A block `length` long moved to start at `start`: its start or end onto the nearest target within reach. */
    fun move(start: Double, length: Double, targets: List<Target>, reach: Double, clipReach: Double): Moved? {
        val a = nearest(start, targets, reach, clipReach)
        val b = nearest(start + length, targets, reach, clipReach)
        fun pull(x: Target, from: Double) = abs(x.at - from) / (if (x.clip) clipReach else reach)
        return when {
            a == null && b == null -> null
            b == null -> Moved(a!!.t, a)
            a == null -> Moved(b.t - length, b)
            pull(a, start) <= pull(b, start + length) -> Moved(a.t, a)
            else -> Moved(b.t - length, b)
        }
    }

    /**
     * Where a layer moved or trimmed to `start` really starts. On a clip edge: exactly there. Moved (`length` given)
     * with its end on a clip edge: exactly that edge minus the length. Left where it was (`kept`): as it was.
     * Anywhere else: the start of the frame on screen there. `lowest`: a layer can go in front of the video's start
     * (iOS 1.6 05).
     */
    fun place(start: Double, length: Double?, clipEdges: List<Double>, kept: Double? = null, fps: Double = TimelineSnap.fps, lowest: Double = 0.0): Double {
        clipEdges.minByOrNull { abs(it - start) }?.let { if (abs(it - start) < onEdge) return it }
        if (kept != null && abs(kept - start) < 1e-9) return kept
        if (length != null) {
            val end = start + length
            clipEdges.minByOrNull { abs(it - end) }?.let { if (abs(it - end) < onEdge) return maxOf(lowest, it - length) }
        }
        return maxOf(lowest, floor(start * fps + 1e-6) / fps)
    }

    /** Pushing a layer out over the video's start or end (iOS 1.6 05): the first this many dp only hold it there, so a
     *  layer slid to the start or the end lands on it and the video gets longer only when it is meant to. */
    const val holdPoints = 44.0

    /** An edge dragged to `t` over the video's ends (0 and `end`): held on them first (`hold` seconds), then further. */
    fun past(t: Double, end: Double, hold: Double): Double =
        if (t < 0) minOf(0.0, t + hold) else if (t > end) maxOf(end, t - hold) else t

    /** The same for a whole layer `length` long moved to start at `start`. */
    fun past(start: Double, length: Double, end: Double, hold: Double): Double =
        if (start < 0) minOf(0.0, start + hold)
        else if (start + length > end) minOf(start, maxOf(0.0, end - length, start - hold))
        else start

    /** The start of the frame on screen at `t`. */
    fun frameFloor(t: Double, fps: Double = TimelineSnap.fps): Double = maxOf(0.0, floor(t * fps + 1e-6) / fps)
}

/** Every clip edge (where each clip starts and ends), exactly. */
val Project.clipEdgeTimes: List<Double> get() = TimelineSnap.clipEdges(clipStarts, clips.map { it.duration })

// MARK: Layer timing (iOS EditorModel.overlayTimingCore)

/**
 * The layer moved (same length) or trimmed (one edge) to `start` / `duration`, worked out from the project as it was
 * when the drag began. Trimming a video's head moves its in point along, so every frame stays on the moment it was on,
 * and it reaches back only as far as its footage goes; the tail stops at the end of the footage. Keyframes stay on
 * the same moments when the head is trimmed and go along when the layer moves.
 */
fun Overlay.timed(start: Double, duration: Double, timeline: Double, clipEdges: List<Double>): Overlay {
    val o = this
    val end0 = o.end
    var d = maxOf(0.2, duration)
    o.maxDuration?.let { d = minOf(d, it) }
    val moving = abs(o.duration - duration) < 1e-6
    // a text, picture, video or GIF may go in front of the first clip and past the last one, the video begins and ends with
    // it then (iOS 1.6 05, `settleGaps` when the finger lets go); an adjustment layer stays inside
    val free = o.holdsVideo
    var s0 = TimelineSnap.place(if (free) start else start.coerceIn(0.0, maxOf(0.0, timeline - 0.2)), if (moving) duration else null, clipEdges,
                                kept = o.start, lowest = if (free) -GAP_LENGTH else 0.0)
    var n = o
    val head = abs(start + duration - end0) < 0.02 && abs(start - o.start) > 1e-6
    if (head) {
        val v = o.kind as? OverlayKind.Video
        if (v != null) {
            val rt = o.curveRetime
            if (rt != null) {
                val off = rt.local(v.inPoint)
                s0 = minOf(maxOf(s0, o.start - off), end0 - 0.2)
                n = n.copy(kind = v.copy(inPoint = rt.source(off + (s0 - o.start))))
            } else {
                val r = maxOf(o.speed, 0.05)
                s0 = minOf(maxOf(s0, o.start - v.inPoint / r), end0 - 0.2)
                n = n.copy(kind = v.copy(inPoint = maxOf(0.0, v.inPoint + (s0 - o.start) * r)))
            }
        }
        d = maxOf(0.2, end0 - s0)
        n.maxDuration?.let { d = minOf(d, it) }
    }
    n = n.copy(start = s0, duration = if (free) d else minOf(d, maxOf(0.2, timeline - s0)))
    if (o.keys.isNotEmpty() && abs(n.start - o.start) > 1e-6 && abs(n.end - end0) < 0.02)
        n = n.copy(keys = o.keys.map { it.copy(t = it.t + o.start - n.start) })
    return n
}

/** Where the file's first frame would sit on the timeline (for a GIF layer's loop ends, iOS footageOrigin). */
val Overlay.footageOrigin: Double
    get() = start - ((kind as? OverlayKind.Video)?.inPoint ?: 0.0) / maxOf(speed, 0.05)

/** Seconds per loop of a GIF layer (a movie, or on Android a picture that plays), its loop ends snap; null for the rest. */
val Overlay.gifLoop: Double? get() = loop?.takeIf { it > 0.02 && isMedia && !isCurved }

/** Seconds per loop of a GIF clip; null for the rest (reversed, an old Stack, a speed curve). */
val Clip.gifLoop: Double? get() = loop?.takeIf { it > 0.02 && reversed == null && stack == null && !hasCurve }

/** Dragged up or down to row `target` (iOS moveOverlay): -1 a new row on top, past the last a new row at the bottom. A
 *  row that is free there takes it; a busy row gets a new row next to it, on the side it came from. */
fun Project.moveOverlay(id: UUID, target: Int): Project {
    val p = normalizeOverlays()
    val o = p.overlays.firstOrNull { it.id == id } ?: return this
    val rows = p.overlayRows()
    val from = o.track ?: 0
    if (target == from) return this
    val rank = when {
        target < 0 -> -0.5
        target >= rows.size -> rows.size.toDouble()
        rows[target].all { it.id == id || it.end <= o.start + 0.001 || it.start >= o.end - 0.001 } -> target.toDouble()
        else -> target + if (target > from) 0.5 else -0.5
    }
    val ranks = p.overlays.associate { it.id to (if (it.id == id) rank else (it.track ?: 0).toDouble()) }
    val order = ranks.values.toSet().sorted()
    return p.copy(overlays = p.overlays.map { it.copy(track = maxOf(0, order.indexOf(ranks[it.id]))) }).normalizeOverlays()
}
