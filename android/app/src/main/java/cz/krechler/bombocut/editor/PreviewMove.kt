// Fingers on the picture move, scale and turn what is picked in the timeline (iOS EditorModel transformBegan / Changed /
// Ended, overlayTransform..., stackTransform..., captionTransform...): the clip, layer, Stack or captions. It snaps to
// the middle, the edges, straight angles, 100 % and the size that fits or fills. One undo step a gesture.
package cz.krechler.bombocut.editor

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.engine.TextRenderer
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.PinPath
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SafeZone
import cz.krechler.bombocut.model.corners
import cz.krechler.bombocut.model.hasDrawnArea
import cz.krechler.bombocut.model.insideQuad
import cz.krechler.bombocut.model.stack
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.roundToInt
import kotlin.math.roundToLong
import kotlin.math.sin

/** Where a layer shows at `t` for the fingers and its outline: its own placement, moved with its point (iOS shown). */
fun Project.pinnedTransform(o: Overlay, t: Double): ClipTransform {
    val tr = o.pose(t).first
    if (o.pin == null) return tr
    return PinPath.cached(o, this, canvas.aspect)?.apply(tr, t, canvas.aspect) ?: tr
}

/** The layer is on screen at `t`. */
fun Overlay.showsAt(t: Double) = t >= start - 0.01 && t < end + 0.01

/** What the fingers on the picture move now: something is picked and (a clip) the playhead is on it. */
val EditorModel.transformTarget: Boolean
    get() = selectedOverlayID != null || selectedStackID != null || selectedCue != null || selectedSource != null

private val captionSizes = LinkedHashMap<Triple<String, CaptionStyle, Int>, Pair<Double, Double>>()

/** The size of a caption's text as fractions of the canvas. */
fun captionBase(text: String, style: CaptionStyle, aspect: Double): Pair<Double, Double> {
    val h = if (aspect < 1) (720 / aspect).roundToInt() else 720
    val w = if (aspect < 1) 720 else (720 * aspect).roundToInt()
    return captionSizes.getOrPut(Triple(text, style.copy(x = 0.0, y = 0.0, rotation = 0.0), (aspect * 10_000).roundToInt())) {
        if (captionSizes.size > 24) captionSizes.remove(captionSizes.keys.first())
        val b = runCatching { TextRenderer.render(text, style, w, h, wrap = false) }.getOrNull() ?: return@getOrPut 0.5 to 0.08
        b.width.toDouble() / w to b.height.toDouble() / h
    }
}

class PreviewMove(private val model: EditorModel) {
    /** The lines it snapped to, drawn dashed over the picture. */
    var guides by mutableStateOf<Set<SnapGuide>>(emptySet())
        private set
    /** Scale (1 = 100 %) and turn (radians) while the fingers are down. */
    var readout by mutableStateOf<Pair<Double, Double>?>(null)
        private set
    /** A text or the captions reach into the area the app's layout covers. */
    var danger by mutableStateOf(false)
        private set
    /** Captions are being moved: their dashed outline shows. */
    var captions by mutableStateOf(false)
        private set
    /** The social layout that is on (the danger check). */
    var safeZone = SafeZone.off

    private var start: ClipTransform? = null
    private var captionStart: CaptionStyle? = null
    private var pin: PinPath? = null

    val active: Boolean get() = start != null || captionStart != null

    /** The fingers begin to move something. False: nothing here to move. */
    fun begin(): Boolean {
        guides = emptySet()
        start = null; captionStart = null; pin = null
        val now = model.currentTime
        val p = model.project
        val o = model.selectedOverlay
        if (o != null) {
            // no picture to move: an adjustment layer over everything (a drawn area moves like a layer, iOS 1.5.2 28)
            if (o.isAdjustment && !o.hasDrawnArea || !o.showsAt(now)) return false
            pin = o.pin?.let { PinPath.cached(o, p, p.canvas.aspect) }
            start = p.pinnedTransform(o, now)
            return true
        }
        if (model.selectedStack != null) {
            model.playheadIntoSelected()
            start = model.placeIn(p)?.first
            return start != null
        }
        model.selectedCue?.let { (k, _) ->
            captionStart = p.captionTracks.getOrNull(k)?.style ?: return false
            captions = true
            return true
        }
        if (model.selectedSource == null) return false
        start = model.placeIn(p)?.first
        return start != null
    }

    /** The fingers moved the picture by `g` (canvas points `c`). True: it just caught on a new line (a tick). */
    fun change(g: Affine, c: Dim, reach: Double): Boolean {
        if (c.w <= 0 || c.h <= 0) return false
        captionStart?.let { return changeCaptions(it, g, c, reach) }
        val s0 = start ?: return false
        val p = model.project
        val o = model.selectedOverlay
        val (bw, bh) = if (o != null && o.isAdjustment) c.w to c.h else model.placeBase(c.w, c.h)
        // the anchor follows the fingers; scale and turn go around it
        val moved = Place.moved(s0, g, bw, bh, c.w, c.h)
        val (t, got) = if (o == null && model.selectedStackID == null) {
            val clip = model.selectedIndex?.let { p.clips[it] } ?: return false
            val a = p.canvas.aspect
            val other = clip.copy(fill = !clip.fill).baseFraction(a).first / maxOf(clip.baseFraction(a).first, 1e-6)
            SnapRules.clip(moved, bw, bh, other, c.w, c.h, reach)
        } else SnapRules.layer(moved, c.w, c.h, reach)
        if (o != null && o.isText) danger = outside(Pt(c.w / 2 + t.x * c.w, c.h / 2 + t.y * c.h), bw * t.scale, bh * t.scale, t.rotation, c)
        // pinned: what is dragged is where it shows; its own placement is that minus the point's motion
        val own = pin?.remove(t, model.currentTime, p.canvas.aspect) ?: t
        if (o != null && o.isAdjustment) model.editLive { q -> q.copy(overlays = q.overlays.map { if (it.id == o.id) it.changePose(model.currentTime) { _, op -> own to op } else it }) }
        else model.editPlace { own }
        return caught(got, t.scale to t.rotation)
    }

    private fun changeCaptions(s0: CaptionStyle, g: Affine, c: Dim, reach: Double): Boolean {
        val k = model.selectedCue?.first ?: return false
        val got = mutableSetOf<SnapGuide>()
        val at = g.apply(Pt(c.w / 2 + s0.x * c.w, s0.y * c.h))
        var x = (at.x - c.w / 2) / c.w
        var y = (at.y / c.h).coerceIn(0.02, 0.98)
        val size = (s0.size * g.zoom).coerceIn(0.02, 0.3)
        var turn = s0.rotation + g.turn
        val turns = (turn / (PI / 2)).roundToLong()
        if (abs(turn - turns * PI / 2) < 5 * PI / 180) { turn = turns * PI / 2; got += SnapGuide.angle }
        if (abs(x * c.w) < reach) { x = 0.0; got += SnapGuide.centerX }
        if (abs((y - 0.5) * c.h) < reach) { y = 0.5; got += SnapGuide.centerY }
        val st = s0.copy(x = x, y = y, size = size, rotation = turn)
        val caps = model.project.captionTracks.getOrNull(k) ?: return false
        caps.cue(model.currentTime)?.let { cue ->
            val (w, h) = captionBase(cue.text, st, model.project.canvas.aspect)
            danger = outside(Pt(c.w / 2 + x * c.w, y * c.h), w * c.w, h * c.h, turn, c)
        }
        // the grabbed track becomes the active one in the same undo step
        model.editLive { p -> p.copy(captionTracks = p.captionTracks.mapIndexed { i, t -> if (i == k) t.copy(style = st) else t }, activeCaption = k) }
        return caught(got, size / maxOf(s0.size, 1e-6) to turn)
    }

    private fun caught(got: Set<SnapGuide>, read: Pair<Double, Double>): Boolean {
        val new = (got - guides).isNotEmpty()
        guides = got
        readout = read
        return new
    }

    fun end() {
        start = null; captionStart = null; pin = null
        guides = emptySet(); readout = null; danger = false; captions = false
        model.liveEnded()
    }

    private fun outside(mid: Pt, bw: Double, bh: Double, turn: Double, c: Dim): Boolean = reaches(safeZone, mid, bw, bh, turn, c)

    companion object {
        /** A turned box around `mid` reaches past the area the app leaves free (iOS outsideSafeArea). */
        fun reaches(zone: SafeZone, mid: Pt, bw: Double, bh: Double, turn: Double, c: Dim): Boolean {
            val r = zone.rect(c.w, c.h) ?: return false
            val co = abs(cos(turn)); val si = abs(sin(turn))
            val w = bw * co + bh * si; val h = bw * si + bh * co
            return mid.x - w / 2 < r[0] - 1 || mid.y - h / 2 < r[1] - 1 || mid.x + w / 2 > r[2] + 1 || mid.y + h / 2 > r[3] + 1
        }
    }
}

/** A tap at `q` (canvas points): the text picked in the timeline opens for typing (iOS tapTitle). A text that isn't
 *  picked doesn't catch the tap, everything is chosen in the timeline. */
fun EditorModel.textTapped(q: Pt, c: Dim, pad: Double): Boolean {
    if (c.w <= 0) return false
    val now = currentTime
    val hit = project.overlays.lastOrNull { o ->
        o.isText && !o.isOff && o.showsAt(now) && o.pose(now).second > 0.02 && run {
            val (bw, bh) = layerBase(o, project.canvas.aspect)
            insideQuad(q.x, q.y, project.pinnedTransform(o, now).corners(bw * c.w, bh * c.h, c.w, c.h), pad)
        }
    } ?: return false
    if (hit.id != selectedOverlayID) return false
    // a text of a closed Stack is part of the Stack's picture
    if (project.stack(ofLayer = hit.id)?.open == false) return false
    focusNewText = true
    return true
}
