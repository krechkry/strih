// Ported from Bombocut/Editor/StackEdits.swift and the Stack parts of EditorModel.swift (iOS 1.3.2): the edits on
// a whole Stack as pure functions on the project (the editor calls them inside one undo step). Tested in
// StackEditsTest.
package cz.krechler.bombocut.model

import java.util.UUID
import kotlin.math.abs

/**
 * iOS stackClips: the picked clips (and any between them) become a Stack; a clip in another Stack moves over.
 * Picked layers (texts, pictures, videos) join it when they sit over its clips (iOS 1.4, STK-01); the others are
 * left out (`leftOut` counts them).
 */
fun Project.stackingClips(ids: Set<UUID>): Pair<Project, UUID>? {
    val idx = clips.indices.filter { clips[it].id in ids }
    val a = idx.minOrNull() ?: return null
    val b = idx.max()
    val members = clips.subList(a, b + 1).map { it.id }
    var st = ClipStack(clipIDs = members)
    val layers = overlays.filter { it.id in ids && layerFits(it, st) }.map { it.id }
    // one clip makes a Stack only with a layer over it
    if (b <= a && layers.isEmpty()) return null
    st = st.copy(layerIDs = layers)
    val others = stacks.map { s -> s.copy(clipIDs = s.clipIDs.filter { it !in members }, layerIDs = s.layerIDs.filter { it !in layers }) }
    return copy(stacks = others + st).syncStackSpeeds() to st.id
}

/** How many picked layers can't join a Stack made of the picked clips (they aren't over its clips). */
fun Project.layersLeftOut(ids: Set<UUID>): Int {
    val idx = clips.indices.filter { clips[it].id in ids }
    val a = idx.minOrNull() ?: return 0
    val st = ClipStack(clipIDs = clips.subList(a, idx.max() + 1).map { it.id })
    return overlays.count { it.id in ids && !layerFits(it, st) }
}

/** iOS setStackLayers: the Stack's layers become exactly `ids` (those over its clips; taken out of any other Stack). */
fun Project.settingStackLayers(id: UUID, ids: Set<UUID>): Project {
    val st = stacks.firstOrNull { it.id == id } ?: return this
    val list = overlays.filter { it.id in ids && layerFits(it, st) }.map { it.id }
    if (list == st.layerIDs) return this
    val set = list.toSet()
    return copy(stacks = stacks.map { s -> if (s.id == id) s.copy(layerIDs = list) else s.copy(layerIDs = s.layerIDs.filter { it !in set }) })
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
    val layers = st.layerIDs.toSet()
    return copy(clips = clips.filter { it.id !in ids }, overlays = overlays.filter { it.id !in layers }, stacks = stacks.filter { it.id != id })
}

/** iOS duplicateStack: a copy of its clips and its layer right after it (closed). Returns the copy's id. */
fun Project.duplicatingStack(id: UUID): Pair<Project, UUID>? {
    val k = stacks.indexOfFirst { it.id == id }
    if (k < 0) return null
    val r = stackRange(stacks[k]) ?: return null
    val copies = clips.subList(r.first, r.last + 1).mapIndexed { j, c -> c.copy(id = UUID.randomUUID(), cut = if (j == 0) null else c.cut) }
    val length = stackTime(stacks[k])?.let { it.second - it.first } ?: 0.0
    // its layers come along, as far after the originals as the copy is after the Stack
    val layers = stacks[k].layerIDs.toSet()
    val copiedLayers = overlays.filter { it.id in layers }.map { it.copy(id = UUID.randomUUID(), start = it.start + length) }
    val st = stacks[k].copy(id = UUID.randomUUID(), open = false, clipIDs = copies.map { it.id }, layerIDs = copiedLayers.map { it.id })
    val p = copy(clips = clips.toMutableList().also { it.addAll(r.last + 1, copies) }, overlays = overlays + copiedLayers,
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
    val (sa0, sb0) = st.halves(local, length, first, second)
    // its layers: each goes with the half it starts in
    val starts = overlays.associate { it.id to it.start }
    val sa = sa0.copy(layerIDs = st.layerIDs.filter { (starts[it] ?: 0.0) < now })
    val sb = sb0.copy(layerIDs = st.layerIDs.filter { (starts[it] ?: 0.0) >= now })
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
