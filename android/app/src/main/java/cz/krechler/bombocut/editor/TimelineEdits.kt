// What a finger does on the timeline (iOS EditorModel: snapping, lanes, trim, roll, precise trim, reorder): the rules,
// no drawing. The state is in EditorModel, the gestures in TimelineView and the files beside it.
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.engine.timelineBeats
import cz.krechler.bombocut.model.isCut
import cz.krechler.bombocut.model.holdsVideo
import cz.krechler.bombocut.model.GAP_MIN
import cz.krechler.bombocut.model.GAP_LENGTH
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.GifLoop
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.TimelineSnap
import cz.krechler.bombocut.model.clipEdgeTimes
import cz.krechler.bombocut.model.followFootage
import cz.krechler.bombocut.model.footageOrigin
import cz.krechler.bombocut.model.gifLoop
import cz.krechler.bombocut.model.moveOverlay
import cz.krechler.bombocut.model.pinStackLayers
import cz.krechler.bombocut.model.stack
import cz.krechler.bombocut.model.timed
import cz.krechler.bombocut.model.trimLengthRange
import cz.krechler.bombocut.model.trimmedTo
import java.util.UUID
import kotlin.math.abs

/** The knocks in the finger (iOS selection / light / medium / rigid haptics, success and warning). */
enum class Tick { select, light, medium, rigid, success, warning }

/** A clip's edge being trimmed: what the readout, the dashed band and the red handle show. */
data class TrimState(val id: UUID, val leading: Boolean, val startDuration: Double, val atLimit: Boolean = false, val snapped: Boolean = false)

/** A cut being rolled: the two clips, where the cut was and how far it went. `leading`: held by the right clip's start. */
data class RollState(val leftID: UUID, val rightID: UUID, val leading: Boolean, val startCut: Double, val left: Clip, val right: Clip,
                     val delta: Double = 0.0, val atLimit: Boolean = false, val snapped: Boolean = false)

/** A frame of a file (source seconds). */
data class EdgeFrame(val file: String, val time: Double)

/**
 * What is at the edge while it moves, for the preview (iOS TrimView): the frame left of the edge and the one right of it
 * (a trim has one of them, a roll both, a slip the first and the last frame). A text or picture layer has no frames:
 * `at` is where on the timeline the preview should be. `delta`: how much longer it got (the roll: how far it went).
 */
data class TrimView(val leading: Boolean, val left: EdgeFrame? = null, val right: EdgeFrame? = null, val roll: Boolean = false,
                    val slip: Boolean = false, val delta: Double = 0.0, val at: Double? = null, val precise: Boolean = false) {
    companion object {
        fun of(c: Clip, leading: Boolean, delta: Double): TrimView =
            if (leading) TrimView(true, right = EdgeFrame(c.mediaFile, c.inPoint), delta = delta)
            else TrimView(false, left = EdgeFrame(c.mediaFile, maxOf(c.inPoint, c.outPoint - 0.04)), delta = delta)

        fun of(o: Overlay, leading: Boolean, delta: Double): TrimView {
            val at = if (leading) o.start else maxOf(o.start, o.end - 1 / TimelineSnap.fps)
            val v = o.kind as? OverlayKind.Video ?: return TrimView(leading, delta = delta, at = at)
            val f = EdgeFrame(v.file, o.sourceTime(at))
            return if (leading) TrimView(true, right = f, delta = delta, at = at) else TrimView(false, left = f, delta = delta, at = at)
        }
    }
}

/** The popup where a clip's or layer's length is typed (iOS PreciseTrimState). */
data class PreciseTrimState(val id: UUID, val leading: Boolean, val layer: Boolean, val startLength: Double, val length: Double,
                            val minLength: Double, val maxLength: Double)

// MARK: Snapping

/** What snaps to the beat: the project's own BPM grid when it's on (it wins over the beats found in music), otherwise
 *  the beats of every sound with Beats on (a sound being moved doesn't snap to its own). */
fun Project.beatTimes(excluding: UUID? = null): List<Double> {
    val g = tempo
    if (g != null && g.on) {
        val end = maxOf(duration, overlays.maxOfOrNull { it.end } ?: 0.0, audio.maxOfOrNull { it.end } ?: 0.0)
        return g.times(0.0, end + g.beat * maxOf(1, g.beatsPerBar))
    }
    return audio.filter { it.id != excluding }.flatMap { it.timelineBeats }
}

/**
 * Edges a block can snap to: the playhead, the start and end, every clip's edges, and the edges of every other block:
 * texts, pictures, videos, sounds and caption lines all snap to each other. Clip edges are marked (they pull harder),
 * and the playhead resting on the first frame after a cut stands for the cut itself.
 */
fun EditorModel.snapTargets(excluding: UUID?, from: Project = project): List<TimelineSnap.Target> {
    val edges = from.clipEdgeTimes
    val head = TimelineSnap.playhead(currentTime, edges)
    val out = ArrayList<TimelineSnap.Target>()
    out += TimelineSnap.Target(head, clip = head != currentTime, at = currentTime)
    out += TimelineSnap.Target(0.0, true)
    out += TimelineSnap.Target(from.duration, true)
    edges.mapTo(out) { TimelineSnap.Target(it, true) }
    fun other(t: Double) { out += TimelineSnap.Target(t, false) }
    from.beatTimes(excluding).forEach(::other)
    for (o in from.overlays) if (o.id != excluding) { other(o.start); other(o.end) }
    for (a in from.audio) if (a.id != excluding) { other(a.start); other(a.end) }
    for (caps in from.captionTracks) for (c in caps.cues) if (c.id != excluding) { other(c.start); other(c.end) }
    return out
}

/** The drag's edges, worked out once (nothing else moves while the finger is down). */
private fun EditorModel.targetsFor(id: UUID, from: Project): List<TimelineSnap.Target> =
    laneTargets?.takeIf { it.first == id }?.second ?: snapTargets(id, from).also { laneTargets = id to it }

/** Clip edges reach further than the rest (18 dp to 10). */
private fun clipReach(reach: Double) = reach * TimelineSnap.clipReachPoints / TimelineSnap.reachPoints

/** The lime line on the timeline, with a tick when the edge catches somewhere new (firmer on a clip edge). */
internal fun EditorModel.setSnap(t: Double?, clip: Boolean = false) {
    val was = snapTime
    if (t != null && (was == null || abs(was - t) > 1e-6)) tick(if (clip) Tick.light else Tick.select)
    if (was != t) snapTime = t
}

/** A block being moved to start at `start`: its start or its end lands on the nearest edge within reach. */
internal fun EditorModel.snapMove(start: Double, length: Double, id: UUID, from: Project, reach: Double): Double {
    if (reach <= 0) return start
    val hit = TimelineSnap.move(start, length, targetsFor(id, from), reach, clipReach(reach))
    setSnap(hit?.at?.t, hit?.at?.clip == true)
    return hit?.start ?: start
}

/** One edge being trimmed to `t`: onto the nearest edge within reach (clip edges hold it from further away). */
internal fun EditorModel.snapEdge(t: Double, id: UUID, from: Project, reach: Double): Double {
    if (reach <= 0) return t
    // a GIF layer: its own loop ends come first (where they were when the drag began)
    from.overlays.firstOrNull { it.id == id }?.let { o ->
        o.gifLoop?.let { l ->
            GifLoop.snap(t, o.footageOrigin, l, if (o.kind.isVideo) o.speed else 1.0, reach * TimelineSnap.loopReachPoints / TimelineSnap.reachPoints)
                ?.let { setSnap(it); return it }
        }
    }
    val e = TimelineSnap.nearest(t, targetsFor(id, from), reach, clipReach(reach))
    setSnap(e?.t, e?.clip == true)
    return e?.t ?: t
}

/** Where an edge that the finger put at `t` lands, without a line or a tick. */
fun EditorModel.snapped(t: Double, reach: Double, skip: UUID, from: Project? = null): Double {
    if (reach <= 0) return t
    return TimelineSnap.nearest(t, snapTargets(skip, from ?: project), reach, clipReach(reach))?.t ?: t
}

/** A clip edge (trim) or a cut (roll) at `t`: the nearest playhead, beat or block edge within reach, if any. */
internal fun EditorModel.clipEdgeSnap(t: Double, reach: Double, skipPlayhead: Boolean = false): Double? {
    var best: Double? = null
    fun edge(e: Double) { if (abs(e - t) < reach && (best == null || abs(e - t) < abs(best!! - t))) best = e }
    val p = trimSnapshot ?: project
    if (!skipPlayhead) edge(currentTime)
    p.beatTimes().forEach(::edge)
    for (o in p.overlays) { edge(o.start); edge(o.end) }
    for (a in p.audio) { edge(a.start); edge(a.end) }
    for (caps in p.captionTracks) for (c in caps.cues) { edge(c.start); edge(c.end) }
    return best
}

// MARK: Moving and trimming in the lanes (hold and slide to move, drag the ends to trim)

enum class LaneDrag { move, head, tail }

/** How far (seconds) a layer is held on the video's start or end before it goes past it (iOS 1.6 05). */
internal fun endHold(reach: Double) = reach * TimelineSnap.holdPoints / TimelineSnap.reachPoints

/** Empty places a dragged layer is about to open in front of the first clip and after the last one: shown on the main track
 *  while the finger is down (iOS openingGaps). */
val EditorModel.openingGaps: List<ClosedFloatingPointRange<Double>>
    get() {
        val base = clipLift?.base ?: laneSnapshot ?: return emptyList()
        val was = base.overlays.associateBy { it.id }
        val o = clipLift?.let { l -> project.overlays.firstOrNull { it.id == l.overlay.id } }
            ?: project.overlays.firstOrNull { o -> was[o.id]?.let { it.start != o.start || it.end != o.end } == true } ?: return emptyList()
        if (!o.holdsVideo) return emptyList()
        return listOfNotNull((o.start..0.0).takeIf { o.start < -GAP_MIN }, (duration..o.end).takeIf { o.end > duration + GAP_MIN })
    }

/** A layer moved or trimmed by `dt` seconds from where it was when the drag began (iOS overlayTiming). */
fun EditorModel.dragOverlay(id: UUID, mode: LaneDrag, dt: Double, reach: Double = 0.0) {
    if (preciseTrim != null) return   // the popup has this layer now
    laneDragChanged { p ->
        val o = p.overlays.firstOrNull { it.id == id } ?: return@laneDragChanged p
        // past the ends of the video: held there first (an adjustment layer stays inside)
        val free = o.holdsVideo; val hold = endHold(reach)
        fun edge(t: Double) = snapEdge(if (free) TimelineSnap.past(t, p.duration, hold) else t, id, p, reach)
        val n = when (mode) {
            LaneDrag.move -> {
                val to = if (free && dt != 0.0) TimelineSnap.past(o.start + dt, o.duration, p.duration, hold) else o.start + dt
                o.timed(snapMove(to, o.duration, id, p, reach), o.duration, p.duration, p.clipEdgeTimes)
            }
            LaneDrag.head -> {
                val s = edge(o.start + dt).coerceIn(if (free) -GAP_LENGTH else 0.0, o.end - 0.2)
                o.timed(s, o.end - s, p.duration, p.clipEdgeTimes)
            }
            LaneDrag.tail -> {
                val d = maxOf(0.2, edge(o.end + dt) - o.start)
                // (not a move: the start stays, whatever the length)
                o.timed(o.start, d, p.duration, p.clipEdgeTimes)
            }
        }
        if (mode != LaneDrag.move) trimView = TrimView.of(n, mode == LaneDrag.head, n.duration - o.duration)
        p.copy(overlays = p.overlays.map { if (it.id == id) n else it })
    }
}

/** A finger on a layer's end: the preview shows the frame there. */
fun EditorModel.laneTrimBegan(id: UUID, leading: Boolean) {
    if (preciseTrim != null || locked) return
    laneDragBegan()
    laneTrim = id to leading
    project.overlays.firstOrNull { it.id == id }?.let { trimView = TrimView.of(it, leading, 0.0) }
}

/** The finger let go of a layer's end: the playhead goes to the trimmed edge, like after trimming a clip. */
fun EditorModel.laneTrimEnded() {
    val e = laneTrim ?: return   // the popup took it over
    laneTrim = null
    trimView = null
    toLayerEdge(e.first, e.second)
    laneDragEnded()
    toLayerEdge(e.first, e.second)   // (let go outside the video as long as it was until then: it reaches there now)
}

/** The playhead on a layer's start or end. */
private fun EditorModel.toLayerEdge(id: UUID, leading: Boolean) {
    project.overlays.firstOrNull { it.id == id }?.let {
        currentTime = if (leading) maxOf(0.0, it.start) else maxOf(0.0, minOf(it.end, duration) - 0.001)
    }
}

/** A sound moved or trimmed; trimming its start trims into the file (its in point follows). */
fun EditorModel.dragAudio(id: UUID, mode: LaneDrag, dt: Double, reach: Double = 0.0) = laneDragChanged { p ->
    val a = p.audio.firstOrNull { it.id == id } ?: return@laneDragChanged p
    val n = when (mode) {
        LaneDrag.move -> a.timed(snapMove(a.start + dt, a.duration, id, p, reach), a.duration, a.inPoint, p.duration)
        LaneDrag.head -> {
            val want = snapEdge(a.start + dt, id, p, reach) - a.start
            val v = maxOf(a.speed, 0.01)
            val shift = maxOf(-a.inPoint / v, -a.start, minOf(want, a.duration - 0.2))
            a.timed(a.start + shift, a.duration - shift, a.inPoint + shift * v, p.duration)
        }
        LaneDrag.tail -> a.timed(a.start, snapEdge(a.end + dt, id, p, reach) - a.start, a.inPoint, p.duration)
    }
    p.copy(audio = p.audio.map { if (it.id == id) n else it })
}

/** iOS audioTiming: inside its file and inside the video. */
private fun AudioItem.timed(start: Double, duration: Double, inPoint: Double, timeline: Double): AudioItem {
    val at = inPoint.coerceIn(0.0, maxOf(0.0, sourceDuration - 0.1))
    val most = (sourceDuration - at) / maxOf(speed, 0.01)
    val s = start.coerceIn(0.0, maxOf(0.0, timeline - 0.2))
    return copy(start = s, duration = minOf(maxOf(0.2, duration), most, maxOf(0.2, timeline - s)), inPoint = at)
}

/** Held and dragged up or down in its lane: to another row, or a new one (see `Project.moveOverlay`). One undo step. */
fun EditorModel.moveOverlayRow(id: UUID, row: Int) {
    if (project.overlays.none { it.id == id }) return
    mutate { it.moveOverlay(id, row) }
    selectedOverlayID = id
    tick(Tick.medium)
}

// MARK: Caption lines (iOS cueTiming / cueToText)

/** A caption line moved (same length) or trimmed (one end) by `dt` seconds. It stays between its neighbours, and its
 *  words go along, so the edit holds when the captions are cut again. */
fun EditorModel.dragCue(track: Int, id: UUID, mode: LaneDrag, dt: Double, reach: Double = 0.0) = laneDragChanged { p ->
    val caps = p.captionTracks.getOrNull(track) ?: return@laneDragChanged p
    val i = caps.cues.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: return@laneDragChanged p
    val old = caps.cues[i]
    val lo = if (i > 0) caps.cues[i - 1].end + 0.02 else 0.0
    val hi = if (i + 1 < caps.cues.size) caps.cues[i + 1].start - 0.02 else maxOf(p.duration, old.end)
    val len = old.end - old.start
    var s = old.start; var e = old.end
    when (mode) {
        LaneDrag.move -> {
            s = snapMove(old.start + dt, len, id, p, reach)
            s = minOf(maxOf(lo, s), maxOf(lo, hi - len)); e = s + len
        }
        LaneDrag.head -> s = minOf(maxOf(lo, snapEdge(old.start + dt, id, p, reach)), old.end - 0.2)
        LaneDrag.tail -> e = maxOf(minOf(hi, snapEdge(old.end + dt, id, p, reach)), s + 0.2)
    }
    if (abs(s - old.start) <= 1e-6 && abs(e - old.end) <= 1e-6) return@laneDragChanged p
    val f = (e - s) / maxOf(len, 1e-6)
    fun map(t: Double) = s + (t - old.start) * f
    val n = old.copy(start = s, end = e, words = old.words.map { it.copy(start = map(it.start), end = map(it.end)) })
    p.copy(captionTracks = p.captionTracks.toMutableList().also { it[track] = caps.copy(cues = caps.cues.toMutableList().also { l -> l[i] = n }) })
}

/** A caption line dragged into the layers: a copy of it as a text, with the captions' look, where it was dropped. The
 *  line it came from is switched off, so the words don't show twice. One undo step. */
fun EditorModel.cueToText(track: Int, id: UUID, start: Double) {
    val caps = project.captionTracks.getOrNull(track) ?: return
    val cue = caps.cues.firstOrNull { it.id == id } ?: return
    val st = caps.style
    val total = duration
    val s0 = TimelineSnap.place(start.coerceIn(0.0, maxOf(0.0, total - 0.2)), null, project.clipEdgeTimes)
    val style: CaptionStyle = st.copy(anim = cz.krechler.bombocut.model.CaptionAnim.none, punctuation = true,
        lines = maxOf(st.lines, cue.text.split("\n").size, 3), maxChars = maxOf(st.maxChars, 60), x = 0.0, y = 0.5, rotation = 0.0)
    val o = Overlay(kind = OverlayKind.Text(cue.text), start = s0, duration = maxOf(0.2, minOf(cue.end - cue.start, total - s0)), style = style,
        transform = cz.krechler.bombocut.model.ClipTransform(x = st.x, y = st.y - 0.5, rotation = st.rotation))
    mutate { p ->
        val n = p.withNewOverlay(o)
        n.copy(captionTracks = n.captionTracks.toMutableList().also { l ->
            l[track] = l[track].copy(cues = l[track].cues.map { if (it.id == id) it.copy(disabled = true) else it })
        })
    }
    selectedCue = null
    selectOverlay(o.id)
    tick(Tick.success)
}

// MARK: Roll (iOS rollBegan / rollChanged / rollEnded)

/** Can the edge of this clip roll (is there a clip on the other side of it)? */
fun EditorModel.canRoll(id: UUID, leading: Boolean): Boolean {
    val i = project.clips.indexOfFirst { it.id == id }
    return i >= 0 && project.isCut(if (leading) i - 1 else i)   // (an empty place next to it has nothing to give)
}

/** The trim turns into a roll (the handle was held still): undo whatever the first touch did, quietly. */
fun EditorModel.trimCancelled() {
    trimSnapshot?.let { project = it }
    trimSnapshot = null
    trimOriginal = null
    trim = null
    trimView = null
    setSnap(null)
}

/** Hold a clip's edge still, then drag: the cut between it and its neighbour slides. */
fun EditorModel.rollBegan(id: UUID, leading: Boolean): Boolean {
    if (locked || preciseTrim != null || !canRoll(id, leading)) return false
    val i = project.clips.indexOfFirst { it.id == id }
    val l = if (leading) i - 1 else i
    val a = project.clips[l]; val b = project.clips[l + 1]
    trimSnapshot = project
    roll = RollState(a.id, b.id, leading, project.clipStarts[l + 1], a, b)
    showRoll(a, b, 0.0, leading)
    tick(Tick.medium)
    return true
}

private fun EditorModel.showRoll(a: Clip, b: Clip, delta: Double, leading: Boolean) {
    trimView = TrimView(leading, EdgeFrame(a.mediaFile, maxOf(a.inPoint, a.outPoint - 0.04)), EdgeFrame(b.mediaFile, b.inPoint), roll = true, delta = delta)
}

/** delta = seconds of timeline the finger moved the cut since the roll began (+ = right). */
fun EditorModel.rollChanged(raw: Double, reach: Double = 0.0) {
    val st = roll ?: return
    val s = trimSnapshot ?: return
    val l = project.clips.indexOfFirst { it.id == st.leftID }.takeIf { it >= 0 } ?: return
    val r = project.clips.indexOfFirst { it.id == st.rightID }.takeIf { it >= 0 } ?: return
    val ra = st.left.retime; val rb = st.right.retime
    val sa = maxOf(ra.speed(ra.outDuration), 0.01)
    val sb = maxOf(rb.speed(0.0), 0.01)
    // how far each side can go: the left clip's footage after its end, the right one's before its start, and neither
    // shorter than a tenth of a second
    val lo = maxOf(-(st.left.outPoint - st.left.inPoint - 0.1) / sa, -st.right.inPoint / sb)
    val hi = minOf((st.left.sourceDuration - st.left.outPoint) / sa, (st.right.outPoint - st.right.inPoint - 0.1) / sb)
    // the cut snaps to the playhead (not when the playhead sits where the cut started) and to the blocks' edges
    val hit = if (reach > 0) clipEdgeSnap(st.startCut + raw, reach, skipPlayhead = abs(st.startCut - currentTime) < reach) else null
    val delta = hit?.let { it - st.startCut } ?: raw
    setSnap(hit)
    val clamped = if (lo <= hi) delta.coerceIn(lo, hi) else 0.0
    val limit = abs(clamped - delta) > 1e-6
    if (limit && !st.atLimit) tick(Tick.rigid)
    val a = st.left.withEdgeMoved(clamped * sa, leading = false)
    val b = st.right.withEdgeMoved(clamped * sb, leading = true)
    var p = project.copy(clips = project.clips.toMutableList().also { it[l] = a; it[r] = b })
    if (s.stacks.any { it.layerIDs.isNotEmpty() }) p = p.copy(overlays = s.overlays).pinStackLayers(s)
    project = p
    roll = st.copy(delta = clamped, atLimit = limit, snapped = hit != null)
    showRoll(a, b, clamped, st.leading)
}

private fun Clip.withEdgeMoved(by: Double, leading: Boolean): Clip {
    val c = if (leading) copy(inPoint = inPoint + by) else copy(outPoint = outPoint + by)
    return if (hasCurve && sticksCurve) c.copy(speedCurve = c.stuckCurve(this)) else c
}

fun EditorModel.rollEnded() {
    val st = roll ?: return
    val s = trimSnapshot
    val changed = s != null && s != project
    if (s != null && changed) {
        pushUndo(s)
        project = project.copy(overlays = s.overlays).followFootage(s, trimmed = true)
    }
    trimSnapshot = null
    roll = null
    trimView = null
    setSnap(null)
    // the playhead goes to the cut
    project.clips.indexOfFirst { it.id == st.rightID }.takeIf { it >= 0 }?.let { currentTime = project.clipStarts[it] }
    if (changed) commit()
}

// MARK: Precise trim (iOS openPreciseTrim): a second tap while an edge is held, the length typed

/** Whether an edge is held right now (a tap elsewhere opens the popup). */
val EditorModel.holdsEdge: Boolean get() = trim != null || laneTrim != null

/** The held edge stops trimming from here on (its moves and its release are ignored). */
fun EditorModel.openPreciseTrim() {
    if (preciseTrim != null) return
    if (trim == null && laneTrim != null) { openPreciseLayerTrim(); return }
    val tr = trim ?: return
    val o = trimOriginal ?: return
    val c = project.clips.firstOrNull { it.id == tr.id } ?: return
    val range = o.trimLengthRange(tr.leading)
    preciseSnapshot = trimSnapshot ?: return
    preciseTrim = PreciseTrimState(tr.id, tr.leading, false, o.duration, c.duration, range.start, range.endInclusive)
    trimSnapshot = null
    trimOriginal = null
    trim = null
    trimView = trimView?.copy(precise = true)
    setSnap(null)
    tick(Tick.medium)
}

private fun EditorModel.openPreciseLayerTrim() {
    val (id, leading) = laneTrim ?: return
    val s = laneSnapshot ?: return
    val o0 = s.overlays.firstOrNull { it.id == id } ?: return
    val o = project.overlays.firstOrNull { it.id == id } ?: return
    // how far each end can go: a video not past its footage, an adjustment layer not past the video; the others may start
    // before the first clip and end after the last one (iOS 1.6 05)
    val free = o0.holdsVideo; val longestLayer = 600.0
    val v = o0.kind as? OverlayKind.Video
    val back = v?.let { o0.curveRetime?.local(it.inPoint) ?: (it.inPoint / maxOf(o0.speed, 0.05)) }
    val first = if (free) o0.end - longestLayer else 0.0
    val earliest = if (back == null) first else maxOf(first, o0.start - back)
    val longest = if (leading) o0.end - earliest else minOf(o0.maxDuration ?: Double.POSITIVE_INFINITY, if (free) longestLayer else maxOf(0.2, duration - o0.start))
    preciseSnapshot = s
    laneSnapshot = null
    laneTargets = null
    laneTrim = null
    setSnap(null)
    preciseTrim = PreciseTrimState(id, leading, true, o0.duration, o.duration, 0.2, maxOf(0.2, longest))
    trimView = trimView?.copy(precise = true)
    tick(Tick.medium)
}

/** The project with the popup's `length` in it, worked out from how it was before the edge was grabbed. */
private fun EditorModel.preciseProject(length: Double): Project? {
    val p = preciseTrim ?: return null
    val s = preciseSnapshot ?: return null
    val l = length.coerceIn(p.minLength, maxOf(p.minLength, p.maxLength))
    if (p.layer) {
        val o0 = s.overlays.firstOrNull { it.id == p.id } ?: return null
        val n = o0.timed(if (p.leading) o0.end - l else o0.start, l, s.duration, s.clipEdgeTimes)
        return s.copy(overlays = s.overlays.map { if (it.id == p.id) n else it })
    }
    return s.copy(clips = s.clips.map { if (it.id == p.id) it.trimmedTo(l, p.leading) else it }).pinStackLayers(s)
}

/** The length the popup shows now. */
val EditorModel.preciseLength: Double
    get() = preciseTrim?.let { p -> if (p.layer) project.overlays.firstOrNull { it.id == p.id }?.duration else project.clips.firstOrNull { it.id == p.id }?.duration } ?: 0.0

/** The popup's wheels moved: that length right away, underneath. Nothing is saved or undoable until the check. */
fun EditorModel.previewPreciseTrim(length: Double) {
    val p = preciseTrim ?: return
    project = preciseProject(length) ?: return
    trimView = (if (p.layer) project.overlays.firstOrNull { it.id == p.id }?.let { TrimView.of(it, p.leading, it.duration - p.startLength) }
                else project.clips.firstOrNull { it.id == p.id }?.let { TrimView.of(it, p.leading, it.duration - p.startLength) })?.copy(precise = true)
}

/** The check: the clip or layer trimmed on the held side to `length`, the other end stays. One undo step. */
fun EditorModel.applyPreciseTrim(length: Double) {
    val p = preciseTrim ?: return
    val s = preciseSnapshot
    var next = preciseProject(length)
    if (s == null || next == null) { cancelPreciseTrim(); return }
    if (!p.layer) next = next.copy(overlays = s.overlays).followFootage(s, trimmed = true)
    closePreciseTrim()
    val changed = next != s
    project = next
    if (changed) pushUndo(s)
    if (p.layer) toLayerEdge(p.id, p.leading)
    else project.clips.indexOfFirst { it.id == p.id }.takeIf { it >= 0 }?.let {
        val start = project.clipStarts[it]
        currentTime = if (p.leading) start else maxOf(0.0, start + project.clips[it].duration - 0.001)
    }
    if (changed) commit()
    if (changed && p.layer) toLayerEdge(p.id, p.leading)
}

/** Back to how it was before the edge was grabbed. */
fun EditorModel.cancelPreciseTrim() {
    preciseSnapshot?.let { project = it }
    closePreciseTrim()
}

private fun EditorModel.closePreciseTrim() {
    preciseTrim = null
    preciseSnapshot = null
    trimView = null
}

// MARK: Reorder (iOS reorderEvent): a held clip, or a whole closed Stack, moves among the others

/** What a hold on the clip `id` picks up: the clip, or every clip of its closed Stack. */
fun Project.reorderBlock(id: UUID): List<UUID> {
    val st = stack(id)?.takeIf { !it.open } ?: return listOf(id)
    return clips.filter { it.id in st.clipIDs }.map { it.id }.ifEmpty { listOf(id) }
}

/** The clips that stay put during a reorder, grouped: each closed Stack is one group, every other clip its own. */
fun Project.reorderUnits(moving: Collection<UUID>): List<List<Clip>> {
    val units = ArrayList<MutableList<Clip>>()
    var last: UUID? = null
    for (c in clips) if (c.id !in moving) {
        val locked = stack(c.id)?.takeIf { !it.open }?.id
        if (locked != null && locked == last) units.last() += c else units += mutableListOf(c)
        last = locked
    }
    return units
}

/** Moving clips in the timeline (iOS ClipMove). */
object ClipMove {
    /** Where a held block lands among the others: `left` is the block's left edge, `units` the others in a row without
     *  it (a closed Stack is one unit, how many clips and how wide). It passes a neighbour once its edge is over the
     *  neighbour's middle, on both sides alike: a block that hasn't moved stays where it is. (Its middle was compared
     *  before: a long clip next to a shorter one swapped with it right after the first few points.) */
    fun slot(left: Double, units: List<Pair<Int, Double>>): Int {
        var to = 0
        var x = 0.0
        for ((count, width) in units) {
            if (left > x + width / 2) to += count
            x += width
        }
        return to
    }
}

/** Among the other clips, the place for a block held with its left edge at `left` (seconds, the clips in a row): a
 *  closed Stack is one unit, so the block goes before or after it, never between its clips. */
fun Project.reorderTarget(moving: Collection<UUID>, left: Double): Int =
    ClipMove.slot(left, reorderUnits(moving).map { u -> u.size to u.sumOf { it.duration } })

/** The clips with the block standing at place `to` among the others. */
fun Project.reordered(moving: Collection<UUID>, to: Int): List<Clip> {
    val rest = clips.filter { it.id !in moving }.toMutableList()
    rest.addAll(to.coerceIn(0, rest.size), clips.filter { it.id in moving })
    return rest
}

/** The finger let go of a held clip or Stack: it lands at `to`, stays picked, and the playhead goes to its start. */
fun EditorModel.reorderEnded(ids: List<UUID>, held: UUID, from: Int, to: Int) {
    val stack = if (ids.size > 1) project.stack(held) else null
    if (to != from) moveClips(ids, to) else if (stack == null) selectedClipID = held
    if (stack != null) { selectedClipID = null; selectedStackID = stack.id }
    project.clips.indexOfFirst { it.id in ids }.takeIf { it >= 0 }?.let { currentTime = project.clipStarts[it] }
}

/** Nothing is picked any more. */
fun EditorModel.selectNothing() {
    selectedClipID = null; selectedOverlayID = null; selectedAudioID = null; selectedCue = null; selectedStackID = null
    gapID = null; mergePick = null; quickMenu = null
}

// MARK: Scrubbing by hand (iOS scrubFrame), keyframes tapped

/** Whole frames (the last one starts before the end). */
fun EditorModel.frameTime(t: Double): Double {
    val fps = TimelineSnap.fps
    val last = maxOf(0.0, (kotlin.math.ceil(duration * fps - 1e-6) - 1) / fps)
    return (Math.round(t * fps) / fps).coerceIn(0.0, last)
}

/** Where the playhead lands when the finger puts it at `t`: on a keyframe of the picked thing when it passes close by (so
 *  you never make a second one a hair away), else on a whole frame. */
fun EditorModel.scrubTime(t: Double): Double {
    val margin = maxOf(12 / maxOf(pxPerSec, 1.0), 0.6 / TimelineSnap.fps)
    val near = selectedKeyframeTimes.minByOrNull { abs(it - t) }
    return if (near != null && abs(near - t) <= margin) near else frameTime(t)
}

/** A keyframe's diamond tapped: its clip (or Stack) picked and the playhead on it. */
fun EditorModel.jumpToKey(clip: UUID? = null, stack: UUID? = null, at: Double) {
    pauseAsk += 1
    quickMenu = null
    selectedOverlayID = null; selectedAudioID = null; selectedCue = null
    selectedClipID = clip; selectedStackID = stack
    currentTime = at.coerceIn(0.0, duration)
}
