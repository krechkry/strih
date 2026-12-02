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
    val a = idx.minOrNull() ?: return false
    val b = idx.max()
    if (b == a) return false
    val members = project.clips.subList(a, b + 1).map { it.id }
    val st = ClipStack(clipIDs = members)
    mutate { p ->
        p.copy(stacks = p.stacks.map { it.copy(clipIDs = it.clipIDs.filter { id -> id !in members }) }.filter { it.clipIDs.isNotEmpty() } + st)
            .syncStackSpeeds()
    }
    selectedClipID = null
    selectedStackID = st.id
    return true
}

/** The Stack's clips come back exactly as they were. */
fun EditorModel.unstackSelected() {
    val st = selectedStack ?: return
    mutate { p -> p.copy(stacks = p.stacks.filter { it.id != st.id }).syncStackSpeeds() }
    selectedStackID = null
    selectedClipID = st.clipIDs.firstOrNull()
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
    stackLayersPick = st.id to st.layerIDs.toSet()
}

/** The Stack's layers become exactly `ids` (the ones over its clips, taken out of any other Stack). One undo step. */
fun EditorModel.setStackLayers(stackID: UUID, ids: Set<UUID>) {
    val st = project.stacks.firstOrNull { it.id == stackID } ?: return
    val list = project.overlays.filter { it.id in ids && project.layerFits(it, st) }.map { it.id }
    if (list != st.layerIDs) {
        val set = list.toSet()
        mutate { p -> p.copy(stacks = p.stacks.map { if (it.id == stackID) it.copy(layerIDs = list) else it.copy(layerIDs = it.layerIDs.filter { id -> id !in set }) }) }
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
        val k = (here ?: cz.krechler.bombocut.model.Keyframe(t = s, look = look)).copy(look = look.copy(transform = change(look.transform)))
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
}

@androidx.compose.runtime.Composable
fun StackFiltersSheet(model: EditorModel) {
    val st = model.selectedStack ?: return
    androidx.compose.material3.Text(cz.krechler.bombocut.app.loc("Filters"), color = androidx.compose.ui.graphics.Color.White,
        fontWeight = androidx.compose.ui.text.font.FontWeight.Black)
    androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp),
        verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        val choices = listOf<Pair<String, String?>>("None" to null) + cz.krechler.bombocut.model.FilterLibrary.builtIn.map { it.name to it.id }
        for ((name, id) in choices) {
            val on = st.filter?.id == id
            androidx.compose.material3.Text(cz.krechler.bombocut.app.loc(name), color = if (on) androidx.compose.ui.graphics.Color.Black else androidx.compose.ui.graphics.Color.White,
                fontWeight = androidx.compose.ui.text.font.FontWeight.Bold,
                modifier = androidx.compose.ui.Modifier.background(if (on) cz.krechler.bombocut.app.Theme.accent else cz.krechler.bombocut.app.Theme.panel2,
                        androidx.compose.foundation.shape.RoundedCornerShape(50))
                    .clickable { model.changeStack { it.copy(filter = id?.let { f -> cz.krechler.bombocut.model.LookFilter(f) }) } }
                    .padding(horizontal = 14.dp, vertical = 8.dp))
        }
    }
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
