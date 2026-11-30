// Ported from Bombocut/Editor/EditorModel.swift (iOS 1.3.2): the editor side of the layer, sound and clip tools.
// Disable / Enable (selectionOff, toggleDisabled), the transition picker for a cut (openTransitionForSelection,
// openTransition, openTransitionEdge, setCutTransition, the length, applyCutToAll), copyClipAsOverlay,
// extractClipAudio (Sound from video), Slip for clips, video layers and sounds (startSlip, slipDrag, finishSlip),
// sound speed / fades / beats, and a layer's animation, blend, opacity, speed and volume. The math is in
// model/LayerEdits.kt (unit tested).
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.disablingStack
import cz.krechler.bombocut.model.stackOff

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.AnimPair
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.Defaults
import cz.krechler.bombocut.model.LayerEdits
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.placeNewOverlay
import java.util.UUID

/** What's being slipped: its id, the in point when the current drag began, and what kind of thing it is. */
data class SlipState(val id: UUID, val dragFrom: Double, val kind: Kind, val atLimit: Boolean = false) {
    enum class Kind { clip, audio, layer }
}

/** Editor state of these tools (iOS keeps it on EditorModel; here beside it, so EditorModel.kt stays as it is). */
class LayerUi {
    /** The cut being edited in the Transition panel (between clip k and k + 1), or null: the clip's own way in / out. */
    var transitionCut by mutableStateOf<Int?>(null)
    /** The Transition panel shows the picked clip's start (true) or its end. */
    var transitionAtStart by mutableStateOf(true)
    var slip by mutableStateOf<SlipState?>(null)
    /** A short message under the toolbar (Sound from video couldn't, ...), gone on the next tool. */
    var note by mutableStateOf<String?>(null)
    var extracting by mutableStateOf(false)
}

private val layerUis = java.util.WeakHashMap<EditorModel, LayerUi>()
val EditorModel.layerUi: LayerUi get() = synchronized(layerUis) { layerUis.getOrPut(this) { LayerUi() } }

// MARK: Disable / Enable

/** Whether what's picked is disabled (a layer, a sound, a Stack, a clip); null: nothing that can be. */
val EditorModel.selectionOff: Boolean? get() {
    selectedOverlay?.let { return it.isOff }
    selectedAudio?.let { return it.isOff }
    selectedStackID?.let { return project.stackOff(it) }
    selectedIndex?.let { return project.clips[it].isOff }
    return null
}

/** Disable / Enable: it keeps its place on the timeline (nothing moves) but shows nothing and plays nothing. One undo step. */
fun EditorModel.toggleDisabled() {
    val now = selectionOff ?: return
    val v: Boolean? = if (now) null else true
    val o = selectedOverlayID; val a = selectedAudioID; val c = selectedClipID
    when {
        selectedOverlay != null -> mutate { p -> p.copy(overlays = p.overlays.map { if (it.id == o) it.copy(disabled = v) else it }) }
        selectedAudio != null -> mutate { p -> p.copy(audio = p.audio.map { if (it.id == a) it.copy(disabled = v) else it }) }
        // a Stack: all its clips
        selectedStackID != null -> selectedStackID?.let { sid -> mutate { p -> p.disablingStack(sid, !now) } }
        selectedIndex != null -> mutate { p -> p.copy(clips = p.clips.map { if (it.id == c) it.copy(disabled = v) else it }) }
    }
}

// MARK: Transitions between clips

/**
 * The Transition tool for the picked clip: the cut after it (or before it, for the last clip); the panel switches
 * between its two cuts. One clip: its own way in / out.
 */
fun EditorModel.openTransitionForSelection(scrub: (Double) -> Unit) {
    val i = selectedIndex
    val n = project.clips.size
    if (i != null && n > 1) {
        openTransition(if (i + 1 < n) i else i - 1, scrub)
    } else {
        layerUi.transitionCut = null
        layerUi.transitionAtStart = true
    }
}

/** The cut between clip k and k + 1 (tapped on the timeline): keeps the pick when it's one of the two clips. */
fun EditorModel.openTransition(k: Int, scrub: (Double) -> Unit) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val a = project.clips[k].id; val b = project.clips[k + 1].id
    if (selectedClipID != a && selectedClipID != b) selectClip(b)
    layerUi.transitionCut = k
    layerUi.transitionAtStart = selectedClipID == b
    scrub(LayerEdits.cutMiddle(project, k + 1).coerceIn(0.0, duration))
}

/** The panel's Start / End: with a clip next to it there, the cut between the two; else the clip's own way in / out. */
fun EditorModel.openTransitionEdge(start: Boolean, scrub: (Double) -> Unit) {
    val i = selectedIndex ?: return
    val n = project.clips.size
    if (start && i > 0) { openTransition(i - 1, scrub); return }
    if (!start && i + 1 < n) { openTransition(i, scrub); return }
    layerUi.transitionCut = null
    layerUi.transitionAtStart = start
    val a = project.clipStarts[i]; val b = a + project.clips[i].duration
    scrub(if (start) a else maxOf(a, b - 1.0 / 30))
}

/** The transition at cut k (the clip after comes in over the clip before). */
fun EditorModel.cutTransition(k: Int): cz.krechler.bombocut.model.CutTransition? = if (k < 0) null else project.clips.getOrNull(k + 1)?.cut

fun EditorModel.setCutTransition(kind: MotionAnim, scrub: (Double) -> Unit) {
    val k = layerUi.transitionCut ?: return
    if (k + 1 >= project.clips.size) return
    val old = project.clips[k + 1].cut
    val n = LayerEdits.cutWithKind(old, kind, Defaults.transitionLength,
                                   cz.krechler.bombocut.model.CutMotionMemory.snap, cz.krechler.bombocut.model.CutMotionMemory.shutter)
    if (n == old || (n != null && old != null && old.style == null && n.copy(snap = old.snap, shutter = old.shutter) == old)) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = n) }) }
    if (n != null) scrub(LayerEdits.cutMiddle(project, k + 1).coerceIn(0.0, duration))
}

/** The length slider let go: one undo step, captions and layers move along with the clips. */
fun EditorModel.setCutDuration(d: Double, scrub: (Double) -> Unit) {
    val k = layerUi.transitionCut ?: return
    val c = project.clips.getOrNull(k + 1)?.cut ?: return
    if (kotlin.math.abs(c.duration - d) < 1e-6 && c.handles == true) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = c.copy(duration = d, handles = true)) }) }
    scrub(LayerEdits.cutMiddle(project, k + 1).coerceIn(0.0, duration))
}

fun EditorModel.applyCutToAll() {
    val k = layerUi.transitionCut ?: return
    if (cutTransition(k) == null || project.clips.size <= 2) return
    mutate { p -> LayerEdits.cutToAll(p, k) }
}

/** The clip's own way in (from black) or out (to black), when no clip is next to it there. */
fun EditorModel.setClipAnim(a: AnimPair) {
    val i = selectedIndex ?: return
    if (project.clips[i].anim == a) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(anim = a) }) }
}

// MARK: Copy as overlay, Sound from video

/** The picked clip as a video layer right above it (same file and part, not a render), picked. */
fun EditorModel.copyClipAsOverlay() {
    val i = selectedIndex ?: return
    val o = LayerEdits.overlayFromClip(project.clips[i], project.clipStarts[i], project.canvas.aspect) ?: return
    mutate { p -> val (q, n) = p.placeNewOverlay(o); q.copy(overlays = q.overlays + n) }
    selectOverlay(o.id)
}

/**
 * The picked clip's sound as its own sound item where the clip plays (the clip goes quiet), picked. The sound reads
 * the video file itself. Not for a clip with a speed curve yet (iOS writes the retimed sound to a new file).
 */
suspend fun EditorModel.extractClipAudio(): Boolean {
    val i = selectedIndex ?: return false
    val c = project.clips[i]
    layerUi.note = null
    if (c.hasCurve) { layerUi.note = loc("Sound from video doesn't work on clips with a speed curve yet."); return false }
    layerUi.extracting = true
    val heard = try {
        kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) {
            SoundImport.length(cz.krechler.bombocut.model.Paths.mediaFile(c.mediaFile)) != null
        }
    } finally { layerUi.extracting = false }
    if (!heard) { layerUi.note = loc("This video has no sound."); return false }
    // the clip may have moved while the file was read
    val k = project.clips.indexOfFirst { it.id == c.id }.takeIf { it >= 0 } ?: return false
    val a = LayerEdits.soundFromClip(project.clips[k], project.clipStarts[k], loc("Clip sound")) ?: return false
    mutate { p -> LayerEdits.withClipSound(p, c.id, a) }
    selectAudio(a.id)
    return true
}

// MARK: Slip

val EditorModel.canSlip: Boolean get() {
    selectedAudio?.let { return LayerEdits.canSlip(it) }
    selectedOverlay?.let { return LayerEdits.canSlip(it) }
    val i = selectedIndex ?: return false
    return LayerEdits.canSlip(project.clips[i])
}

/** Slip starts: the toolbar shows ✕ / ✓ and a drag on the timeline slides the footage under the block. */
fun EditorModel.startSlip() {
    if (!canSlip || layerUi.slip != null) return
    val st = selectedAudio?.let { SlipState(it.id, it.inPoint, SlipState.Kind.audio) }
        ?: selectedOverlay?.let { o -> (o.kind as? OverlayKind.Video)?.let { SlipState(o.id, it.inPoint, SlipState.Kind.layer) } }
        ?: selectedIndex?.let { project.clips[it] }?.let { SlipState(it.id, it.inPoint, SlipState.Kind.clip) }
        ?: return
    laneDragBegan()
    layerUi.slip = st
}

/** The finger moved `dt` timeline seconds since this drag began; `done`: lifted (the next drag goes on from here). */
fun EditorModel.slipDrag(dt: Double, done: Boolean) {
    val st = layerUi.slip ?: return
    var limit = false
    var newIn = st.dragFrom
    laneDragChanged { s ->
        when (st.kind) {
            SlipState.Kind.clip -> {
                val c0 = s.clips.firstOrNull { it.id == st.id } ?: return@laneDragChanged s
                val (c, lim) = LayerEdits.slipClip(c0, st.dragFrom, dt)
                limit = lim; newIn = c.inPoint
                s.copy(clips = s.clips.map { if (it.id == st.id) c else it })
            }
            SlipState.Kind.audio -> {
                val a0 = s.audio.firstOrNull { it.id == st.id } ?: return@laneDragChanged s
                val (a, lim) = LayerEdits.slipAudio(a0, st.dragFrom, dt)
                limit = lim; newIn = a.inPoint
                s.copy(audio = s.audio.map { if (it.id == st.id) a else it })
            }
            SlipState.Kind.layer -> {
                val o0 = s.overlays.firstOrNull { it.id == st.id } ?: return@laneDragChanged s
                val (o, lim) = LayerEdits.slipLayer(o0, st.dragFrom, dt)
                limit = lim; newIn = (o.kind as? OverlayKind.Video)?.inPoint ?: st.dragFrom
                s.copy(overlays = s.overlays.map { if (it.id == st.id) o else it })
            }
        }
    }
    layerUi.slip = st.copy(atLimit = limit, dragFrom = if (done) newIn else st.dragFrom)
}

/** ✓ keeps the new part (captions and layers on a slipped clip follow its footage, one undo step), ✕ puts it back. */
fun EditorModel.finishSlip(apply: Boolean) {
    if (layerUi.slip == null) return
    layerUi.slip = null
    val result = project
    // back to how it was when Slip started, then the result as one ordinary edit (so the footage-following runs)
    laneDragChanged { it }
    laneDragEnded()
    if (apply && result != project) mutate { result }
}

// MARK: Sounds

fun EditorModel.setAudioSpeed(v: Double) {
    val a = selectedAudio ?: return
    val n = LayerEdits.withSpeed(a, v, duration)
    if (n != a) changeAudio(a.id) { n }
}

/** The picked sound's fade seconds on every sound (iOS Apply to: All sounds). */
fun EditorModel.fadesToAllSounds() {
    val a = selectedAudio ?: return
    mutate { p -> LayerEdits.fadesToAll(p, a.id) }
}

/** The Beats panel: marks on (found if needed, see BeatsSheet) or off for the picked sound. */
fun EditorModel.setBeats(on: Boolean) {
    val a = selectedAudio ?: return
    if ((a.beatsOn == true) == on) return
    changeAudio(a.id) { it.copy(beatsOn = if (on) true else null) }
}

/** Which beats the picked sound marks (1/1 to 1/16); picking one turns Beats on. */
fun EditorModel.setBeatNote(note: Int) {
    val a = selectedAudio ?: return
    changeAudio(a.id) { it.copy(beatNote = if (note == 4) null else note, beatsOn = true) }
}

// MARK: Layers (OverlaySheet: Animation, Blend, Speed; VolumeSheet for a video layer)

fun EditorModel.setOverlayAnim(a: AnimPair) {
    val o = selectedOverlay ?: return
    changeOverlay(o.id) { it.copy(anim = a) }
}

fun EditorModel.setOverlayBlend(b: BlendMode) {
    val o = selectedOverlay ?: return
    changeOverlay(o.id) { it.copy(blend = b) }
}

/** Opacity at the playhead: the fixed value, the keyframe there, or a new keyframe (like iOS editOverlayOpacity). */
fun EditorModel.setOverlayOpacity(v: Double) {
    val o = selectedOverlay ?: return
    val t = currentTime
    changeOverlay(o.id) { it.changePose(t) { tr, _ -> tr to v.coerceIn(0.0, 1.0) } }
}

fun EditorModel.setOverlaySpeed(v: Double) {
    val o = selectedOverlay ?: return
    if (o.kind !is OverlayKind.Video) return
    val n = LayerEdits.withSpeed(o, v, duration)
    if (n != o) changeOverlay(o.id) { n }
}

fun EditorModel.setOverlayVolume(v: Double) {
    val o = selectedOverlay ?: return
    changeOverlay(o.id) { it.copy(volume = v.coerceIn(0.0, 1.0)) }
}
