// Ported from Bombocut/Editor/StackEdits.swift and the Stack parts of EditorModel.swift (iOS 1.3.2): the edits on
// a whole Stack as pure functions on the project (the editor calls them inside one undo step). Tested in
// StackEditsTest.
package cz.krechler.bombocut.model

import java.util.UUID
import kotlin.math.abs

/** iOS stackClips: the picked clips (and any between them) become a Stack; a clip in another Stack moves over. */
fun Project.stackingClips(ids: Set<UUID>): Pair<Project, UUID>? {
    val idx = clips.indices.filter { clips[it].id in ids }
    val a = idx.minOrNull() ?: return null
    val b = idx.max()
    if (b <= a) return null
    val members = clips.subList(a, b + 1).map { it.id }
    val st = ClipStack(clipIDs = members)
    val others = stacks.map { s -> s.copy(clipIDs = s.clipIDs.filter { it !in members }) }
    return copy(stacks = others + st).syncStackSpeeds() to st.id
}

/** iOS unstackSelected: the Stack goes, its clips stay exactly as they are (its speed leaves them). */
fun Project.unstacking(id: UUID): Project {
    val k = stacks.indexOfFirst { it.id == id }
    if (k < 0) return this
    return copy(stacks = stacks.toMutableList().also { it.removeAt(k) }).syncStackSpeeds()
}

/** iOS unstackSelected for an old project's clip that holds clips inside it (Clip.stack): they come back in its place. */
fun Project.unstackingInner(clipID: UUID): Project? {
    val i = clips.indexOfFirst { it.id == clipID }
    if (i < 0) return null
    val inner = clips[i].stack?.takeIf { it.isNotEmpty() } ?: return null
    val parts = inner.toMutableList().also { it[0] = it[0].copy(cut = clips[i].cut) }
    return copy(clips = clips.toMutableList().also { it.removeAt(i); it.addAll(i, parts) })
}

/** iOS toggleStackOpen (saved, not an undo step). */
fun Project.togglingStackOpen(id: UUID): Project =
    copy(stacks = stacks.map { if (it.id == id) it.copy(open = !it.open) else it })

/** iOS deleteSelectedStack: the Stack and every clip in it. */
fun Project.deletingStack(id: UUID): Project {
    val st = stacks.firstOrNull { it.id == id } ?: return this
    val ids = st.clipIDs.toSet()
    return copy(clips = clips.filter { it.id !in ids }, stacks = stacks.filter { it.id != id })
}

/** iOS duplicateStack: a copy of its clips and its layer right after it (closed). Returns the copy's id. */
fun Project.duplicatingStack(id: UUID): Pair<Project, UUID>? {
    val k = stacks.indexOfFirst { it.id == id }
    if (k < 0) return null
    val r = stackRange(stacks[k]) ?: return null
    val copies = clips.subList(r.first, r.last + 1).mapIndexed { j, c -> c.copy(id = UUID.randomUUID(), cut = if (j == 0) null else c.cut) }
    val st = stacks[k].copy(id = UUID.randomUUID(), open = false, clipIDs = copies.map { it.id })
    val p = copy(clips = clips.toMutableList().also { it.addAll(r.last + 1, copies) },
                 stacks = stacks.toMutableList().also { it.add(k + 1, st) })
    return p.syncStackSpeeds() to st.id
}

/** iOS setStackSpeed: one speed on top of each clip's own; its keyframes stay on the same moments of the footage. */
fun Project.settingStackSpeed(id: UUID, v0: Double): Project {
    val k = stacks.indexOfFirst { it.id == id }
    if (k < 0) return this
    val v = v0.coerceIn(0.05, 15.0)
    val old = stacks[k].speed
    if (abs(old - v) <= 1e-6) return this
    return copy(stacks = stacks.toMutableList().also { it[k] = it[k].copy(speed = v).scaleTime(old / v) }).syncStackSpeeds()
}

/** iOS fitStack: every clip of the Stack fitted (or filled), their keyframes too. */
fun Project.fittingStack(id: UUID, fill: Boolean): Project {
    val st = stacks.firstOrNull { it.id == id } ?: return this
    val ids = st.clipIDs.toSet()
    val a = canvas.aspect
    return copy(clips = clips.map { c ->
        if (c.id !in ids) return@map c
        val t = ClipTransform(scale = if (fill) ClipPlacement.fillScale(c.aspect ?: a, a) else 1.0)
        c.copy(fill = false, transform = t, keyframes = c.keyframes.map { it.copy(look = it.look.copy(transform = t)) })
    })
}

/** A change to Stack `id` (its look, crop, filter, volume...). */
fun Project.changingStack(id: UUID, change: (ClipStack) -> ClipStack): Project =
    copy(stacks = stacks.map { if (it.id == id) change(it) else it })

/** Whether the Stack's clips are all disabled (iOS selectionOff for a Stack). */
fun Project.stackOff(id: UUID): Boolean? {
    val st = stacks.firstOrNull { it.id == id } ?: return null
    val ids = st.clipIDs.toSet()
    return clips.filter { it.id in ids }.all { it.isOff }
}

/** Disable / Enable a whole Stack: all its clips (iOS toggleDisabled). */
fun Project.disablingStack(id: UUID, off: Boolean): Project {
    val st = stacks.firstOrNull { it.id == id } ?: return this
    val ids = st.clipIDs.toSet()
    val v: Boolean? = if (off) true else null
    return copy(clips = clips.map { if (it.id in ids) it.copy(disabled = v) else it })
}

/**
 * iOS splitStack: the Stack cut at timeline time `now` into two Stacks (the clip there is split, each keeps its
 * part of the layer). `halves` cuts one clip at a source time (EditorModel.clipHalves). Returns the second
 * Stack's id, or null when the playhead is too near the Stack's ends.
 */
fun Project.splittingStack(id: UUID, now: Double, halves: (Clip, Double) -> Pair<Clip, Clip>?): Pair<Project, UUID>? {
    val k = stacks.indexOfFirst { it.id == id }
    if (k < 0) return null
    val st = stacks[k]
    val span = stackTime(st) ?: return null
    val r = stackRange(st) ?: return null
    val local = now - span.first
    val length = span.second - span.first
    val hit = clipIndex(now) ?: return null
    if (local <= 0.1 || local >= length - 0.1 || hit.first !in r) return null
    val list = clips.toMutableList()
    val i = hit.first
    val c = list[i]
    val src = c.retime.source(now - hit.second)
    var last = i      // the last clip of the first part
    val cut = halves(c, src)
    if (cut != null) {
        list[i] = cut.first
        list.add(i + 1, cut.second)
    } else if (now - hit.second < c.duration / 2) {
        last = i - 1
    }
    val end = r.last + (list.size - clips.size)
    if (last < r.first || last >= end) return null
    val first = list.subList(r.first, last + 1).map { it.id }
    val second = list.subList(last + 1, end + 1).map { it.id }
    if (first.isEmpty() || second.isEmpty()) return null
    val (sa, sb) = st.halves(local, length, first, second)
    val p = copy(clips = list, stacks = stacks.toMutableList().also { it[k] = sa; it.add(k + 1, sb) })
    return p.syncStackSpeeds() to sb.id
}

/**
 * The project as it sounds (iOS CompositionBuilder: stackVolume, stackFadeIn / stackFadeOut): each clip in a Stack
 * gets the Stack's volume on top of its own, the first clip its fade in and the last its fade out.
 */
fun Project.withStackSound(): Project {
    if (stacks.none { abs(it.volume - 1) > 0.001 || it.fadeIn > 0.01 || it.fadeOut > 0.01 }) return this
    val vol = HashMap<UUID, Double>(); val fin = HashMap<UUID, Double>(); val fout = HashMap<UUID, Double>()
    for (st in stacks) {
        if (abs(st.volume - 1) > 0.001) for (id in st.clipIDs) vol[id] = st.volume
        val r = stackRange(st) ?: continue
        if (st.fadeIn > 0.01) fin[clips[r.first].id] = st.fadeIn
        if (st.fadeOut > 0.01) fout[clips[r.last].id] = st.fadeOut
    }
    return copy(clips = clips.map { c ->
        val v = vol[c.id]; val a = fin[c.id]; val b = fout[c.id]
        if (v == null && a == null && b == null) c
        else c.copy(volume = c.volume * (v ?: 1.0), fadeIn = maxOf(c.fadeIn, a ?: 0.0), fadeOut = maxOf(c.fadeOut, b ?: 0.0))
    })
}
