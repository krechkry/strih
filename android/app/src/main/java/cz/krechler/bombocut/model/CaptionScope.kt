// Ported from Bombocut/Editor/EditorModel.swift startCaptions (iOS 1.4): captions for picked clips only. The words
// heard are kept where they sit on a picked clip, and the captions on the other clips stay as they were.
package cz.krechler.bombocut.model

import java.util.UUID

/**
 * Captions made for some clips only (iOS 1.4.1 CaptionFit): every word and line stays inside the clips it was heard in.
 * The speech model stamps a word a little early or late now and then; a word at the very start of a clip used to land
 * just before it and was dropped, and a line's tail ran past the clip's end.
 */
object CaptionFit {
    /** Ranges sorted, touching or overlapping ones joined (clips next to each other are one stretch). */
    fun merged(ranges: List<ClosedFloatingPointRange<Double>>): List<ClosedFloatingPointRange<Double>> {
        val out = ArrayList<ClosedFloatingPointRange<Double>>()
        for (r in ranges.sortedBy { it.start }) {
            val last = out.lastOrNull()
            if (last != null && r.start <= last.endInclusive + 0.01) out[out.size - 1] = last.start..maxOf(last.endInclusive, r.endInclusive)
            else out.add(r)
        }
        return out
    }

    /** The stretch a moment belongs to: the one it overlaps most, else the nearest (null when none is within `reach`). */
    fun home(a: Double, b: Double, ranges: List<ClosedFloatingPointRange<Double>>, reach: Double): ClosedFloatingPointRange<Double>? {
        var best: ClosedFloatingPointRange<Double>? = null
        var most = Double.NEGATIVE_INFINITY
        for (r in ranges) {
            val overlap = minOf(b, r.endInclusive) - maxOf(a, r.start)
            // overlap counts positive, a gap negative: the largest wins
            val score = if (overlap >= 0) overlap else -minOf(kotlin.math.abs(r.start - b), kotlin.math.abs(a - r.endInclusive))
            if (best == null || score > most) { best = r; most = score }
        }
        return best?.takeIf { most >= -reach }
    }

    /** Words kept inside the stretches: each pulled into the one it belongs to; one far from every stretch goes. */
    fun words(words: List<CaptionWord>, into: List<ClosedFloatingPointRange<Double>>, reach: Double = 0.5): List<CaptionWord> {
        val rs = merged(into)
        if (rs.isEmpty()) return words
        val out = ArrayList<CaptionWord>()
        for (w in words) {
            val r = home(w.start, w.end, rs, reach) ?: continue
            val least = minOf(0.02, r.endInclusive - r.start)
            var start = minOf(maxOf(w.start, r.start), r.endInclusive - least)
            val end = minOf(maxOf(w.end, start + least), r.endInclusive)
            // pulled onto the word before: they share the time between them
            out.lastOrNull()?.let { if (start < it.end) start = minOf(it.end, end) }
            out.add(w.copy(start = start, end = end))
        }
        return out
    }

    /** Lines kept inside the stretches: a line starts no earlier than its stretch and ends no later (the readable tail
     *  and minimum length never run past the clip). */
    fun cues(cues: List<CaptionCue>, into: List<ClosedFloatingPointRange<Double>>): List<CaptionCue> {
        val rs = merged(into)
        if (rs.isEmpty()) return cues
        return cues.map { c ->
            val first = c.words.firstOrNull()?.let { it.start to it.end } ?: (c.start to c.start)
            val last = c.words.lastOrNull()?.let { it.start to it.end } ?: (c.end to c.end)
            val start = home(first.first, first.second, rs, Double.POSITIVE_INFINITY)?.let { maxOf(c.start, it.start) } ?: c.start
            val end = home(last.first, last.second, rs, Double.POSITIVE_INFINITY)?.let { minOf(c.end, it.endInclusive) } ?: c.end
            c.copy(start = start, end = maxOf(end, start + 0.05))
        }
    }
}

object CaptionScope {
    /** Timeline ranges of the picked clips. */
    fun ranges(ids: Set<UUID>, p: Project): List<ClosedFloatingPointRange<Double>> {
        val starts = p.clipStarts
        return p.clips.indices.filter { p.clips[it].id in ids }.map { starts[it]..(starts[it] + p.clips[it].duration) }
    }

    /** The new captions on the picked clips, the old ones everywhere else (words and lines). */
    fun merged(old: Captions, fresh: Captions, ranges: List<ClosedFloatingPointRange<Double>>): Captions {
        fun outside(a: Double, b: Double) = ranges.none { it.start <= maxOf(a, b) && a <= it.endInclusive }
        return fresh.copy(
            words = (old.words.filter { outside(it.start, it.end) } + fresh.words).sortedBy { it.start },
            cues = (old.cues.filter { outside(it.start, it.end) } + fresh.cues).sortedBy { it.start },
        )
    }
}
