// Where everything on the timeline is, for the finger: one place decides what is under it (blocks, their ends, cut
// buttons, keyframes, a Stack's lock), so a tap, a hold and a drag never argue over who gets it.
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.CutButtons
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.cutButtons
import cz.krechler.bombocut.model.edgeButtons
import java.util.UUID
import kotlin.math.abs

enum class Lane { clip, layer, sound, cue }

/** What is under the finger. */
sealed interface Hit {
    /** The end of a picked block (its lime handle). */
    data class Edge(val lane: Lane, val id: UUID, val leading: Boolean, val track: Int = 0) : Hit
    /** A clip; `key`: a keyframe's diamond there (timeline seconds), `stackKey`: one of the Stack's own. */
    data class OnClip(val index: Int, val id: UUID, val key: Double? = null, val stackKey: Pair<UUID, Double>? = null) : Hit
    data class OnLayer(val id: UUID, val row: Int) : Hit
    data class OnSound(val id: UUID) : Hit
    data class OnCue(val track: Int, val id: UUID) : Hit
    /** The round button on a cut, or the half one on the video's start / end. */
    data class Cut(val cut: Int) : Hit
    data class End(val start: Boolean) : Hit
    /** A Stack's lock: opens or closes it. */
    data class Lock(val stack: UUID) : Hit
    data object Nothing : Hit
}

/** What is picked and shown right now, as far as the finger cares. */
data class Picked(val clip: UUID? = null, val stack: UUID? = null, val layer: UUID? = null, val sound: UUID? = null,
                  val cue: Pair<Int, UUID>? = null, val cutButtons: Boolean = false, val locks: Boolean = true)

/** Tops of the lanes (dp from the timeline's top). */
data class LaneTops(val captions: Float, val layers: Float, val strip: Float, val sounds: Float)

class TimelineMap(val p: Project, val place: TimelinePlaces, val layerRows: List<List<Overlay>>, val soundRows: List<List<AudioItem>>,
                  val tops: LaneTops) {
    /** Handles sit outside a block: `handle` wide, with `slop` to spare on both sides. */
    private class Handle(val width: Float, val slop: Float)

    companion object {
        const val clipHandle = 16f
        const val laneHandle = 11f
        const val keyHalf = 11f
        val lockWidth = 50f
        val lockHeight = 34f
        private val clips = Handle(clipHandle, 12f)
        private val lanes = Handle(laneHandle, 8f)

        /** On the handle of a block from `x0` to `x1`? true: its start, false: its end, null: neither. A narrow block
         *  keeps its middle third for itself. */
        private fun edge(x: Float, x0: Float, x1: Float, h: Handle): Boolean? {
            val inside = minOf(h.slop, (x1 - x0) / 3)
            return when {
                x >= x0 - h.width - h.slop && x <= x0 + inside -> true
                x >= x1 - inside && x <= x1 + h.width + h.slop -> false
                else -> null
            }
        }

        val captionStep = LaneLayout.caption.value + LaneLayout.rowGap
        val layerStep = LaneLayout.layer.value + LaneLayout.rowGap
        val soundStep = LaneLayout.sound.value + LaneLayout.rowGap
        val stripHeight = LaneLayout.strip.value

        /** The row at `y` under `top`, null off the rows (a gap counts to the row above it). */
        private fun row(y: Float, top: Float, step: Float, n: Int): Int? = ((y - top) / step).let { if (it < 0 || it >= n) null else it.toInt() }
    }

    val captionCount: Int get() = p.captionTracks.size

    /** From the top of caption track k down to the layers: a line pulled down past this becomes a text. */
    fun captionToLayers(k: Int): Float = maxOf(20f, maxOf(0, captionCount - k) * captionStep + LaneLayout.gap.value)

    /** The first and last clip of a Stack. */
    fun ends(st: ClipStack): Pair<Int, Int>? {
        val ix = p.clips.indices.filter { p.clips[it].id in st.clipIDs }
        return if (ix.isEmpty()) null else ix.first() to ix.last()
    }

    private fun start(i: Int) = place.starts[i]
    private fun end(i: Int) = place.starts[i] + place.lengths[i]

    /** The clip at second `t`: the last one that begins before it (null before the first and past the end). */
    fun clipAt(t: Double): Int? = if (t < 0 || t > place.duration) null else place.starts.indexOfLast { it <= t }.takeIf { it >= 0 }

    fun hit(t: Double, y: Float, px: Float, s: Picked): Hit {
        val x = (t * px).toFloat()
        fun at(sec: Double) = (sec * px).toFloat()
        val strip = y - tops.strip
        if (strip >= -3f && strip <= stripHeight) {
            // a Stack's lock hangs over its last clip's corner
            if (s.locks && strip <= lockHeight - 3) for (st in p.stacks) ends(st)?.let { (a, b) ->
                val x1 = at(end(b))
                if (x1 - at(start(a)) > 34 && x in (x1 - lockWidth)..x1) return Hit.Lock(st.id)
            }
        }
        if (strip in 0f..stripHeight) {
            if (s.cutButtons) cutAt(x, px)?.let { return it }
            // the picked clip's ends, or the outer ones of the picked closed Stack
            val span = s.clip?.let { id -> p.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 }?.let { it to it } }
                ?: s.stack?.let { id -> p.stacks.firstOrNull { it.id == id && !it.open } }?.let { ends(it) }
            span?.let { (a, b) ->
                edge(x, at(start(a)), at(end(b)), clips)?.let { return Hit.Edge(Lane.clip, p.clips[if (it) a else b].id, it) }
            }
            val i = clipAt(t) ?: return Hit.Nothing
            val c = p.clips[i]
            // keyframes along the bottom: the Stack's own first (they are drawn on top)
            if (strip >= stripHeight - 24) {
                p.stack(c.id)?.let { st -> p.stackTime(st)?.let { (a, _) ->
                    st.keyframes.minByOrNull { abs(at(a + it.t) - x) }?.let { k -> if (abs(at(a + k.t) - x) <= keyHalf) return Hit.OnClip(i, c.id, stackKey = st.id to a + k.t) }
                } }
                val rt = c.retime
                c.keyframes.map { start(i) + rt.local(it.t) }.minByOrNull { abs(at(it) - x) }?.let { if (abs(at(it) - x) <= keyHalf) return Hit.OnClip(i, c.id, key = it) }
            }
            return Hit.OnClip(i, c.id)
        }
        row(y, tops.captions, captionStep, captionCount)?.let { k ->
            val cues = p.captionTracks[k].cues
            s.cue?.takeIf { it.first == k }?.let { (_, id) -> cues.firstOrNull { it.id == id } }?.let { c ->
                edge(x, at(c.start), at(c.end), lanes)?.let { return Hit.Edge(Lane.cue, c.id, it, k) }
            }
            return cueAt(cues, t, 4f / px)?.let { Hit.OnCue(k, it.id) } ?: Hit.Nothing
        }
        row(y, tops.layers, layerStep, layerRows.size)?.let { r ->
            layerRows[r].firstOrNull { it.id == s.layer }?.let { o ->
                edge(x, at(o.start), maxOf(at(o.end), at(o.start) + 10), lanes)?.let { return Hit.Edge(Lane.layer, o.id, it) }
            }
            // (at least 10 wide, however short)
            return layerRows[r].lastOrNull { x >= at(it.start) && x <= maxOf(at(it.end), at(it.start) + 10) }?.let { Hit.OnLayer(it.id, r) } ?: Hit.Nothing
        }
        row(y, tops.sounds, soundStep, soundRows.size)?.let { r ->
            soundRows[r].firstOrNull { it.id == s.sound }?.let { a ->
                edge(x, at(a.start), maxOf(at(a.end), at(a.start) + 10), lanes)?.let { return Hit.Edge(Lane.sound, a.id, it) }
            }
            return soundRows[r].lastOrNull { x >= at(it.start) && x <= maxOf(at(it.end), at(it.start) + 10) }?.let { Hit.OnSound(it.id) } ?: Hit.Nothing
        }
        return Hit.Nothing
    }

    private fun cueAt(cues: List<CaptionCue>, t: Double, least: Float): CaptionCue? = cues.lastOrNull { t >= it.start && t <= maxOf(it.end, it.start + least) }

    /** The round buttons' tap areas: the strip's height, up to 30 to each side, split with the neighbours. */
    private fun cutAt(x: Float, px: Float): Hit? {
        val cuts = p.cutButtons(px.toDouble())
        val ends = p.edgeButtons(px.toDouble())
        val xs = cuts.map { place.cuts[it.cut] * px } + ends.map { if (it.start) 0.0 else place.duration * px }
        CutButtons.reaches(xs).forEachIndexed { i, (l, r) ->
            if (x >= xs[i] - l && x <= xs[i] + r) return if (i < cuts.size) Hit.Cut(cuts[i].cut) else Hit.End(ends[i - cuts.size].start)
        }
        return null
    }
}
