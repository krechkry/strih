// Ported from Bombocut/Editor/EditorModel.swift startCaptions (iOS 1.4): captions for picked clips only. The words
// heard are kept where they sit on a picked clip, and the captions on the other clips stay as they were.
package cz.krechler.bombocut.model

import java.util.UUID

object CaptionScope {
    /** Timeline ranges of the picked clips. */
    fun ranges(ids: Set<UUID>, p: Project): List<ClosedFloatingPointRange<Double>> {
        val starts = p.clipStarts
        return p.clips.indices.filter { p.clips[it].id in ids }.map { starts[it]..(starts[it] + p.clips[it].duration) }
    }

    /** Words whose middle is on a picked clip. */
    fun inside(words: List<CaptionWord>, ranges: List<ClosedFloatingPointRange<Double>>) =
        words.filter { w -> val m = (w.start + w.end) / 2; ranges.any { m in it } }

    /** The new captions on the picked clips, the old ones everywhere else (words and lines). */
    fun merged(old: Captions, fresh: Captions, ranges: List<ClosedFloatingPointRange<Double>>): Captions {
        fun outside(a: Double, b: Double) = ranges.none { it.start <= maxOf(a, b) && a <= it.endInclusive }
        return fresh.copy(
            words = (old.words.filter { outside(it.start, it.end) } + fresh.words).sortedBy { it.start },
            cues = (old.cues.filter { outside(it.start, it.end) } + fresh.cues).sortedBy { it.start },
        )
    }
}
