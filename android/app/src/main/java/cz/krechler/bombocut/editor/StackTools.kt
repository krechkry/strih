// Ported from Bombocut/Editor/StackEdits.swift, StackSpeedSheet.swift, the Stack parts of EditorModel.swift
// (selectStack, toggleStackOpen, startStackPick / stackClips, unstackSelected, deleteSelectedStack,
// resetStackTransform, stackLocal) and EditorView.swift (stackTools, the pick bar). The math is in
// model/StackEdits.kt; the picture in engine/StackLayer.kt; the frames in the timeline in TimelineView.kt.
// Not yet on Android: AutoZoom, Track, Mask, Stabilize, Motion blur, Transition, Freeze, Sound from video and
// Speech on a Stack, moving a Stack with fingers on the preview, its keyframe diamonds in the timeline.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.ClosedCaption
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentCut
import androidx.compose.material.icons.outlined.Delete
import androidx.compose.material.icons.outlined.Layers
import androidx.compose.material.icons.outlined.LayersClear
import androidx.compose.material.icons.outlined.OpenWith
import androidx.compose.material.icons.outlined.PhotoFilter
import androidx.compose.material.icons.outlined.RestartAlt
import androidx.compose.material.icons.outlined.Speed
import androidx.compose.material.icons.outlined.Tune
import androidx.compose.material.icons.outlined.VolumeOff
import androidx.compose.material.icons.automirrored.outlined.VolumeUp
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.LayersClear
import androidx.compose.material.icons.filled.OpenWith
import androidx.compose.material.icons.filled.PhotoFilter
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.VolumeOff
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.deletingStack
import cz.krechler.bombocut.model.duplicatingStack
import cz.krechler.bombocut.model.fittingStack
import cz.krechler.bombocut.model.settingStackSpeed
import cz.krechler.bombocut.model.splittingStack
import cz.krechler.bombocut.model.stackingClips
import cz.krechler.bombocut.model.togglingStackOpen
import cz.krechler.bombocut.model.unstacking
import cz.krechler.bombocut.model.unstackingInner
import cz.krechler.bombocut.model.layersLeftOut
import cz.krechler.bombocut.model.settingStackLayers
import java.util.UUID
import kotlin.math.abs
import kotlin.math.log10
import kotlin.math.pow
import kotlin.math.roundToInt

// MARK: The picked Stack (EditorModel.swift "Stacks (held together, not rendered)")

val EditorModel.selectedStackIndex: Int? get() = selectedStackID?.let { id -> project.stacks.indexOfFirst { it.id == id }.takeIf { it >= 0 } }
val EditorModel.selectedStack: ClipStack? get() = selectedStackIndex?.let { project.stacks[it] }

/** Where the picked Stack plays on the timeline. */
val EditorModel.selectedStackSpan: Pair<Double, Double>? get() = selectedStack?.let { project.stackTime(it) }

/** Stack time under the playhead for Stack k (seconds from its start, clamped to it). */
fun EditorModel.stackLocal(k: Int): Double {
    val t = project.stackTime(project.stacks[k]) ?: return 0.0
    return (currentTime - t.first).coerceIn(0.0, t.second - t.first)
}

val EditorModel.playheadInSelectedStack: Boolean
    get() {
        val (a, b) = selectedStackSpan ?: return false
        return currentTime >= a - 0.001 && currentTime <= b + 0.001
    }

/** iOS selectStack: picks the Stack (null: lets go) and puts the playhead on it when it is elsewhere. */
fun EditorModel.selectStack(id: UUID?, scrub: (Double) -> Unit = { currentTime = it }) {
    selectedStackID = id
    val (a, b) = selectedStackSpan ?: return
    if (id != null && (currentTime < a || currentTime >= b)) scrub(a + 0.01)
}

/** Open: the clips inside can be edited one by one (the Stack keeps its layer). Closed: it acts as one clip. Saved, no undo step. */
fun EditorModel.toggleStackOpen(id: UUID, scrub: (Double) -> Unit = { currentTime = it }) {
    val st = project.stacks.firstOrNull { it.id == id } ?: return
    val open = !st.open
    saveOnly { it.togglingStackOpen(id) }
    if (open) {
        selectedStackID = null
    } else {
        if (selectedClipID != null && selectedClipID in st.clipIDs) selectedClipID = null
        selectStack(id, scrub)
    }
}

/** A clip tapped in the timeline: picking clips for a Stack, a closed Stack picked as one, else the clip (iOS tapClip). */
fun EditorModel.tapTimelineClip(id: UUID, scrub: (Double) -> Unit) {
    if (stackLayersOf != null) return
    stackPick?.let { picked -> stackPick = if (id in picked) picked - id else picked + id; return }
    val st = project.stack(id)
    if (st != null && !st.open) {
        selectStack(if (selectedStackID == st.id) null else st.id, scrub)
        return
    }
    selectClip(if (selectedClipID == id) null else id)
}

/** The note a layer that can't join gets (iOS showNote). */
const val layerCantJoin = "Only a layer over the Stack's clips can join it."

/**
 * A layer tapped in the timeline while picking: for a new Stack (any layer), or for the picked Stack's layers
 * (only one over its clips; another gets the note). Returns false when nothing is being picked.
 */
fun EditorModel.tapPickLayer(id: UUID): Boolean {
    stackLayersOf?.let { sid ->
        val picked = stackPick ?: emptySet()
        if (id in picked) { stackPick = picked - id; return true }
        val st = project.stacks.firstOrNull { it.id == sid } ?: return true
        val o = project.overlays.firstOrNull { it.id == id } ?: return true
        if (!project.layerFits(o, st)) { layerUi.note = loc(layerCantJoin); return true }
        stackPick = picked + id
        return true
    }
    val picked = stackPick ?: return false
    stackPick = if (id in picked) picked - id else picked + id
    return true
}

/** iOS startStackLayersPick: the Layers tool, pick the texts, pictures and videos over the Stack's clips that belong to it. */
fun EditorModel.startStackLayersPick() {
    val st = selectedStack ?: return
    stackLayersOf = st.id
    stackPick = st.layerIDs.toSet()
}

/** The pick bar's Stack / Apply is on (iOS pickIsEnough): two clips, or one clip and a layer; any choice of layers. */
val EditorModel.stackPickEnough: Boolean
    get() {
        if (stackLayersOf != null) return true
        val picked = stackPick ?: return false
        val clips = project.clips.count { it.id in picked }
        return clips >= 2 || (clips == 1 && project.overlays.any { it.id in picked })
    }

// MARK: Making and ending Stacks

/** iOS startStackPick: the clips to put together are tapped in the timeline. */
fun EditorModel.startStackPick() {
    selectedClipID = null
    selectedStackID = null
    stackPick = emptySet()
}

/** The pick bar's All. */
fun EditorModel.stackPickAll() {
    val sid = stackLayersOf
    if (sid != null) {
        // every layer over the Stack
        val st = project.stacks.firstOrNull { it.id == sid } ?: return
        stackPick = project.overlays.filter { project.layerFits(it, st) }.map { it.id }.toSet()
        return
    }
    stackPick = (project.clips.map { it.id } + project.overlays.map { it.id }).toSet()
}

/** The pick bar's Cancel (false) or Stack (true): the picked clips and any between them become a Stack. */
fun EditorModel.finishStackPick(apply: Boolean, scrub: (Double) -> Unit) {
    val picked = stackPick ?: return
    val sid = stackLayersOf
    stackPick = null
    stackLayersOf = null
    if (sid != null) {
        // the Stack's layers become exactly the picked ones
        if (apply && project.settingStackLayers(sid, picked) != project) mutate { it.settingStackLayers(sid, picked) }
        selectStack(sid, scrub)
        return
    }
    if (!apply) return
    val made = project.stackingClips(picked)?.second
    if (made == null) { layerUi.note = loc(layerCantJoin); return }
    val left = project.layersLeftOut(picked)
    mutate { p -> p.stackingClips(picked)?.first ?: p }
    selectStack(made, scrub)
    if (left > 0) layerUi.note = loc(layerCantJoin)
}

/** iOS unstackSelected: the Stack's clips come back exactly as they were (or an old clip with clips inside it). */
fun EditorModel.unstackSelected() {
    val st = selectedStack
    if (st != null) {
        mutate { it.unstacking(st.id) }
        selectedStackID = null
        st.clipIDs.firstOrNull()?.let { selectedClipID = it }
        return
    }
    val id = selectedClipID ?: return
    val n = project.unstackingInner(id) ?: return
    val first = project.clips.first { it.id == id }.stack!!.first().id
    mutate { n }
    selectedClipID = first
}

fun EditorModel.deleteSelectedStack() {
    val st = selectedStack ?: return
    val first = project.clips.indexOfFirst { it.id in st.clipIDs }.coerceAtLeast(0)
    mutate { it.deletingStack(st.id) }
    selectedStackID = null
    val cut = if (first < project.clips.size) project.clipStarts[first] else duration
    currentTime = cut.coerceIn(0.0, duration)
}

fun EditorModel.duplicateStack(scrub: (Double) -> Unit = { currentTime = it }) {
    val st = selectedStack ?: return
    var made: UUID? = null
    mutate { p -> p.duplicatingStack(st.id)?.let { (n, id) -> made = id; n } ?: p }
    made?.let { selectStack(it, scrub) }
}

/** iOS splitStack: two Stacks at the playhead, the second one picked. */
fun EditorModel.splitStack(scrub: (Double) -> Unit = { currentTime = it }): Boolean {
    val st = selectedStack ?: return false
    val now = currentTime
    val (n, second) = project.splittingStack(st.id, now) { c, src -> EditorModel.clipHalves(c, src) } ?: return false
    mutate { n }
    selectStack(second, scrub)
    return true
}

fun EditorModel.setStackSpeed(v: Double) {
    val st = selectedStack ?: return
    if (abs(st.speed - v.coerceIn(0.05, 15.0)) <= 1e-6) return
    mutate { it.settingStackSpeed(st.id, v) }
}

fun EditorModel.fitStack(fill: Boolean) {
    val st = selectedStack ?: return
    mutate { it.fittingStack(st.id, fill) }
}

/** A change to the picked Stack as one undo step. */
fun EditorModel.changeSelectedStack(change: (ClipStack) -> ClipStack) {
    val k = selectedStackIndex ?: return
    val n = change(project.stacks[k])
    if (n == project.stacks[k]) return
    mutate { p -> p.copy(stacks = p.stacks.toMutableList().also { it[k] = n }) }
}

/** The Stack's placement at the playhead (its keyframes). */
fun EditorModel.stackTransformNow(k: Int): ClipTransform = project.stacks[k].look(stackLocal(k)).transform

fun EditorModel.resetStackTransform() {
    val k = selectedStackIndex ?: return
    val here = stackLocal(k)
    changeSelectedStack { it.applyLook(here) { l -> l.copy(transform = ClipTransform()) } }
}

// MARK: The toolbar (EditorView.swift stackTools)

/** A picked Stack: what goes on top of all its clips, and the Stack itself (iOS order, without the tools Android lacks). */
@Composable
fun StackTools(model: EditorModel, act: ToolActions, st: ClipStack) {
    ToolButton(Icons.Outlined.Layers, "Open stack") { model.toggleStackOpen(st.id, act.scrub) }
    ToolButton(Icons.Outlined.ContentCut, "Split") { act.pause(); model.splitStack(act.scrub) }
    ToolButton(Icons.Outlined.Layers, "Layers", if (st.layerIDs.isEmpty()) Color.White else Theme.accent) { act.open(""); model.startStackLayersPick() }
    ToolButton(Icons.Outlined.Tune, "Adjust") { act.pause(); model.playheadIntoSelected(act.scrub); act.open("adjust") }
    ToolButton(Icons.Outlined.PhotoFilter, "Filters") { act.pause(); act.open("filters") }
    ToolButton(Icons.Outlined.Speed, "Speed") { act.pause(); act.open("stackSpeed") }
    ToolButton(Icons.Outlined.OpenWith, "Transform") { act.pause(); model.playheadIntoSelected(act.scrub); act.open("transform") }
    ToolButton(Icons.Outlined.ClosedCaption, "Captions") { act.pause(); model.openClipCaptions(act.open) }
    FillTool(model, act)
    val k = model.selectedStackIndex
    if (k != null && !model.stackTransformNow(k).isIdentity) ToolButton(Icons.Outlined.RestartAlt, "Reset") { act.pause(); model.resetStackTransform() }
    ToolButton(Icons.Outlined.ContentCopy, "Duplicate") { model.duplicateStack(act.scrub) }
    ToolButton(if (st.volume < 0.01) Icons.Outlined.VolumeOff else Icons.AutoMirrored.Outlined.VolumeUp, "Volume") { act.open("volume") }
    ToolButton(Icons.Outlined.LayersClear, "Unstack") { model.unstackSelected() }
    DisableButton(model)
    ToolButton(Icons.Outlined.Delete, "Delete", Red) { model.deleteSelectedStack() }
}

/** Picking clips for a new Stack (iOS pickBar): Cancel, what to do, All, Stack (n). */
@Composable
fun StackPickBar(model: EditorModel, scrub: (Double) -> Unit) {
    val picked = model.stackPick ?: return
    Row(Modifier.fillMaxWidth().height(72.dp).padding(horizontal = 10.dp), verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Pill("Cancel", Theme.panel2, Color.White.copy(alpha = 0.8f)) { model.finishStackPick(false, scrub) }
        val layers = model.stackLayersOf != null
        Column(Modifier.weight(1f)) {
            Text(loc(if (layers) "Stack layers" else "Stack settings"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 14.sp, maxLines = 1)
            Text(loc(if (layers) "Tap the layers that belong to the Stack" else "Tap the clips to put together"),
                 color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp, maxLines = 1)
        }
        Pill("All", Theme.panel2, Color.White) { model.stackPickAll() }
        val ok = model.stackPickEnough
        Pill(locf(if (layers) "Apply (%lld)" else "Stack (%lld)", picked.size), Theme.accent.copy(alpha = if (ok) 1f else 0.4f), Color.Black, translate = false) {
            if (ok) model.finishStackPick(true, scrub)
        }
    }
}

@Composable
private fun Pill(title: String, fill: Color, ink: Color, translate: Boolean = true, onClick: () -> Unit) {
    Box(Modifier.heightIn(min = 40.dp).background(fill, RoundedCornerShape(20.dp)).clickable(onClick = onClick).padding(horizontal = 14.dp, vertical = 10.dp),
        contentAlignment = Alignment.Center) {
        Text(if (translate) loc(title) else title, color = ink, fontWeight = FontWeight.Bold, fontSize = 14.sp, maxLines = 1)
    }
}

// MARK: Speed of a whole Stack (StackSpeedSheet.swift)

private val stackTicks = listOf(0.1, 0.25, 0.5, 1.0, 1.5, 2.0, 4.0, 10.0)
private val stackLo = log10(0.05)
private val stackHi = log10(15.0)

/** One speed on top of each of its clips' own speeds (their curves keep their shape). Commits when the finger lifts. */
@Composable
fun StackSpeedSheet(model: EditorModel) {
    val st = model.selectedStack ?: return
    var speed by remember(st.id) { mutableStateOf<Double?>(null) }
    val v = speed ?: st.speed
    val length = model.project.stackTime(st)?.let { it.second - it.first } ?: 0.0
    Row(verticalAlignment = Alignment.Bottom) {
        Text(Fmt.speed(v), color = Color.White, fontWeight = FontWeight.Black, fontSize = 44.sp)
        Spacer(Modifier.weight(1f))
        Text(Fmt.duration(length * st.speed) + "  →  ", color = Theme.muted, fontWeight = FontWeight.SemiBold)
        Text(Fmt.duration(length * st.speed / maxOf(v, 0.01)), color = Color.White, fontWeight = FontWeight.SemiBold)
    }
    BSlider(log10(maxOf(v, 0.05)), stackLo..stackHi, { x ->
        var s = 10.0.pow(x)
        for (t in stackTicks) if (abs(log10(t) - x) < 0.025) s = t
        speed = if (s >= 10) s.roundToInt().toDouble() else (s * 100).roundToInt() / 100.0
    }, { speed?.let { model.setStackSpeed(it) }; speed = null })
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        for (t in listOf(0.25, 0.5, 1.0, 2.0, 4.0)) {
            val on = abs(v - t) < 0.001
            Box(Modifier.weight(1f).heightIn(min = 36.dp).background(if (on) Theme.accent else Theme.panel2, RoundedCornerShape(18.dp))
                .clickable { speed = null; model.setStackSpeed(t) }, contentAlignment = Alignment.Center) {
                Text(Fmt.speed(t), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold, maxLines = 1)
            }
        }
    }
    Text(loc("Goes on top of each clip's own speed (their speed curves keep their shape). Keyframes stay on the same moments."),
         color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp, modifier = Modifier.fillMaxWidth())
}

/**
 * Hold-and-drag of a whole closed Stack (iOS moveClips): its clips move `dt` timeline seconds as one block and land
 * between the other clips, before or after another closed Stack, never between its clips.
 */
fun EditorModel.moveStackBlock(id: UUID, dt: Double) {
    val st = project.stacks.firstOrNull { it.id == id } ?: return
    val span = project.stackTime(st) ?: return
    val ids = st.clipIDs.toSet()
    val mid = (span.first + span.second) / 2 + dt
    val starts = project.clipStarts
    // the clips that stay put, grouped: each closed Stack is one unit
    val units = mutableListOf<MutableList<Int>>()
    var last: UUID? = null
    for (k in project.clips.indices) {
        val c = project.clips[k]
        if (c.id in ids) continue
        val locked = project.stack(c.id)?.takeIf { !it.open }?.id
        if (locked != null && locked == last && units.isNotEmpty()) units.last().add(k) else units.add(mutableListOf(k))
        last = locked
    }
    val before = units.count { u ->
        val a = starts[u.first()]; val b = starts[u.last()] + project.clips[u.last()].duration
        (a + b) / 2 < mid
    }
    val to = units.take(before).sumOf { it.size }
    val from = project.clips.indexOfFirst { it.id in ids }
    if (to == from) return
    mutate { p ->
        val block = p.clips.filter { it.id in ids }
        val rest = p.clips.filter { it.id !in ids }.toMutableList()
        rest.addAll(to.coerceIn(0, rest.size), block)
        p.copy(clips = rest)
    }
    selectStack(id)
}
