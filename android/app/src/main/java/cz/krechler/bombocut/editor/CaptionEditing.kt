// Ported from Bombocut/Editor/EditorModel.swift (iOS 1.3.2), the caption tools: Split and Merge by the playhead,
// Disable one line, Reset placement, delete one line or the whole track, a line tapped / moved / trimmed in its
// lane (it snaps), Captions for one clip (openClipCaptions), the panel's live edits (one undo step per drag).
package cz.krechler.bombocut.editor

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.model.CaptionCue
import cz.krechler.bombocut.model.Captions
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.captionTrack
import cz.krechler.bombocut.model.clipRange
import cz.krechler.bombocut.model.cueTimed
import cz.krechler.bombocut.model.hasLines
import cz.krechler.bombocut.model.mergeCue
import cz.krechler.bombocut.model.moved
import cz.krechler.bombocut.model.next
import cz.krechler.bombocut.model.placementReset
import cz.krechler.bombocut.model.previous
import cz.krechler.bombocut.model.splitCue
import cz.krechler.bombocut.model.withCueOff
import java.util.UUID

/** iOS EditorModel's caption @Published values that the toolbar and the captions panel share. */
class CaptionUi {
    /** Merge was tapped on this line: its neighbours light up, reaching or tapping one merges. null: not picking. */
    var mergePick by mutableStateOf<UUID?>(null)
    /** Tab the captions panel opens on (0 text, 1 style, 4 presets; iOS numbers, 3 Translate is not on Android). */
    var tab by mutableStateOf<Int?>(null)
    /** The caption line the panel should scroll to and edit. */
    var focus by mutableStateOf<UUID?>(null)
    /** The panel shows its generate page even though there are captions ("Regenerate"). */
    var generator by mutableStateOf(false)
    /** The generate page makes a new captions track instead of replacing the active one. */
    var newTrack by mutableStateOf(false)
    /** Opened from one clip: the generate page listens to it only (iOS captionScope / captionClips). */
    var scope by mutableStateOf<UUID?>(null)

    fun closeClipCaptions() { scope = null }
}

/** One undo step: track k replaced (nothing when it is the same). */
fun EditorModel.setCaptions(k: Int, caps: Captions) {
    val now = project.captionTracks.getOrNull(k) ?: return
    if (now == caps) return
    mutate { p -> p.copy(captionTracks = p.captionTracks.toMutableList().also { if (k < it.size) it[k] = caps }) }
}

/** A live edit (a slider, typing): the track as it was when the edit began, changed; one undo step at the end. */
fun EditorModel.editCaptionsLive(k: Int, change: (Captions) -> Captions) {
    laneDragBegan()
    laneDragChanged { p ->
        val caps = p.captionTracks.getOrNull(k) ?: return@laneDragChanged p
        p.copy(captionTracks = p.captionTracks.toMutableList().also { it[k] = change(caps) })
    }
}

/** The track the caption tools work on: the picked line's, else the active one. */
val EditorModel.captionTrackIndex: Int
    get() = selectedCue?.first?.takeIf { it in project.captionTracks.indices } ?: project.activeCaption

/** The line picked in the timeline, when it is still there. */
val EditorModel.tappedCaption: CaptionCue? get() = selectedCueLine

/** The line the caption tools work on: the one under the playhead on the picked track, else the one tapped. */
val EditorModel.cueForTools: CaptionCue?
    get() {
        val (k, _) = selectedCue ?: return null
        val caps = project.captionTracks.getOrNull(k) ?: return null
        return caps.cue(currentTime) ?: tappedCaption
    }

val EditorModel.canSplitCaption: Boolean get() = (cueForTools?.words?.size ?: 0) >= 2
val EditorModel.canMergeCaption: Boolean
    get() {
        val c = cueForTools ?: return false
        val caps = project.captionTracks.getOrNull(captionTrackIndex) ?: return false
        return caps.next(c.id) != null || caps.previous(c.id) != null
    }

/** While picking: the lines the picked one can merge with (before and after it). */
val EditorModel.mergeNeighbours: List<UUID>
    get() {
        val id = captionUi.mergePick ?: return emptyList()
        val caps = project.captionTracks.getOrNull(captionTrackIndex) ?: return emptyList()
        return listOfNotNull(caps.previous(id)?.id, caps.next(id)?.id)
    }

/**
 * Split: the line under the playhead is cut in two in the gap between the words nearest the playhead.
 * One undo step; the part under the playhead stays picked.
 */
fun EditorModel.splitCaption(): Boolean {
    val k = captionTrackIndex
    val cue = cueForTools ?: return false
    val caps = project.captionTracks.getOrNull(k) ?: return false
    val (n, keep) = caps.splitCue(cue.id, currentTime) ?: return false
    captionUi.mergePick = null
    setCaptions(k, n)
    selectCue(k, keep)
    return true
}

/** Merge: the line's neighbours light up and you pick which one it joins (tap Merge again to stop). */
fun EditorModel.mergeCaption() {
    if (captionUi.mergePick != null) { captionUi.mergePick = null; return }
    val cue = cueForTools ?: return
    if (!canMergeCaption) return
    selectCue(captionTrackIndex, cue.id)
    captionUi.mergePick = cue.id
}

/**
 * The playhead moved while a caption line is picked. Merging: reaching one of the two lines it can join merges
 * with that one (like tapping it).
 */
fun EditorModel.captionPlayheadMoved(old: Double, t: Double) {
    if (captionUi.mergePick == null) return
    val caps = project.captionTracks.getOrNull(captionTrackIndex) ?: return
    for (id in mergeNeighbours) {
        val c = caps.cues.firstOrNull { it.id == id } ?: continue
        val inNow = t >= c.start && t < c.end
        val inBefore = old >= c.start && old < c.end
        if (inNow && !inBefore) { finishMerge(id); return }
    }
}

/** The neighbour was picked: the two lines become one (one undo step). */
fun EditorModel.finishMerge(other: UUID) {
    val id = captionUi.mergePick ?: return
    captionUi.mergePick = null
    val k = captionTrackIndex
    val caps = project.captionTracks.getOrNull(k) ?: return
    val first = if (caps.previous(id)?.id == other) other else id
    val n = caps.mergeCue(first) ?: return
    setCaptions(k, n)
    selectCue(k, first)
}

/**
 * Tap on a line in a captions lane (iOS tapCaption): another track becomes the one the tools work on, the playhead
 * goes to the line and it is picked; tapped again: let go. While merging, a neighbour joins the picked line.
 */
fun EditorModel.tapCaption(k: Int, cue: CaptionCue, scrub: (Double) -> Unit) {
    if (captionUi.mergePick != null) {
        if (cue.id in mergeNeighbours) { finishMerge(cue.id); return }
        captionUi.mergePick = null
    }
    if (selectedCue == (k to cue.id)) { selectCue(k, null); return }
    pickCaptionTrack(k)
    scrub(cue.start + 0.01)
    selectCue(k, cue.id)
}

/** How a line looks in its lane: off lines dim, while merging the two neighbours light up and the rest dims. */
fun EditorModel.cueLaneAlpha(k: Int, cue: CaptionCue): Float {
    val base = if (project.activeCaption == k) 0.4f else 0.22f
    val caps = project.captionTracks.getOrNull(k)
    if (cue.disabled == true || caps?.isOff == true) return 0.1f
    if (captionUi.mergePick != null && selectedCue != null && k == captionTrackIndex) return if (cue.id in mergeNeighbours) 0.85f else 0.15f
    return base
}

/** Whether the picked line is off (iOS selectionOff for a caption line). */
val EditorModel.captionLineOff: Boolean? get() = tappedCaption?.let { it.disabled == true }

/** Disable / Enable one line: it keeps its place on the timeline but isn't drawn. One undo step. */
fun EditorModel.toggleCaptionLine() {
    val (k, id) = selectedCue ?: return
    val caps = project.captionTracks.getOrNull(k) ?: return
    val off = caps.cues.firstOrNull { it.id == id }?.disabled == true
    setCaptions(k, caps.withCueOff(id, !off))
}

val EditorModel.captionsMoved: Boolean get() = project.captionTracks.getOrNull(captionTrackIndex)?.moved == true

/** Captions back to the middle, straight. */
fun EditorModel.resetCaptionPlacement() {
    val k = captionTrackIndex
    val caps = project.captionTracks.getOrNull(k) ?: return
    setCaptions(k, caps.placementReset())
}

/** Only this line goes (it stays gone when the captions are cut again). */
fun EditorModel.deleteTappedCue() {
    val (k, id) = selectedCue ?: return
    deleteCue(k, id)
}

/** The whole captions track goes (iOS setCaptions(nil) on the active track). */
fun EditorModel.deleteCaptionTrack() {
    val k = captionTrackIndex
    if (k !in project.captionTracks.indices) return
    selectCue(k, null)
    captionUi.mergePick = null
    mutate { p -> p.copy(activeCaption = k).withCaptions(null) }
}

/** A caption line moved or trimmed in its lane by `dt` seconds since the drag began; its edges snap. */
fun EditorModel.dragCue(k: Int, id: UUID, mode: LaneDrag, dt: Double, reach: Double = 0.0) = laneDragChanged { p ->
    val caps = p.captionTracks.getOrNull(k) ?: return@laneDragChanged p
    val c = caps.cues.firstOrNull { it.id == id } ?: return@laneDragChanged p
    val (s, e) = when (mode) {
        LaneDrag.move -> {
            val len = c.end - c.start
            var ns = c.start + dt
            val a = snapped(ns, reach, id, p) - ns
            val b = snapped(ns + len, reach, id, p) - (ns + len)
            ns += when { a == 0.0 -> b; b == 0.0 -> a; kotlin.math.abs(a) <= kotlin.math.abs(b) -> a; else -> b }
            ns to ns + len
        }
        LaneDrag.head -> snapped(c.start + dt, reach, id, p) to c.end
        LaneDrag.tail -> c.start to snapped(c.end + dt, reach, id, p)
    }
    p.copy(captionTracks = p.captionTracks.toMutableList().also { it[k] = caps.cueTimed(id, s, e, p.duration) })
}

// MARK: Captions for one clip (iOS openClipCaptions)

/** Captions from a clip's (or Stack's) toolbar: its lines in the captions panel, or the generate page for this clip only. */
fun EditorModel.openClipCaptions(open: (String) -> Unit) {
    // a Stack: the captions of all its clips
    val id = selectedStackID ?: selectedClipID ?: return
    val k = project.captionTrack(id)
    if (k != null) pickCaptionTrack(k)
    // opened from one clip: Regenerate there is for this clip only
    captionUi.scope = id
    // no lines on it yet: the generate page (the track it goes onto is picked there)
    captionUi.newTrack = k == null && project.captionTracks.isEmpty()
    captionUi.generator = k == null
    captionUi.tab = 0
    open("captions")
}

/** Generating for the picked clip replaces lines that are there (the orange note). */
val EditorModel.captionsGenerateReplaces: Boolean
    get() {
        if (captionUi.newTrack) return false
        val caps = project.captions ?: return false
        if (caps.cues.isEmpty()) return false
        val id = captionUi.scope ?: return true
        val r = project.clipRange(id) ?: return true
        return caps.hasLines(listOf(r))
    }

/** The clips the generate page listens to (null: all of them). */
fun Project.scopeClips(scope: UUID?): Set<UUID>? {
    val id = scope ?: return null
    stacks.firstOrNull { it.id == id }?.let { return it.clipIDs.toSet() }
    return if (clips.any { it.id == id }) setOf(id) else null
}
