// One finger (or two) on the timeline, iOS TimelineView's gestures in one place: a sideways drag scrubs by whole frames and
// flings on, two fingers zoom, a tap picks, a hold picks a block up, a block's end trims (held still: rolls the cut), a
// swipe up copies the clip, and near the screen's edge the strip slides along under a held block.
package cz.krechler.bombocut.editor

import androidx.compose.animation.core.AnimationState
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.animate
import androidx.compose.animation.core.animateDecay
import androidx.compose.animation.core.tween
import androidx.compose.animation.splineBasedDecay
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableDoubleStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.input.pointer.AwaitPointerEventScope
import androidx.compose.ui.input.pointer.PointerInputChange
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.input.pointer.util.VelocityTracker
import androidx.compose.ui.input.pointer.util.addPointerInputChange
import androidx.compose.ui.layout.LayoutCoordinates
import androidx.compose.ui.unit.Density
import cz.krechler.bombocut.model.isGap
import cz.krechler.bombocut.model.CleanTap
import java.util.UUID
import kotlin.math.abs
import kotlin.math.roundToInt
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch

/** A clip (or a closed Stack) being moved among the others: where it was, where it would land, and how far (seconds). */
data class Reorder(val ids: List<UUID>, val held: UUID, val from: Int, val to: Int, val start: Double, val length: Double, val dt: Double = 0.0)

/** A block held and moved up or down: a layer to another row (`target`), a caption line into the layers (`out`). */
data class LaneLift(val id: UUID, val dy: Float = 0f, val row: Int = 0, val target: Int = 0, val out: Boolean = false)

/** What only the timeline keeps: its zoom (dp per second), where it looks and what is held. */
class TimelineState {
    var pxPerSec by mutableStateOf(60f)
    /** How far the middle of the view is from the playhead (seconds): the rest of a frame while scrubbing, or the way the
     *  strip slid under a held block. 0 otherwise. */
    var shift by mutableDoubleStateOf(0.0)
    var reorder by mutableStateOf<Reorder?>(null)
    var lift by mutableStateOf<LaneLift?>(null)
    /** The timeline's width (dp). */
    internal var width = 360f
    /** When it last moved (ms, a finger's clock) and whether it moves now: a tap on a cut button needs it still. */
    internal var movedAt: Long? = null
    internal var moving = false
    internal var scope: CoroutineScope? = null
    private var job: Job? = null
    val edge = EdgeScroll(this)

    /** The second in the middle of the view (a head being trimmed keeps the clip's right side still). */
    fun view(model: EditorModel): Double = model.currentTime + shift + headShift(model)

    /** How far the strip slid because a clip's start is being trimmed. */
    fun headShift(model: EditorModel): Double {
        val tr = model.trim?.takeIf { it.leading } ?: return 0.0
        return (model.project.clips.firstOrNull { it.id == tr.id } ?: return 0.0).duration - tr.startDuration
    }

    /** The playhead moved somewhere: the view stays where it was (`view`), then follows it. */
    fun follow(model: EditorModel, view: Double) {
        shift = view - model.currentTime
        settle(250)
    }

    /** Slides back onto the playhead. */
    fun settle(ms: Int = 140) {
        job?.cancel()
        if (abs(shift) < 1e-9) return
        job = scope?.launch { animate(shift.toFloat(), 0f, animationSpec = tween(ms, easing = FastOutSlowInEasing)) { v, _ -> shift = v.toDouble() } }
            ?: run { shift = 0.0; null }
    }

    /** Lets go and glides on; `go` gets the seconds to move by and says whether there is still somewhere to go. */
    fun fling(velocity: Float, density: Density, go: (Double) -> Boolean) {
        job?.cancel()
        moving = true
        job = scope?.launch {
            try {
                var last = 0f
                AnimationState(0f, velocity).animateDecay(splineBasedDecay(density)) {
                    val d = value - last
                    last = value
                    if (!go((-d / density.density / pxPerSec).toDouble())) cancelAnimation()
                }
            } finally { moving = false; movedAt = android.os.SystemClock.uptimeMillis() }
            settle()
        }
    }

    val gliding: Boolean get() = job?.isActive == true

    /** The mouse wheel: along by `seconds`, on whole frames (the rest waits in `shift` and settles). */
    fun wheel(model: EditorModel, seconds: Double, scrub: (Double) -> Unit) {
        stop()
        val to = (view(model) + seconds).coerceIn(0.0, model.duration)
        val t = model.scrubTime(to)
        if (abs(t - model.currentTime) > 1e-9) scrub(t)
        shift = to - t
        settle(400)
    }

    /** A finger is down: whatever still glides stops. True: a fling did. */
    fun stop(): Boolean {
        val was = moving
        job?.cancel()
        job = null
        moving = false
        return was
    }
}

/** A held block near the screen's edge: the strip slides that way (faster the closer), and the block goes with it. */
class EdgeScroll(private val tl: TimelineState) {
    companion object {
        const val zone = 50f
        /** dp per 16 ms at the very edge. */
        const val speed = 9f

        /** -1...1: how hard the finger at `x` pushes the strip. */
        fun push(x: Float, width: Float): Float =
            if (x < zone) -(zone - x) / zone else if (x > width - zone) (x - (width - zone)) / zone else 0f

        /** A finger that came down near an edge doesn't push yet (what it holds would run away): it has to head for the
         *  edge, or come from the middle. `from` is the place farthest from the edge it has been at. */
        fun heads(from: Float, x: Float, width: Float): Boolean =
            from in zone..(width - zone) || (x < zone && (x < from - 4 || x < 2)) || (x > width - zone && (x > from + 4 || x > width - 2))
    }

    private var job: Job? = null
    private var x = 0f
    private var from = 0f
    private var heading = false

    /** From now on, until `release`: `range` is where the view may go (null: it has to stop, an end was reached). */
    fun hold(at: Float, view: () -> Double, range: () -> ClosedFloatingPointRange<Double>?, step: (Float) -> Float = { push(it, tl.width) * speed }, moved: () -> Unit) {
        release()
        x = at
        from = at
        heading = heads(at, at, tl.width)
        job = tl.scope?.launch {
            var last = withFrameNanos { it }
            while (true) {
                val now = withFrameNanos { it }
                val dt = ((now - last) / 16e6).coerceIn(0.0, 4.0)
                last = now
                if (!heading) continue
                val by = step(x) * dt / tl.pxPerSec
                if (by == 0.0) continue
                val r = range() ?: continue
                val v = view()
                val next = (v + by).coerceIn(minOf(r.start, v), maxOf(r.endInclusive, v))
                if (abs(next - v) < 1e-9) continue
                tl.shift += next - v
                moved()
            }
        }
    }

    fun move(at: Float) {
        x = at
        if (heading) return
        if (abs(at - tl.width / 2) < abs(from - tl.width / 2)) from = at
        heading = heads(from, at, tl.width)
    }
    fun release() { job?.cancel(); job = null }
}

/** Runs the timeline's gestures. The view gives it the current map and what happens outside the timeline. */
internal class TimelineTouch(private val model: EditorModel, private val tl: TimelineState) {
    lateinit var map: TimelineMap
    var scrub: (Double) -> Unit = {}
    var open: (String) -> Unit = {}
    var coordinates: LayoutCoordinates? = null

    companion object {
        /** How long a picked clip, or a block in a lane, is held before it can be moved (iOS HoldToDrag). */
        const val hold = 180L
        /** A clip that isn't picked yet needs longer, so a slow scrub never picks one up. */
        const val firstHold = 400L
        const val pickHold = 300L
        /** A clip's end held still this long rolls the cut instead of trimming. */
        const val rollHold = 450L
        const val slop = 8f
        const val minZoom = 6f
        const val maxZoom = 800f
    }

    private val reach get() = 10.0 / tl.pxPerSec
    private fun view() = tl.view(model)

    /** The finger in dp in the window: a new row of layers moves the timeline under a finger that stands still. */
    private fun AwaitPointerEventScope.window(c: PointerInputChange): Offset =
        (coordinates?.takeIf { it.isAttached }?.localToRoot(c.position) ?: c.position) / density

    /** Puts the view on second `v`: the playhead on the nearest frame (or a keyframe of the picked thing), the rest in `shift`. */
    private fun look(v: Double) {
        val to = v.coerceIn(0.0, model.duration)
        val t = model.scrubTime(to)
        if (abs(t - model.currentTime) > 1e-9) {
            if (model.selectedKeyframeTimes.any { abs(it - t) < 1e-9 }) model.tick(Tick.select)
            scrub(t)
        }
        tl.shift = to - t
    }

    private fun picked() = if (model.pickKind != null || model.locked) Picked(locks = false) else Picked(model.selectedClipID, model.selectedStackID, model.selectedOverlayID, model.selectedAudioID, model.selectedCue.takeIf { model.mergePick == null },
        cutButtons = model.showCutButtons)

    private suspend fun AwaitPointerEventScope.gesture() {
        // (something on top, the + column or the quick menu, may have taken it)
        val down = awaitFirstDown()
        if (model.preciseTrim != null) { untilUp(); return }
        val stopped = tl.stop()
        val y = down.position.y / density
        val t = view() + (down.position.x / density - tl.width / 2) / tl.pxPerSec
        touched = t
        when {
            model.slip != null -> slipping(down)
            else -> {
                val hit = map.hit(t, y, tl.pxPerSec, picked())
                if (hit is Hit.Edge && model.pickKind == null && !model.locked) trimming(down, hit)
                else free(down, hit, stopped)
            }
        }
        // (the touch stopped the strip on its way back to the playhead)
        if (!tl.gliding) tl.settle()
    }

    /** The timeline second under the finger when it came down. */
    private var touched = 0.0

    private suspend fun AwaitPointerEventScope.untilUp() {
        while (true) { val ev = awaitPointerEvent(); ev.changes.forEach { it.consume() }; if (ev.changes.none { it.pressed }) return }
    }

    private enum class Next { tap, moved, zoom, held, gone }

    private suspend fun AwaitPointerEventScope.free(down: PointerInputChange, hit: Hit, stopped: Boolean) {
        val from = window(down)
        var here = from
        var up = down.uptimeMillis
        var last = down
        val tracker = VelocityTracker().also { it.addPointerInputChange(down) }
        val holdFor = holdTime(hit)
        suspend fun AwaitPointerEventScope.settle(): Next {
            while (true) {
                val ev = awaitPointerEvent()
                if (ev.changes.count { it.pressed } > 1) return Next.zoom
                val c = ev.changes.firstOrNull { it.id == down.id } ?: return Next.gone
                if (c.isConsumed) return Next.gone
                here = window(c)
                last = c
                up = c.uptimeMillis
                tracker.addPointerInputChange(c)
                if ((here - from).getDistance() > slop) return Next.moved
                if (!c.pressed) { c.consume(); return Next.tap }
            }
        }
        val next = if (holdFor == null) settle() else withTimeoutOrNull(holdFor) { settle() } ?: Next.held
        val d = here - from
        when (next) {
            Next.gone -> {}
            Next.zoom -> zooming()
            Next.tap -> if (!stopped) tap(hit, CleanTap.accepts(down.uptimeMillis, up, d.getDistance(), 1, tl.movedAt, tl.moving))
            Next.moved -> when {
                model.picksClips && hit is Hit.OnClip && abs(d.y) > 1.2f * abs(d.x) -> painting(last, hit, held = false)
                hit is Hit.OnClip && model.pickKind == null && !model.locked && model.selectedClipID == hit.id && d.y < 0 && -d.y > abs(d.x) -> swiping(last, hit.id, from)
                // (what the finger went past the first few points counts: a quick swipe comes as one jump)
                else -> scrubbing(last, tracker, d.x.coerceIn(-slop, slop) - d.x)
            }
            Next.held -> when (hit) {
                is Hit.OnClip -> if (model.pickKind != null) painting(last, hit, held = true) else moving(last, hit)
                is Hit.OnLayer, is Hit.OnSound, is Hit.OnCue -> laneMoving(last, hit)
                else -> scrubbing(last, tracker)
            }
        }
    }

    /** How long the finger has to rest there to pick the block up; null: it can't be. */
    private fun holdTime(hit: Hit): Long? = when {
        model.locked -> null
        model.pickKind != null -> if (hit is Hit.OnClip && model.picksClips) pickHold else null
        hit is Hit.OnClip -> if (model.selectedClipID == hit.id || model.selectedStackID != null && model.project.stack(hit.id)?.let { it.id == model.selectedStackID && !it.open } == true) hold else firstHold
        // a layer of a closed Stack moves with the Stack
        hit is Hit.OnLayer -> if (model.project.stacks.any { !it.open && hit.id in it.layerIDs }) null else hold
        hit is Hit.OnSound -> hold
        hit is Hit.OnCue -> if (model.selectedCue?.first == hit.track && model.mergePick == null) hold else null
        else -> null
    }

    // MARK: Taps

    private fun tap(hit: Hit, clean: Boolean) {
        if (model.pickKind != null) { pickTap(hit); return }
        when (hit) {
            is Hit.Cut -> if (clean) { model.quickTransition(hit.cut); open("transition") }
            is Hit.End -> if (clean) { model.quickEdgeTransition(hit.start); open("transition") }
            is Hit.Lock -> model.toggleStackOpen(hit.stack)
            is Hit.OnClip -> {
                val st = model.project.stack(hit.id)
                if (hit.stackKey != null) model.jumpToKey(stack = hit.stackKey.first, at = hit.stackKey.second)
                else if (hit.key != null && st?.open != false) model.jumpToKey(clip = hit.id, at = hit.key)
                else {
                    val before = model.selectedClipID to model.selectedStackID
                    model.tapClip(hit.id)
                    if ((model.selectedClipID to model.selectedStackID) != before) model.bringPlayheadToPick()
                    model.selectedGap?.let { g -> model.project.clipStarts[model.project.clips.indexOfFirst { it.id == g.id }].let { s -> model.bringPlayhead(s, s + g.duration) } }
                    if (model.quickMenu != null) model.pauseAsk += 1
                }
            }
            is Hit.OnLayer -> tapLayer(hit.id)
            is Hit.OnSound -> if (model.selectedAudioID == hit.id) model.selectAudio(null) else {
                model.selectAudio(hit.id)
                model.project.audio.firstOrNull { it.id == hit.id }?.let { model.bringPlayhead(it.start, it.end, 0.05) }
            }
            is Hit.OnCue -> tapCue(hit.track, hit.id)
            is Hit.Edge -> {}
            Hit.Nothing -> model.selectNothing()
        }
    }

    private fun pickTap(hit: Hit) {
        when (hit) {
            is Hit.OnClip -> if (model.pickKind == PickKind.cuts) pickIndex(map.place.starts, touched, true)?.let { model.togglePick(model.project.clips[it].id) } else model.tapClip(hit.id)
            is Hit.OnLayer -> model.selectOverlay(hit.id)
            is Hit.OnSound -> model.selectAudio(hit.id)
            else -> {}
        }
    }

    private fun tapLayer(id: UUID) {
        if (model.selectedOverlayID == id) { model.selectOverlay(null); return }
        val before = model.selectedStackID
        // a closed Stack of layers only: a second tap lets it go, like its clips would
        model.project.stacks.firstOrNull { !it.open && it.isLayersOnly && id in it.layerIDs && it.id == before }?.let { model.selectedStackID = null; return }
        model.selectOverlay(id)
        if (model.selectedOverlayID == id) model.project.overlays.firstOrNull { it.id == id }?.let { model.bringPlayhead(it.start, it.end, 0.05) }
        else if (model.selectedStackID != before) model.bringPlayheadToPick()
    }

    /** Tap 1 picks the line, tap 2 edits it (iOS tapCaption). */
    private fun tapCue(track: Int, id: UUID) {
        if (model.selectedCue == track to id) {
            model.setActiveCaption(track); model.captionsGenerator = false; model.captionFocus = id
            open("captions")
            return
        }
        model.pauseAsk += 1
        model.selectCue(track, id)
        model.project.captionTracks.getOrNull(track)?.cues?.firstOrNull { it.id == id }?.let { model.bringPlayhead(it.start, it.end, 0.01) }
    }

    // MARK: Scrubbing, zooming

    /** `ahead`: dp the finger already went (the other way round: what the strip has to catch up). */
    private suspend fun AwaitPointerEventScope.scrubbing(start: PointerInputChange, tracker: VelocityTracker, ahead: Float = 0f) {
        model.quickMenu = null
        tl.moving = true
        var x = start.position.x
        var v = (view() + ahead / tl.pxPerSec).coerceIn(0.0, model.duration)
        if (ahead != 0f) look(v)
        while (true) {
            val ev = awaitPointerEvent()
            if (ev.changes.count { it.pressed } > 1) { zooming(); return }
            val c = ev.changes.firstOrNull { it.id == start.id } ?: break
            tracker.addPointerInputChange(c)
            v = (v - (c.position.x - x) / density / tl.pxPerSec).coerceIn(0.0, model.duration)
            x = c.position.x
            look(v)
            c.consume()
            if (!c.pressed) break
        }
        tl.moving = false
        tl.movedAt = android.os.SystemClock.uptimeMillis()
        val speed = tracker.calculateVelocity().x
        if (abs(speed) < 60 * density) { tl.settle(); return }
        tl.fling(speed, this) { by ->
            v = (v + by).coerceIn(0.0, model.duration)
            look(v)
            v > 0 && v < model.duration
        }
    }

    /** Two fingers zoom around the middle; the strip stays there. */
    private suspend fun AwaitPointerEventScope.zooming() {
        model.quickMenu = null
        tl.moving = true
        look(view())
        var apart = 0f
        while (true) {
            val ev = awaitPointerEvent()
            val on = ev.changes.filter { it.pressed }
            ev.changes.forEach { it.consume() }
            if (on.isEmpty()) break
            if (on.size < 2) { apart = 0f; continue }
            val d = maxOf(1f, (on[0].position - on[1].position).getDistance())
            if (apart > 0) tl.pxPerSec = (tl.pxPerSec * d / apart).coerceIn(minZoom, maxZoom)
            apart = d
        }
        tl.moving = false
        tl.movedAt = android.os.SystemClock.uptimeMillis()
        tl.settle()
    }

    // MARK: Trimming, rolling

    private suspend fun AwaitPointerEventScope.trimming(down: PointerInputChange, hit: Hit.Edge) {
        model.quickMenu = null
        model.pauseAsk += 1
        when (hit.lane) {
            Lane.clip -> model.trimBegan(hit.id, hit.leading)
            Lane.layer -> model.laneTrimBegan(hit.id, hit.leading)
            else -> model.laneDragBegan()
        }
        model.tick(Tick.light)
        val x0 = window(down).x
        val began = view()
        var dx = 0f
        var still = hit.lane == Lane.clip && model.canRoll(hit.id, hit.leading)
        var rolling = false
        var rollFrom = 0.0
        // the finger's way plus what the strip slid by itself
        val slid = tl.shift
        fun secs() = dx / tl.pxPerSec + (tl.shift - slid)
        fun apply() {
            val mode = if (hit.leading) LaneDrag.head else LaneDrag.tail
            when {
                rolling -> model.rollChanged(secs() - rollFrom, reach)
                hit.lane == Lane.clip -> model.trimChanged(hit.id, hit.leading, secs(), reach)
                hit.lane == Lane.layer -> model.dragOverlay(hit.id, mode, secs(), reach)
                hit.lane == Lane.sound -> model.dragAudio(hit.id, mode, secs(), reach)
                else -> model.dragCue(hit.track, hit.id, mode, secs(), reach)
            }
        }
        val local = down.position.x / density
        tl.edge.hold(local, ::view, { if (model.roll?.atLimit ?: model.trim?.atLimit == true) null else 0.0..Double.MAX_VALUE }) { apply() }
        try {
            while (true) {
                val wait = rollHold - (android.os.SystemClock.uptimeMillis() - down.uptimeMillis)
                val ev = if (still) (if (wait <= 0) null else withTimeoutOrNull(wait) { awaitPointerEvent() }) else awaitPointerEvent()
                if (ev == null) {
                    // held still: the trim the touch started is undone and the cut slides instead
                    still = false
                    model.trimCancelled()
                    if (model.rollBegan(hit.id, hit.leading)) { rolling = true; rollFrom = secs() } else model.trimBegan(hit.id, hit.leading)
                    continue
                }
                // a second finger taps while the edge is held: the length is typed
                if (!rolling && model.holdsEdge && ev.changes.any { it.id != down.id && it.pressed && !it.previousPressed }) {
                    model.openPreciseTrim()
                    tl.edge.release()
                    untilUp()
                    return
                }
                // (a tap elsewhere on the screen opened the popup: this finger does nothing more)
                if (model.preciseTrim != null) { tl.edge.release(); untilUp(); return }
                val c = ev.changes.firstOrNull { it.id == down.id } ?: break
                dx = window(c).x - x0
                if (abs(dx) > 6) still = false
                c.consume()
                if (!c.pressed) break
                tl.edge.move(c.position.x / density)
                apply()
            }
        } finally {
            tl.edge.release()
            if (model.preciseTrim == null) {
                val v = view()
                when {
                    rolling -> model.rollEnded()
                    hit.lane == Lane.clip -> model.trimEnded()
                    hit.lane == Lane.layer -> model.laneTrimEnded()
                    else -> { model.laneDragEnded(); if (abs(tl.shift - slid) > 1e-6) model.currentTime = model.frameTime(v) }
                }
                tl.follow(model, v)
            } else tl.follow(model, began)
        }
    }

    // MARK: Moving blocks in the lanes

    private suspend fun AwaitPointerEventScope.laneMoving(start: PointerInputChange, hit: Hit) {
        model.pauseAsk += 1
        val row = (hit as? Hit.OnLayer)?.row ?: 0
        val id = when (hit) {
            is Hit.OnLayer -> hit.id.also { if (model.selectedOverlayID != it) model.selectOverlay(it) }
            is Hit.OnSound -> hit.id.also { if (model.selectedAudioID != it) model.selectAudio(it) }
            is Hit.OnCue -> hit.id.also { if (model.selectedCue?.second != it) model.selectCue(hit.track, it) }
            else -> return
        }
        model.laneDragBegan()
        model.tick(Tick.medium)
        val from = window(start)
        val rows = map.layerRows.size
        val out = (hit as? Hit.OnCue)?.let { map.captionToLayers(it.track) } ?: 0f
        val slid = tl.shift
        var d = Offset.Zero
        if (hit !is Hit.OnSound) tl.lift = LaneLift(id, 0f, row, row)
        fun secs() = d.x / tl.pxPerSec + (tl.shift - slid)
        fun apply() {
            when (hit) {
                is Hit.OnLayer -> {
                    // between rows the time stays put unless the finger clearly goes sideways too
                    if (abs(d.y) > TimelineMap.layerStep * 0.6f && abs(d.x) < 16 && abs(tl.shift - slid) < 1e-6) { model.setSnap(null); model.dragOverlay(id, LaneDrag.move, 0.0) }
                    else model.dragOverlay(id, LaneDrag.move, secs(), reach)
                }
                is Hit.OnSound -> model.dragAudio(id, LaneDrag.move, secs(), reach)
                // pulled down into the layers: the line itself stays where it was
                is Hit.OnCue -> if (tl.lift?.out == true) { model.setSnap(null); model.dragCue(hit.track, id, LaneDrag.move, 0.0) } else model.dragCue(hit.track, id, LaneDrag.move, secs(), reach)
                else -> {}
            }
        }
        var kept = false
        tl.edge.hold(start.position.x / density, ::view, { 0.0..model.duration }) { apply() }
        try {
            while (true) {
                val c = awaitPointerEvent().changes.firstOrNull { it.id == start.id } ?: break
                c.consume()
                if (!c.pressed) { kept = true; break }
                d = window(c) - from
                tl.edge.move(c.position.x / density)
                tl.lift?.let { l ->
                    val n = if (hit is Hit.OnCue) l.copy(dy = maxOf(0f, d.y), out = d.y > out)
                            else l.copy(dy = d.y, target = (row + (d.y / TimelineMap.layerStep).roundToInt()).coerceIn(-1, rows))
                    if (n.target != l.target || n.out != l.out) model.tick(Tick.select)
                    tl.lift = n
                }
                apply()
            }
        } finally {
            tl.edge.release()
            val l = tl.lift
            tl.lift = null
            val v = view()
            model.laneDragEnded()
            if (kept && l != null && hit is Hit.OnCue && l.out)
                model.project.captionTracks.getOrNull(hit.track)?.cues?.firstOrNull { it.id == id }?.let { model.cueToText(hit.track, id, it.start + secs()) }
            if (kept && l != null && hit is Hit.OnLayer && l.target != row) model.moveOverlayRow(id, l.target)
            // the strip slid along with the block: the playhead goes where the view is now
            if (abs(tl.shift - slid) > 1e-6) { model.currentTime = model.frameTime(v); tl.follow(model, v) }
        }
    }

    // MARK: Moving clips

    private suspend fun AwaitPointerEventScope.moving(start: PointerInputChange, hit: Hit.OnClip) {
        val p = model.project
        val ids = p.reorderBlock(hit.id)
        if (p.clips.any { it.id == hit.id && it.isGap } && ids.size == 1) return   // an empty place stays where it is, clips go past it
        val i = p.clips.indexOfFirst { it.id in ids }.takeIf { it >= 0 } ?: return
        val last = i + ids.size - 1
        val at = map.place.starts[i]
        val length = map.place.starts[last] + map.place.lengths[last] - at
        // (the clips in a row, one after another)
        val left = p.clips.take(i).sumOf { it.duration }
        model.quickMenu = null
        model.pauseAsk += 1
        model.tick(Tick.medium)
        val saved = tl.pxPerSec
        // zoom out until the whole block and one neighbour on each side fit (or the whole timeline), its middle in the middle
        val near = (if (i > 0) map.place.lengths[i - 1] else 0.0) + length + (map.place.lengths.getOrNull(last + 1) ?: 0.0)
        val fitNear = 0.85 * tl.width / maxOf(near, 0.1)
        val fitAll = 0.85 * tl.width / maxOf(model.duration, 0.1)
        tl.pxPerSec = minOf(saved.toDouble(), maxOf(fitAll, fitNear * 0.4)).coerceAtLeast(2.0).toFloat()
        val seen = at + length / 2
        tl.shift = seen - model.currentTime
        tl.reorder = Reorder(ids, hit.id, i, i, at, length)
        val x0 = window(start).x
        var dx = 0f
        fun apply() {
            val r = tl.reorder ?: return
            val dt = dx / tl.pxPerSec + (view() - seen)
            val to = p.reorderTarget(ids, left + dt)
            if (to != r.to) model.tick(Tick.select)
            tl.reorder = r.copy(dt = dt, to = to)
        }
        var kept = false
        // (iOS: a steady 7 dp per 16 ms within 56 of the edge)
        tl.edge.hold(start.position.x / density, ::view, { 0.0..model.duration }, { x -> if (x < 56) -7f else if (x > tl.width - 56) 7f else 0f }) { apply() }
        try {
            while (true) {
                val c = awaitPointerEvent().changes.firstOrNull { it.id == start.id } ?: break
                c.consume()
                if (!c.pressed) { kept = true; break }
                dx = window(c).x - x0
                tl.edge.move(c.position.x / density)
                apply()
            }
        } finally {
            tl.edge.release()
            val r = tl.reorder
            tl.reorder = null
            tl.pxPerSec = saved
            tl.shift = 0.0
            if (kept && r != null) model.reorderEnded(ids, hit.id, i, r.to)
        }
    }

    // MARK: A picked clip swiped up: its copy over it (iOS swipeUp)

    private suspend fun AwaitPointerEventScope.swiping(start: PointerInputChange, id: UUID, from: Offset) {
        var kept = false
        try {
            while (true) {
                val c = awaitPointerEvent().changes.firstOrNull { it.id == start.id } ?: break
                c.consume()
                if (!c.pressed) { kept = true; break }
                val d = window(c) - from
                when (LiftStep.of(model.clipLift != null, d.y)) {
                    LiftStep.begin -> if (model.liftBegin(id)) { model.quickMenu = null; model.tick(Tick.medium) }
                    LiftStep.drop -> model.liftEnd(keep = false)
                    LiftStep.none -> {}
                }
                if (model.clipLift != null) model.liftMove((d.x / tl.pxPerSec).toDouble(), reach)
            }
        } finally { model.liftEnd(keep = kept) }
    }

    // MARK: Picking clips (iOS PaintSelect): a drag up or down paints, a hold then a slide picks everything between

    private suspend fun AwaitPointerEventScope.painting(start: PointerInputChange, hit: Hit.OnClip, held: Boolean) {
        val ids = model.project.clips.map { it.id }
        val cuts = model.pickKind == PickKind.cuts
        fun secondAt(x: Float) = view() + (x / density - tl.width / 2) / tl.pxPerSec
        fun at(x: Float): Int? = pickIndex(map.place.starts, secondAt(x), cuts)
        val first = (if (cuts) at(start.position.x) else hit.index) ?: return
        val paint = if (held) PaintPick.held(ids, model.pickedIDs, first, model::canPick) else PaintPick.across(ids, model.pickedIDs, first, model::canPick)
        if (paint == null) { untilUp(); return }
        model.tick(if (held) Tick.medium else Tick.light)
        var x = start.position.x
        fun paintTo() {
            val s = paint.upTo(at(x) ?: return)
            val before = model.pickedIDs
            model.setPicked(s)
            if (model.pickedIDs != before) model.tick(Tick.select)
        }
        paintTo()
        tl.edge.hold(x / density, ::view, { 0.0..model.duration }) { paintTo() }
        try {
            while (true) {
                val c = awaitPointerEvent().changes.firstOrNull { it.id == start.id } ?: break
                c.consume()
                if (!c.pressed) break
                x = c.position.x
                tl.edge.move(x / density)
                paintTo()
            }
        } finally {
            tl.edge.release()
            val v = view()
            if (abs(tl.shift) > 1e-6) { model.currentTime = model.frameTime(v); tl.follow(model, v) }
        }
    }

    // MARK: Slip: a finger anywhere slides the footage

    private suspend fun AwaitPointerEventScope.slipping(down: PointerInputChange) {
        var dx = 0f
        try {
            while (true) {
                val c = awaitPointerEvent().changes.firstOrNull { it.id == down.id } ?: break
                c.consume()
                dx = (c.position.x - down.position.x) / density
                if (!c.pressed) break
                model.slipDrag((dx / tl.pxPerSec).toDouble(), done = false)
            }
        } finally { model.slipDrag((dx / tl.pxPerSec).toDouble(), done = true) }
    }

    /** The gestures on the timeline's box (which itself never moves under the finger). */
    fun on(m: Modifier): Modifier = m.pointerInput(this) { awaitEachGesture { gesture() } }
}
