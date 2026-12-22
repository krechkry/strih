// Stacks (iOS 1.4 EditorModel stackClips / unstackSelected / deleteSelectedStack, the Stack tools): clips held
// together and acting as one clip: one move / zoom / turn, look, filter and keyframes on top of each clip's own.
// Android-obdoba of the pick: the Stack tool, then taps on the clips, then ✓. Layers in Stacks, Open stack and the
// Stack's own speed / crop / mask are not on Android yet (iOS keeps them in the project).
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.layerFits

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.padding
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.ClipTransform
import java.util.UUID

val EditorModel.selectedStack: ClipStack? get() = selectedStackID?.let { id -> project.stacks.firstOrNull { it.id == id } }

/** The picked clips (and any between them) become a Stack (a clip in another Stack moves over). One clip alone
 *  makes no Stack on Android (iOS: only with a layer over it). */
fun EditorModel.stackClips(ids: Set<UUID>): Boolean {
    val idx = project.clips.indices.filter { project.clips[it].id in ids }
    val a = idx.minOrNull() ?: run {
        // no clips: a Stack of layers only (iOS 1.5 24), two layers or more, in their drawing order
        val layers = project.overlays.filter { it.id in ids }.map { it.id }
        if (layers.size < 2) return false
        val st = ClipStack(clipIDs = emptyList(), layerIDs = layers)
        mutate { p -> p.putStack(st).syncStackSpeeds() }
        selectedOverlayID = null; selectedClipID = null
        selectedStackID = st.id
        return true
    }
    val b = idx.max()
    val members = project.clips.subList(a, b + 1).map { it.id }
    var st = ClipStack(clipIDs = members)
    // picked texts, pictures and videos join it too when they sit over its clips (a frame at least), in the order
    // they are drawn (iOS stackClips)
    val probe = project.copy(stacks = project.stacks + st)
    val picked = project.overlays.filter { it.id in ids }
    val fits = picked.filter { probe.layerFits(it, st) }
    // one clip makes a Stack only with a layer over it
    if (b == a && fits.isEmpty()) {
        if (picked.isNotEmpty()) note = cz.krechler.bombocut.app.loc("Only a layer over the Stack's clips can join it.")
        return picked.isNotEmpty()
    }
    st = st.copy(layerIDs = fits.map { it.id })
    // clips (and layers) that were in another Stack move over cleanly (iOS 1.5 24 putStack)
    mutate { p -> p.putStack(st).syncStackSpeeds() }
    selectedClipID = null; selectedOverlayID = null
    selectedStackID = st.id
    if (fits.size < picked.size) note = cz.krechler.bombocut.app.loc("Only a layer over the Stack's clips can join it.")
    return true
}

/** The Stack's clips come back exactly as they were. */
fun EditorModel.unstackSelected() {
    val st = selectedStack ?: return unstackSelectedClip()
    mutate { p -> p.copy(stacks = p.stacks.filter { it.id != st.id }).syncStackSpeeds() }
    selectedStackID = null
    selectedClipID = st.clipIDs.firstOrNull()
}

/** A clip that holds an old-style Stack of clips inside it (`Clip.stack`, projects from an older iPhone build): its
 *  clips back in its place on the timeline, the first one keeping the way in (iOS unstackSelected). */
fun EditorModel.unstackSelectedClip() {
    val id = selectedClipID ?: return
    val parts = unstackedClip(project, id) ?: return
    mutate { p -> unstackClip(p, id) ?: p }
    selectedClipID = parts.first().id
}

/** The clips a clip with an inner Stack turns into, or null when it has none. */
fun unstackedClip(p: cz.krechler.bombocut.model.Project, id: UUID): List<cz.krechler.bombocut.model.Clip>? {
    val c = p.clips.firstOrNull { it.id == id } ?: return null
    val inner = c.stack?.takeIf { it.isNotEmpty() } ?: return null
    return listOf(inner[0].copy(cut = c.cut)) + inner.drop(1)
}

/** The project with that clip's inner Stack laid out on the timeline in its place. */
fun unstackClip(p: cz.krechler.bombocut.model.Project, id: UUID): cz.krechler.bombocut.model.Project? {
    val parts = unstackedClip(p, id) ?: return null
    return p.copy(clips = p.clips.flatMap { if (it.id == id) parts else listOf(it) })
}

/** The Stack and its clips gone (iOS deleteSelectedStack). */
fun EditorModel.deleteSelectedStack() {
    val st = selectedStack ?: return
    mutate { p -> p.copy(clips = p.clips.filter { it.id !in st.clipIDs }, overlays = p.overlays.filter { it.id !in st.layerIDs },
                         stacks = p.stacks.filter { it.id != st.id }) }
    selectedStackID = null
}

/** Open stack: its clips (and layers) can be picked and edited one by one; Close stack picks the whole Stack again. */
fun EditorModel.toggleStackOpen(id: UUID) {
    val st = project.stacks.firstOrNull { it.id == id } ?: return
    val open = !st.open
    mutate { p -> p.copy(stacks = p.stacks.map { if (it.id == id) it.copy(open = open) else it }) }
    if (open) selectedStackID = null
    else {
        if (selectedClipID in st.clipIDs) selectedClipID = null
        if (selectedOverlayID in st.layerIDs) selectedOverlayID = null
        selectedStackID = id
    }
}

/** Layers: pick the texts, pictures and videos over the picked Stack's clips that belong to it. */
fun EditorModel.startStackLayersPick() {
    val st = selectedStack ?: return
    pauseAsk += 1
    quickMenu = null
    stackLayersPick = st.id to (st.clipIDs + st.layerIDs).toSet()
}

// MARK: What is in a Stack (iOS 1.5.2 33): clips and layers go in and out only through the Stack's Layers

/** The Stack as its Layers pick has it right now: its clips are the picked ones and every clip between them (a Stack
 *  holds neighbours), its layers the picked ones that sit over those clips; how many didn't. Its look stays. */
fun EditorModel.stackAsPicked(stackID: UUID, ids: Set<UUID>): Pair<ClipStack, Int>? {
    var st = project.stacks.firstOrNull { it.id == stackID } ?: return null
    val idx = project.clips.indices.filter { project.clips[it].id in ids }
    st = st.copy(clipIDs = if (idx.isEmpty()) emptyList() else project.clips.subList(idx.first(), idx.last() + 1).map { it.id })
    val picked = project.overlays.filter { it.id in ids }
    // a Stack of layers only takes its time from them; with clips the layers must sit over the clips
    st = st.copy(layerIDs = picked.map { it.id })
    val fits = picked.filter { st.isLayersOnly || project.layerFits(it, st) }
    return st.copy(layerIDs = fits.map { it.id }) to picked.size - fits.size
}

/** The clip can leave the Stack being picked: only from its ends, the clips in between stay together. */
fun EditorModel.canLeaveStack(id: UUID, picked: Set<UUID>): Boolean {
    val idx = project.clips.indices.filter { project.clips[it].id in picked }
    val k = project.clips.indexOfFirst { it.id == id }
    return k < 0 || idx.isEmpty() || k == idx.first() || k == idx.last()
}

/**
 * Layers (Vrstvy) of a Stack applied: the picked clips and layers are what the Stack holds now. A clip that was in
 * another Stack moves over (`Project.putStack`), a clip taken out is a plain clip again. The Stack keeps its keyframes,
 * tracking and stabilization on the same moments of the video. One undo step.
 */
fun EditorModel.setStackMembers(stackID: UUID, ids: Set<UUID>) {
    val old = project.stacks.firstOrNull { it.id == stackID } ?: return
    val (new, dropped) = stackAsPicked(stackID, ids) ?: return
    if (new.clipIDs.isEmpty() && new.layerIDs.isEmpty()) return
    if (new.clipIDs != old.clipIDs || new.layerIDs != old.layerIDs) {
        // the Stack starts somewhere else now: what runs on its time stays on the same moments
        val probe = project.copy(stacks = project.stacks.map { if (it.id == stackID) new else it })
        val o = project.stackTime(old); val n = probe.stackTime(new)
        val st = if (o != null && n != null) new.shiftTime(o.first - n.first) else new
        val picked = project.clips.count { it.id in ids }
        mutate { p -> p.putStack(st).syncStackSpeeds() }
        if (dropped > 0) toast(cz.krechler.bombocut.app.loc("Only a layer over the Stack's clips can join it."))
        else if (st.clipIDs.size > picked) toast(cz.krechler.bombocut.app.loc("The clips between joined the Stack too."))
        tick(Tick.success)
    }
    selectedOverlayID = null; selectedClipID = null
    selectedStackID = stackID
}

fun EditorModel.changeStack(change: (ClipStack) -> ClipStack) {
    val st = selectedStack ?: return
    val n = change(st)
    if (n == st) return
    mutate { p -> p.copy(stacks = p.stacks.map { if (it.id == st.id) n else it }).syncStackSpeeds() }
}

/** The Stack's time under the playhead (seconds from its start), null when the playhead is off it. */
val EditorModel.stackLocal: Double?
    get() {
        val st = selectedStack ?: return null
        val (a, b) = project.stackTime(st) ?: return null
        return if (currentTime < a - 0.001 || currentTime > b + 0.001) null else (currentTime - a).coerceIn(0.0, b - a)
    }

/** The Stack's placement, like a clip's: with keyframes it changes (or adds) the one under the playhead. */
fun EditorModel.setStackTransform(change: (ClipTransform) -> ClipTransform) = changeStack { st ->
    if (st.keyframes.isEmpty()) st.copy(transform = change(st.transform))
    else {
        val s = stackLocal ?: return@changeStack st
        val here = st.keyframes.firstOrNull { kotlin.math.abs(it.t - s) < 1.0 / 30 }
        val look = here?.look ?: st.look(s)
        val k = (here ?: st.keyAt(s)).copy(look = look.copy(transform = change(look.transform)))
        st.copy(keyframes = (st.keyframes.filter { it.id != k.id } + k).sortedBy { it.t })
    }
}

// MARK: Stack panels (iOS stackTools: Transform, Filters on the Stack)

@androidx.compose.runtime.Composable
fun StackTransformSheet(model: EditorModel) {
    val st = model.selectedStack ?: return
    val shown = if (st.keyframes.isEmpty()) st.transform else st.look(model.stackLocal ?: 0.0).transform
    var t by androidx.compose.runtime.remember(st.id, shown) { androidx.compose.runtime.mutableStateOf(shown) }
    @androidx.compose.runtime.Composable
    fun row(title: String, text: String, value: Double, range: ClosedFloatingPointRange<Double>,
            set: (ClipTransform, Double) -> ClipTransform) {
        androidx.compose.foundation.layout.Row {
            androidx.compose.material3.Text(cz.krechler.bombocut.app.loc(title), color = cz.krechler.bombocut.app.Theme.muted,
                fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, modifier = androidx.compose.ui.Modifier.weight(1f))
            androidx.compose.material3.Text(text, color = androidx.compose.ui.graphics.Color.White, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold)
        }
        BSlider(value, range, { v -> t = set(t, v) }, { val now = t; model.setStackTransform { now } })
    }
    androidx.compose.material3.Text(cz.krechler.bombocut.app.loc("Stack"), color = androidx.compose.ui.graphics.Color.White,
        fontWeight = androidx.compose.ui.text.font.FontWeight.Black)
    row("X", "${Math.round(t.x * 100)} %", t.x * 100, -100.0..100.0) { tr, v -> tr.copy(x = v / 100) }
    row("Y", "${Math.round(t.y * 100)} %", t.y * 100, -100.0..100.0) { tr, v -> tr.copy(y = v / 100) }
    row("Scale", "${Math.round(t.scale * 100)} %", kotlin.math.log2(maxOf(t.scale, 0.01)), kotlin.math.log2(0.1)..kotlin.math.log2(5.0)) { tr, v -> tr.copy(scale = Math.pow(2.0, v)) }
    row("Rotation", "${Math.round(Math.toDegrees(t.rotation))}°", Math.toDegrees(t.rotation), -180.0..180.0) { tr, v -> tr.copy(rotation = Math.toRadians(v)) }
    // the crop of the whole Stack (iOS CropSheet on a Stack)
    // its placement onto other Stacks, clips and layers (iOS 1.5 24)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.transform)
}

// MARK: Clip tools on a whole Stack (iOS StackEdits.swift splitStack / duplicateStack / fitStack, resetStackTransform)

/** Cuts the picked Stack at the playhead into two Stacks (the clip there is split). The second one is picked. */
fun EditorModel.splitStack(): Boolean {
    val st = selectedStack ?: return false
    val (a, b) = project.stackTime(st) ?: return false
    val now = currentTime
    val local = now - a
    val length = b - a
    val r = project.stackRange(st) ?: return false
    val hit = project.clipIndex(now) ?: return false
    if (local <= 0.1 || local >= length - 0.1 || hit.first !in r) return false
    val clips = project.clips.toMutableList()
    val i = hit.first
    val start = project.clipStarts[i]
    val c = clips[i]
    var last = i
    val halves = EditorModel.clipHalves(c, c.retime.source(now - start))
    if (halves != null) { clips[i] = halves.first; clips.add(i + 1, halves.second) }
    else if (now - start < c.duration / 2) last = i - 1
    val end = r.last + (clips.size - project.clips.count())
    if (last < r.first || last >= end) return false
    val first = clips.subList(r.first, last + 1).map { it.id }
    val second = clips.subList(last + 1, end + 1).map { it.id }
    if (first.isEmpty() || second.isEmpty()) return false
    val (h1, h2) = st.halves(local, length, first, second)
    // its layers go with the half they start in (iOS splitStack)
    val starts = project.overlays.associate { it.id to it.start }
    val sa = h1.copy(layerIDs = st.layerIDs.filter { (starts[it] ?: 0.0) < now })
    val sb = h2.copy(layerIDs = st.layerIDs.filter { (starts[it] ?: 0.0) >= now })
    mutate { p ->
        val k = p.stacks.indexOfFirst { it.id == st.id }
        p.copy(clips = clips, stacks = p.stacks.toMutableList().also { it[k] = sa; it.add(k + 1, sb) }).syncStackSpeeds()
    }
    selectedStackID = sb.id
    return true
}

/** A copy of the whole Stack right after it (new clips, the same settings). */
fun EditorModel.duplicateStack() {
    val st = selectedStack ?: return
    val r = project.stackRange(st) ?: return
    val copies = project.clips.subList(r.first, r.last + 1).mapIndexed { j, c ->
        c.copy(id = UUID.randomUUID(), cut = if (j == 0) null else c.cut)
    }
    // its layers are copied too, onto the copy's time (iOS duplicateStack)
    val length = project.stackTime(st)?.let { it.second - it.first } ?: 0.0
    val layers = project.overlays.filter { it.id in st.layerIDs }.map { it.copy(id = UUID.randomUUID(), start = it.start + length) }
    val n = st.copy(id = UUID.randomUUID(), open = false, clipIDs = copies.map { it.id }, layerIDs = layers.map { it.id })
    mutate({ p ->
        val k = p.stacks.indexOfFirst { it.id == st.id }
        p.copy(clips = p.clips.toMutableList().also { it.addAll(r.last + 1, copies) },
               stacks = p.stacks.toMutableList().also { it.add(k + 1, n) }).syncStackSpeeds()
    }, { p -> p.copy(overlays = p.overlays + layers) })
    selectedStackID = n.id
}

/** Fit or fill every clip of the picked Stack (their keyframes too). */
fun EditorModel.fitStack(fill: Boolean) {
    val st = selectedStack ?: return
    val ids = st.clipIDs.toSet()
    val a0 = project.canvas.aspect
    mutate { p ->
        p.copy(clips = p.clips.map { c ->
            if (c.id !in ids) return@map c
            val a = c.aspect ?: a0
            val fitB = cz.krechler.bombocut.model.Clip.baseFraction(a, false, a0)
            val fillB = cz.krechler.bombocut.model.Clip.baseFraction(a, true, a0)
            val t = ClipTransform(scale = if (fill) fillB.first / maxOf(fitB.first, 1e-6) else 1.0)
            c.copy(fill = false, transform = t, keyframes = c.keyframes.map { k -> k.copy(look = k.look.copy(transform = t)) })
        })
    }
}

/** The Stack's own move / zoom / turn back to none (with keyframes: the one under the playhead). */
fun EditorModel.resetStackTransform() = setStackTransform { ClipTransform() }

/** The Stack's own volume, on top of each clip's. */
fun EditorModel.setStackVolume(v: Double) = changeStack { it.copy(volume = v.coerceIn(0.0, cz.krechler.bombocut.model.Gain.max)) }

/** The Stack's placement under the playhead (iOS stackTransformNow). */
val EditorModel.stackTransformNow: ClipTransform?
    get() {
        val st = selectedStack ?: return null
        return if (st.keyframes.isEmpty()) st.transform else st.look(stackLocal ?: 0.0).transform
    }

@androidx.compose.runtime.Composable
fun StackVolumeSheet(model: EditorModel) {
    val st = model.selectedStack ?: return
    var vol by androidx.compose.runtime.remember(st.id) { androidx.compose.runtime.mutableStateOf(st.volume) }
    androidx.compose.material3.Text(cz.krechler.bombocut.app.loc("Volume"), color = cz.krechler.bombocut.app.Theme.muted,
        fontWeight = androidx.compose.ui.text.font.FontWeight.Bold)
    androidx.compose.foundation.layout.Row(verticalAlignment = androidx.compose.ui.Alignment.CenterVertically) {
        androidx.compose.foundation.layout.Box(androidx.compose.ui.Modifier.weight(1f)) {
            BSlider(cz.krechler.bombocut.model.Gain.position(vol), 0.0..1.0, { vol = cz.krechler.bombocut.model.Gain.fromPosition(it) }, { model.setStackVolume(vol) })
        }
        androidx.compose.material3.Text(cz.krechler.bombocut.model.Gain.label(vol), color = androidx.compose.ui.graphics.Color.White,
            fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, modifier = androidx.compose.ui.Modifier.padding(start = 12.dp))
    }
    androidx.compose.material3.Text(cz.krechler.bombocut.app.loc("Goes to every clip in the stack."), color = cz.krechler.bombocut.app.Theme.muted,
        fontSize = androidx.compose.ui.unit.TextUnit(12f, androidx.compose.ui.unit.TextUnitType.Sp))
}


// MARK: Speed, captions and sound of a whole Stack (iOS setStackSpeed / StackSpeedView, openClipCaptions, extractStackAudio)

/** One speed on top of each of the Stack's clips' own speeds; its keyframes stay on the same moments. One undo step. */
fun EditorModel.setStackSpeed(v0: Double) {
    val st = selectedStack ?: return
    val v = v0.coerceIn(0.05, 15.0)
    val old = st.speed
    if (kotlin.math.abs(old - v) <= 1e-6) return
    mutate { p -> p.copy(stacks = p.stacks.map { if (it.id == st.id) it.copy(speed = v).scaleTime(old / v) else it }).syncStackSpeeds() }
}

/** Sound from video on a Stack: each of its clips' sound as its own sound under it, the clips muted (clips with a
 *  speed curve keep theirs). False when no clip has sound to give. */
fun EditorModel.stackSoundFromVideo(): Boolean {
    val st = selectedStack ?: return false
    val starts = project.clipStarts
    val items = mutableListOf<cz.krechler.bombocut.model.AudioItem>()
    val muted = mutableSetOf<java.util.UUID>()
    for (id in st.clipIDs) {
        val i = project.clips.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: continue
        val c = project.clips[i]
        if (c.still || c.hasCurve || c.volume <= 0.001) continue
        items += cz.krechler.bombocut.model.AudioItem(file = c.mediaFile, name = cz.krechler.bombocut.app.loc("Clip sound"),
            sourceDuration = c.sourceDuration, inPoint = c.inPoint, start = starts[i], duration = c.duration,
            speed = c.speed * st.speed, volume = c.volume * st.volume)
        muted += id
    }
    if (items.isEmpty()) return false
    mutate { p ->
        p.copy(audio = p.audio + items, clips = p.clips.map { if (it.id in muted) it.copy(volume = 0.0) else it },
               stacks = p.stacks.map { if (it.id == st.id) it.copy(volume = 1.0) else it })
    }
    return true
}

private val stackSpeedTicks = listOf(0.1, 0.25, 0.5, 1.0, 1.5, 2.0, 4.0, 10.0)

@androidx.compose.runtime.Composable
fun StackSpeedSheet(model: EditorModel) {
    val st = model.selectedStack ?: return
    var live by androidx.compose.runtime.remember(st.id) { androidx.compose.runtime.mutableStateOf<Double?>(null) }
    val v = live ?: st.speed
    val length = model.project.stackTime(st)?.let { it.second - it.first } ?: 0.0
    androidx.compose.foundation.layout.Row(verticalAlignment = androidx.compose.ui.Alignment.Bottom) {
        androidx.compose.material3.Text(cz.krechler.bombocut.app.Fmt.speed(v), color = androidx.compose.ui.graphics.Color.White,
            fontWeight = androidx.compose.ui.text.font.FontWeight.Black, fontSize = 40.sp, modifier = androidx.compose.ui.Modifier.weight(1f))
        androidx.compose.material3.Text(cz.krechler.bombocut.app.fmt("%.1fs", length) + " → " + cz.krechler.bombocut.app.fmt("%.1fs", length * st.speed / maxOf(v, 0.01)),
            color = cz.krechler.bombocut.app.Theme.muted, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
    }
    BSlider(kotlin.math.log10(maxOf(v, 0.05)), kotlin.math.log10(0.05)..kotlin.math.log10(15.0), { x ->
        var s = Math.pow(10.0, x)
        for (t in stackSpeedTicks) if (kotlin.math.abs(kotlin.math.log10(t) - x) < 0.025) s = t
        live = if (s >= 10) Math.round(s).toDouble() else Math.round(s * 100) / 100.0
    }) { live?.let { model.setStackSpeed(it) }; live = null }
    androidx.compose.foundation.layout.Row(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for (t in listOf(0.25, 0.5, 1.0, 2.0, 4.0)) {
            val on = kotlin.math.abs(v - t) < 0.001
            androidx.compose.material3.Text(cz.krechler.bombocut.app.Fmt.speed(t),
                color = if (on) androidx.compose.ui.graphics.Color.Black else androidx.compose.ui.graphics.Color.White,
                fontWeight = androidx.compose.ui.text.font.FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                modifier = androidx.compose.ui.Modifier.weight(1f)
                    .background(if (on) cz.krechler.bombocut.app.Theme.accent else cz.krechler.bombocut.app.Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                    .clickable { live = null; model.setStackSpeed(t) }.padding(vertical = 9.dp))
        }
    }
    androidx.compose.material3.Text(cz.krechler.bombocut.app.loc("Goes on top of each clip's own speed (their speed curves keep their shape). Keyframes stay on the same moments."),
        color = cz.krechler.bombocut.app.Theme.muted, fontSize = 13.sp, fontWeight = androidx.compose.ui.text.font.FontWeight.SemiBold)
}

