// Ported from Bombocut/Model/Captions.swift ("Captions follow their footage"), FollowFootage.swift, Overlay.swift
// (remapOverlays) and Audio.swift (remapAudio), iOS a1ec1329: after clips are moved, trimmed, split, sped up or deleted,
// captions, overlays and sounds stay on the footage they belong to.
package cz.krechler.bombocut.model

import java.util.UUID
import kotlin.math.abs

/** What is on screen at timeline time t: which clip, and which moment of its source. */
data class Located(val index: Int, val id: UUID, val media: String, val src: Double)

/** For a `held` clip (its video was swapped for another one, played backwards) the moment is its time on the timeline,
 *  not in its source. */
fun Project.locate(t: Double, held: Set<UUID> = emptySet()): Located? {
    if (t < 0 || t > duration + 0.05) return null
    val hit = clipIndex(minOf(t, maxOf(0.0, duration - 1e-4))) ?: return null
    val c = clips[hit.first]
    return Located(hit.first, c.id, c.mediaFile, if (c.id in held) t - hit.second else c.retime.source(t - hit.second))
}

/** Where that moment of footage now sits on the timeline (same clip, or a piece of it after a split). */
fun Project.timeline(id: UUID, media: String, src: Double, oldIndex: Int, held: Set<UUID> = emptySet()): Pair<Double, Int>? {
    val starts = clipStarts
    if (id in held) {
        val i = clips.indexOfFirst { it.id == id }
        if (i >= 0) return (starts[i] + minOf(maxOf(src, 0.0), clips[i].duration)) to i
    }
    fun fits(c: Clip) = src >= c.inPoint - 0.02 && src <= c.outPoint + 0.02
    var pick: Int? = clips.indexOfFirst { it.id == id && fits(it) }.takeIf { it >= 0 }
    // (gaps have no footage: one is never a piece of another)
    if (pick == null && media != GAP_FILE) pick = clips.indices.filter { clips[it].mediaFile == media && fits(clips[it]) }.minByOrNull { abs(it - oldIndex) }
    val i = pick ?: return null
    val c = clips[i]
    val s = src.coerceIn(c.inPoint, c.outPoint)
    return (starts[i] + c.retime.local(s)) to i
}

/** Where the moment under timeline time `t` sits in `new` (this project after an edit), null when it was cut out. */
fun Project.moved(t: Double, new: Project, held: Set<UUID> = emptySet()): Pair<Double, Int>? =
    locate(t, held)?.let { new.timeline(it.id, it.media, it.src, it.index, held) }

/** Something that starts at `from` and lasts until `to` lost the footage under its very start: the first moment under it
 *  that is still on the timeline of `new`. Null when its start is still there, or nothing under it is. */
fun Project.firstKept(from: Double, to: Double, new: Project, held: Set<UUID> = emptySet()): Double? {
    fun stays(t: Double) = moved(t + 0.001, new, held) != null
    if (stays(from)) return null
    val starts = clipStarts
    val times = ArrayList<Double>()
    for ((k, c) in clips.withIndex()) {
        if (starts[k] >= to || starts[k] + c.duration <= from) continue
        // (in a transition the clip before counts until the middle of it, like in `clipIndex`)
        times += if (k == 0) 0.0 else starts[k] + (starts[k - 1] + clips[k - 1].duration - starts[k]) / 2
        for (n in new.clips) if (n.mediaFile == c.mediaFile && n.inPoint > c.inPoint && n.inPoint < c.outPoint) {
            times += starts[k] + c.retime.local(n.inPoint)
        }
    }
    return times.filter { it > from && it < to - 0.05 }.sorted().firstOrNull(::stays)
}

/** Fingerprint of everything that decides where clips sit in time. */
val Project.timingKey: List<Any>
    get() = clips.indices.flatMap { k -> val c = clips[k]; listOf(c.id, c.inPoint, c.outPoint, c.duration, overlap(k)) }

/**
 * Moves words and cues along with the footage they belong to; speech whose footage is gone is dropped, manual text edits
 * are kept. A line stays as long as one of its words is still said: it starts with the first of them, lasts until the last
 * one (also over a cut inside it), and the words that were cut out leave its text.
 */
fun Captions.remapped(old: Project, new: Project, held: Set<UUID> = emptySet()): Captions {
    class Place(val start: Double, val end: Double, val clip: Int)
    fun map(s: Double, e: Double): Place? {
        val mid = (s + e) / 2
        val a = old.locate(minOf(maxOf(s, 0.0), mid), held) ?: return null
        val ns = new.timeline(a.id, a.media, a.src, a.index, held) ?: return null
        // end: same clip, so a speed change stretches it the same way
        val b = old.locate(e - 1e-4, held)
        val t = if (b != null && b.id == a.id) new.timeline(a.id, a.media, b.src, a.index, held) else null
        val ne = if (t != null && t.second == ns.second) t.first
                 else minOf(ns.first + (e - s), new.clipStarts[ns.second] + new.clips[ns.second].duration)
        return Place(ns.first, maxOf(ne, ns.first + 0.04), ns.second)
    }
    fun CaptionWord.at(p: Place) = CaptionWord(text, p.start, p.end, big = big, extra = extra)
    val newWords = words.mapNotNull { w -> map(w.start, w.end)?.let { w.at(it) } }.sortedBy { it.start }
    val newCues = mutableListOf<CaptionCue>()
    for (q in cues) {
        val places = q.words.map { map(it.start, it.end) }
        val kept = places.indices.filter { places[it] != null }
        if (kept.isEmpty() && q.words.isNotEmpty()) continue
        var from = maxOf(q.start, 0.0)
        if (old.moved(from, new, held) == null) {
            from = (if (q.words.isEmpty()) old.firstKept(q.start, q.end, new, held)?.let { it + 0.001 } else q.words[kept[0]].start) ?: continue
        }
        val r = map(from, q.end) ?: continue
        var end = r.end
        // on to its last word, clip after clip, as long as nothing else got in between
        var atOld = from; var atNew = r.start; var atClip = r.clip; var whole = true
        fun reach(was: Double, now: Double, clip: Int): Boolean {
            if (now < atNew - 0.001 || !(clip == atClip || clip == atClip + 1 || now - atNew <= was - atOld + 0.05)) return false
            atOld = was; atNew = now; atClip = clip
            return true
        }
        for (k in kept) {
            if (q.words[k].start < from) continue
            val m = places[k]!!
            if (!reach(q.words[k].start, m.start, m.clip)) { whole = false; break }
            end = maxOf(end, m.end)
        }
        // and to its own end, when that is still there (a line stays a moment longer than its last word)
        if (whole) old.moved(q.end - 1e-4, new, held)?.let { e -> if (reach(q.end, e.first, e.second)) end = maxOf(end, e.first) }
        newCues += q.copy(start = r.start, end = end, text = q.textKeeping(kept), words = kept.map { q.words[it].at(places[it]!!) })
    }
    newCues.sortBy { it.start }
    for (i in 0 until newCues.size - 1) {
        if (newCues[i].end > newCues[i + 1].start - 0.02) {
            newCues[i] = newCues[i].copy(end = maxOf(newCues[i].start + 0.1, newCues[i + 1].start - 0.02))
        }
    }
    return copy(words = newWords, cues = newCues, cuts = cuts?.mapNotNull { t -> map(t - 0.01, t + 0.01)?.let { it.start + 0.01 } })
}

/** The text with only these of its words (a cut took the others). A line someone rewrote, so that it no longer goes word by
 *  word, stays as it is. */
fun CaptionCue.textKeeping(kept: List<Int>): String {
    if (kept.size >= words.size) return text
    fun plain(w: String) = CaptionCutter.stripPunctuation(w).lowercase()
    val lines = text.split("\n").map { l -> l.split(" ").filter { it.isNotEmpty() } }.filter { it.isNotEmpty() }
    val all = lines.flatten()
    if (all.size != words.size || !all.zip(words).all { (a, w) -> plain(a) == plain(w.text) }) return text
    var k = 0
    return lines.map { l -> l.filter { k++ in kept } }.filter { it.isNotEmpty() }.joinToString("\n") { it.joinToString(" ") }
}

/** Same for overlays: each one follows the footage it starts on, or the first moment under it that stayed when that start
 *  was cut out. */
fun remapOverlays(list: List<Overlay>, old: Project, new: Project, held: Set<UUID> = emptySet()): List<Overlay> = list.mapNotNull { o ->
    val from = old.firstKept(o.start, o.end, new, held) ?: o.start
    val n = old.moved(minOf(from + 0.001, maxOf(old.duration - 0.001, 0.0)), new, held)
    // its footage is gone: it stays where it was, if the timeline still reaches there
    if (n == null) (if (o.start < new.duration - 0.05) o else null) else o.copy(start = maxOf(0.0, n.first - 0.001))
}

/** Same for sounds. */
fun remapAudio(list: List<AudioItem>, old: Project, new: Project, held: Set<UUID> = emptySet()): List<AudioItem> = list.mapNotNull { a ->
    val from = old.firstKept(a.start, a.end, new, held) ?: a.start
    val n = old.moved(minOf(from + 0.001, maxOf(old.duration - 0.001, 0.0)), new, held)
    if (n == null) (if (a.start < new.duration - 0.05) a else null) else a.copy(start = maxOf(0.0, n.first - 0.001))
}

/**
 * Captions, layers and sounds stick to the footage they belong to, after the clips changed from `before` (iOS
 * Project.follow). `trimmed`: a trim or roll of a clip's edge, a Stack's layers are cut with its footage
 * (`pinStackLayers`). `held`: clips whose video was swapped for another one of the same length (Reverse): what is over them
 * stays at its time, the moments of the two videos have nothing in common.
 */
fun Project.followFootage(before: Project, trimmed: Boolean = false, held: Set<UUID> = emptySet()): Project {
    val now = settleStacks()
    if (before.timingKey == now.timingKey) return now
    var p = now.copy(captionTracks = now.captionTracks.map { it.remapped(before, now, held) })
    if (p.overlays.isNotEmpty()) {
        // (one added in this same edit was placed on the new timeline already: it stays)
        val known = before.overlays.map { it.id }.toSet()
        val moved = remapOverlays(p.overlays.filter { it.id in known }, before, now, held).associateBy { it.id }
        p = p.copy(overlays = p.overlays.mapNotNull { if (it.id in known) moved[it.id] else it })
        // a Stack's own layers keep their place against it when it only moved
        p = p.followStacks(before)
        // trimmed: they stay on their frames, cut with the footage
        if (trimmed) p = p.pinStackLayers(before)
    }
    if (p.audio.isNotEmpty()) p = p.copy(audio = remapAudio(p.audio, before, now, held))
    return p
}
