// Port of Bombocut/Model/Gap.swift (iOS 1.6 05): the timeline may begin and end with a text, picture, video or GIF. Where
// nothing is on the main track there is a clip of its own, a gap: switched off, with no file behind it (the Mac app and
// the iPhone write the same). shared/parity/gaps.json keeps the two in step.
//
// Gaps look after themselves ([settleGaps]): a layer pulled in front of the first clip or past the last one opens one, the
// video begins and ends where that layer does, and an empty place nothing shows over any more closes. Cutting the clips
// never makes one, and a project without gaps is as long as it always was.
package cz.krechler.bombocut.model

import java.util.UUID
import kotlin.math.abs

/** The name a gap has instead of a media file. */
const val GAP_FILE = "gap"
/** How long a gap can be at most (seconds). */
const val GAP_LENGTH = 36_000.0
/** Shorter than this, an empty place is closed (half a frame at 60 fps). */
const val GAP_MIN = 1.0 / 120

val Clip.isGap: Boolean get() = mediaFile == GAP_FILE

fun gapClip(length: Double): Clip =
    Clip(mediaFile = GAP_FILE, sourceDuration = GAP_LENGTH).copy(outPoint = length.coerceIn(0.0, GAP_LENGTH), disabled = true, still = true, volume = 0.0)

/** The gap lasting `length` timeline seconds (its Stack's speed counts). */
private fun Clip.lasting(length: Double) = copy(outPoint = minOf(inPoint + maxOf(0.0, length) * rate, maxOf(sourceDuration, inPoint)))

/** There is something to see while it runs, so the video may begin and end with it. An adjustment layer only changes what
 *  is under it. A switched-off layer keeps its place, like a switched-off clip. */
val Overlay.holdsVideo: Boolean get() = !isAdjustment

/** The clips of the main track without the gaps. */
val Project.footage: List<Clip> get() = clips.filter { !it.isGap }
val Project.hasFootage: Boolean get() = clips.any { !it.isGap }
val Project.hasGaps: Boolean get() = clips.any { it.isGap }

/** A cut between clip k and k + 1 where a transition can go (not next to a gap). */
fun Project.isCut(k: Int): Boolean = k >= 0 && k + 1 < clips.size && !clips[k].isGap && !clips[k + 1].isGap

private fun <T> List<T>.with(i: Int, v: T): List<T> = toMutableList().also { it[i] = v }

/** Where the first layer that shows something begins and the last one ends, null without any. */
private val Project.layersSpan: Pair<Double, Double>?
    get() {
        val some = overlays.filter { it.holdsVideo }
        return some.minOfOrNull { it.start }?.let { a -> a to some.maxOf { it.end } }
    }

/** Something shows over this stretch of the timeline (more than a sliver of it). */
private fun Project.covered(from: Double, to: Double) = overlays.any { it.holdsVideo && minOf(it.end, to) - maxOf(it.start, from) > GAP_MIN }

/** Everything that lies on the timeline moved by `f` (old time to new time): layers, sounds, captions and the part to
 *  export. Clips and gaps are the caller's. */
private fun Project.moveTimes(f: (Double) -> Double): Project {
    fun words(l: List<CaptionWord>) = l.map { it.copy(start = f(it.start), end = f(it.end)) }
    return copy(
        overlays = overlays.map { it.copy(start = f(it.start)) },
        audio = audio.map { it.copy(start = f(it.start)) },
        captionTracks = captionTracks.map { t ->
            t.copy(words = words(t.words),
                   // (a line said over a place that is gone goes with it)
                   cues = t.cues.map { it.copy(start = f(it.start), end = f(it.end), words = words(it.words)) }.filter { it.end - it.start >= 0.04 },
                   cuts = t.cuts?.map(f))
        },
        exportRange = exportRange?.let { it.copy(start = f(it.start), end = f(it.end)) }?.takeIf { it.end - it.start >= ExportRange.MIN },
    )
}

/** `d` seconds of nothing in front of everything: what was on the timeline moves on, together. */
fun Project.openHead(d: Double): Project {
    if (d <= GAP_MIN) return this
    var p = copy(clips = if (clips.firstOrNull()?.isGap == true) clips.with(0, clips[0].lasting(clips[0].duration + d)) else listOf(gapClip(d)) + clips)
    p = p.moveTimes { it + d }.let { q -> q.copy(tempo = q.tempo?.let { it.copy(offset = it.offset + d) }) }
    // a Stack that begins with the gap starts earlier than its clips now: its keyframes stay with them
    return p.copy(stacks = p.stacks.map { if (p.clips[0].id in it.clipIDs) it.shiftTime(d) else it })
}

/** Takes `d0` seconds out of the gap at index `k` (all of it: the gap closes). What comes after moves up, what lies over
 *  the gap stays as close as it can: over what follows it, or, at the very end, over the end of what comes before. */
fun Project.shortenGap(k: Int, d0: Double): Project {
    if (k !in clips.indices || !clips[k].isGap) return this
    val length = clips[k].duration; val from = clipStarts[k]
    var d = minOf(d0, length)
    if (d <= 1e-9) return this
    if (length - d < GAP_MIN) d = length
    val last = k > 0 && k == clips.size - 1
    val id = clips[k].id
    var p = copy(stacks = stacks.map { s -> if (id in s.clipIDs && stackRange(s)?.first == k) s.shiftTime(-d) else s })
    p = if (d == length) {
        // a transition into the clip after it has nothing to come from
        val l = p.clips.toMutableList()
        if (k + 1 < l.size) l[k + 1] = l[k + 1].copy(cut = null)
        l.removeAt(k)
        p.copy(clips = l)
    } else p.copy(clips = p.clips.with(k, p.clips[k].lasting(length - d)))
    if (k == 0) p = p.copy(tempo = p.tempo?.let { it.copy(offset = it.offset - d) })
    return p.moveTimes { t -> if (t < from + 1e-9) t else maxOf(if (last) 0.0 else from, t - d) }
}

/** Closes a gap someone picked. */
fun Project.closeGap(id: UUID): Project {
    val k = clips.indexOfFirst { it.id == id && it.isGap }
    return if (k < 0) this else shortenGap(k, clips[k].duration)
}

/** The video lasts until `to`: nothing on the main track there. */
private fun Project.reach(to: Double): Project {
    val d = to - duration
    if (d <= GAP_MIN) return this
    val g = clips.lastOrNull()?.takeIf { it.isGap } ?: return copy(clips = clips + gapClip(d))
    return copy(clips = clips.with(clips.size - 1, g.lasting(g.duration + d)))
}

/** The project after its gaps were kept right, and how far everything moved in time (the playhead goes along). */
data class SettledGaps(val project: Project, val shift: Double)

/**
 * Keeps the gaps right after an edit (`old`: the project before it), see iOS `Project.settleGaps`:
 * - a layer pulled in front of the start opens a gap there and everything else moves on;
 * - the start or the end of the video that a layer held follows that layer, both ways, and the gap goes with the last
 *   layer over it (an empty place nobody held, made on the Mac, stays);
 * - a layer put or stretched past the end makes the video last until it ends, one left hanging over by a trim doesn't.
 */
fun Project.settleGaps(old: Project): SettledGaps {
    if (!hasGaps && !old.hasGaps && overlays.none { it.holdsVideo && (it.start < 0 || it.end > duration) }) return SettledGaps(this, 0.0)
    var p = this
    var shift = 0.0
    // no transition into or out of nothing: without its overlap what comes after sits later
    if (p.clips.indices.any { it > 0 && p.clips[it].cut != null && !p.isCut(it - 1) }) {
        val overlapped = p
        p = p.copy(clips = p.clips.mapIndexed { k, c -> if (k > 0 && c.cut != null && !overlapped.isCut(k - 1)) c.copy(cut = null) else c }).followFootage(overlapped)
    }
    // the layers whose end was put past the end of the video here, not left there by an edit of the clips (a copy or a
    // half of a layer that hung over already is not a new one)
    val was = old.overlays.associateBy { it.id }
    val clipsStayed = old.timingKey == p.timingKey
    val stretched = p.overlays.filter { o ->
        val b = was[o.id]
        o.holdsVideo && if (b != null) clipsStayed && abs(b.end - o.end) > 1e-6 else old.overlays.none { abs(it.end - o.end) < 1e-6 }
    }.mapTo(HashSet()) { it.id }
    // the video began with a layer over an empty place
    val headHeld = old.clips.firstOrNull()?.isGap == true && (old.layersSpan?.first ?: 1.0) < GAP_MIN

    // nothing but layers: the video is as long as they are, from the first one on
    if (!p.hasFootage && !old.hasFootage && p.hasGaps && headHeld && p.clips.size == 1) {
        val (a, b) = p.layersSpan ?: return SettledGaps(p.copy(clips = emptyList()), 0.0)
        if (abs(a) > GAP_MIN) p = p.moveTimes { maxOf(0.0, it - a) }
        return SettledGaps(p.copy(clips = listOf(p.clips[0].lasting(b - a))), -a)
    }

    // 1. in front of the start
    val first = p.overlays.filter { it.holdsVideo }.minOfOrNull { it.start }
    if (first != null && first < 0) {
        if (-first > GAP_MIN) { p = p.openHead(-first); shift -= first }
        p = p.copy(overlays = p.overlays.map { if (it.start < 0) it.copy(start = 0.0) else it })
    } else if (headHeld && p.clips.firstOrNull()?.id == old.clips[0].id) {
        // 2. the layer that held the start moved on, or went
        val d = minOf(p.layersSpan?.first ?: Double.POSITIVE_INFINITY, p.clips[0].duration)
        if (d > GAP_MIN) { p = p.shortenGap(0, d); shift -= d }
    }

    // 3. gaps between the clips (a clip was put in front of a title): only while something shows over them
    val oldStarts = old.clipStarts
    old.clips.forEachIndexed { k, g ->
        if (!g.isGap || !old.covered(oldStarts[k], oldStarts[k] + g.duration)) return@forEachIndexed
        val i = p.clips.indexOfFirst { it.id == g.id }
        if (i <= 0 || i >= p.clips.size - 1) return@forEachIndexed
        val from = p.clipStarts[i]
        if (!p.covered(from, from + p.clips[i].duration)) p = p.shortenGap(i, p.clips[i].duration)
    }

    // 4. the end
    val g = p.clips.lastOrNull(); val before = old.clips.lastOrNull(); val held = old.layersSpan
    if (g != null && g.isGap && before != null && before.isGap && before.id == g.id && held != null && abs(held.second - old.duration) < 0.02) {
        val from = p.clipStarts.last(); val to = maxOf(p.layersSpan?.second ?: 0.0, from)
        p = p.copy(clips = if (to - from < GAP_MIN) p.clips.dropLast(1) else p.clips.with(p.clips.size - 1, g.lasting(to - from)))
    }
    p.overlays.filter { it.id in stretched }.maxOfOrNull { it.end }?.let { p = p.reach(it) }
    return SettledGaps(p, shift)
}
