// The scales of the Speed panel (SpeedPanel.kt, iOS SpeedSheet.swift) and the smaller clip panels.
// Smooth slow motion: frames mixed between the slowed source frames (engine/SmoothSlowMo.kt).
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.drawnPose

import cz.krechler.bombocut.model.Gain
import cz.krechler.bombocut.model.withDefaultTransition
import cz.krechler.bombocut.model.edgeOwner
import cz.krechler.bombocut.model.withDefaultEdgeTransition
import cz.krechler.bombocut.model.cutButtonTime
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.gestures.detectDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.aspectRatio
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.filled.FavoriteBorder
import androidx.compose.material.icons.filled.HeartBroken
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Fmt
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.helper.HelperAnchor
import cz.krechler.bombocut.helper.helperAnchor
import cz.krechler.bombocut.model.SpeedCurve
import cz.krechler.bombocut.model.SpeedPoint
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.log10
import kotlin.math.pow

object SpeedScale {
    private const val below = 1.0 / 3
    private const val bend = 0.5
    val ticks = listOf(0.1, 0.25, 0.5, 1.0, 2.0, 4.0, 10.0, 25.0, 100.0)

    /** Slider position 0...1: 0.1x to 1x on the first third, 1x to 100x on the rest (below 1x stretched). */
    fun position(v0: Double): Double {
        val v = v0.coerceIn(0.1, 100.0)
        if (v >= 1) return below + (1 - below) * log10(v) / 2
        return below * (1 - (-log10(v)).pow(bend))
    }

    fun speed(pos: Double): Double {
        val p = pos.coerceIn(0.0, 1.0)
        if (p >= below) return 10.0.pow((p - below) / (1 - below) * 2)
        return 10.0.pow(-(1 - p / below).pow(1 / bend))
    }

    private val logTop = log10(SpeedCurve.maxV)
    private val logBottom = log10(SpeedCurve.minV)
    private const val graphBend = 0.53
    private val oneAt get() = logTop / (logTop - logBottom)

    /** Graph height 0 (top, 15x) ... 1 (bottom, 0.05x), slow motion stretched. */
    fun graphY(v: Double): Double {
        val l = log10(maxOf(v, 1e-6))
        if (l >= 0) return (logTop - l) / (logTop - logBottom)
        val f = minOf(-l / -logBottom, 1.0).pow(graphBend)
        return oneAt + f * (1 - oneAt)
    }

    fun graphValue(y0: Double): Double {
        val y = y0.coerceIn(0.0, 1.0)
        val l = if (y <= oneAt) logTop - y * (logTop - logBottom) else -((y - oneAt) / (1 - oneAt)).pow(1 / graphBend) * -logBottom
        return 10.0.pow(l).coerceIn(SpeedCurve.minV, SpeedCurve.maxV)
    }
}

/** A typed clip length as speed (iOS SpeedSheet setLength): constant speed worked out from it, or the whole curve
 *  sped up or slowed down until the clip is that long (within the curve's limits). */
object SpeedLength {
    fun constant(original: Double, outer: Double, length: Double): Double =
        (original / (length * maxOf(outer, 0.01))).coerceIn(0.1, 100.0)

    fun curve(c: cz.krechler.bombocut.model.Clip, pts0: List<SpeedPoint>, length: Double): List<SpeedPoint> {
        var pts = pts0
        repeat(6) {
            val d = c.copy(speedCurve = pts).duration
            if (d <= 0 || abs(d - length) <= 1e-4) return pts
            val k = d / length
            pts = pts.map { SpeedPoint(it.t, (it.v * k).coerceIn(SpeedCurve.minV, SpeedCurve.maxV)) }
        }
        return pts
    }
}

/** Where the playhead is along clip i (0...1 of its source), nil when it is on another clip. */
fun EditorModel.playheadU(i: Int): Double? {
    val c = project.clips[i]
    val start = project.clipStarts[i]
    if (currentTime < start - 1e-6 || currentTime > start + c.duration + 1e-6) return null
    val len = c.outPoint - c.inPoint
    if (len <= 0) return null
    return ((c.retime.source(currentTime - start) - c.inPoint) / len).coerceIn(0.0, 1.0)
}

/** Timeline time of position u (0...1 of clip i's source). */
fun EditorModel.timeAtU(i: Int, u: Double): Double {
    val c = project.clips[i]
    val src = c.inPoint + u.coerceIn(0.0, 1.0) * (c.outPoint - c.inPoint)
    return project.clipStarts[i] + minOf(c.retime.local(src), maxOf(c.duration - 0.001, 0.0))
}

@Composable
fun VolumeSheet(model: EditorModel) {
    val i = model.selectedIndex ?: return
    val c = model.project.clips[i]
    Text(loc("Volume"), color = Theme.muted, fontWeight = FontWeight.Bold)
    VolumeRow(c.id, c.volume) { model.setVolume(it) }
    FadeSliders(c.id, c.fadeIn, c.fadeOut, c.duration) { fin, fout -> model.setClipFade(fin, fout) }
    ApplyAllRow(model, ApplyKind.volume)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.volume)
}

// MARK: Aspect (iOS CanvasSheet)

/** The shapes a video can have (iOS CanvasSheet.presets). */
val canvasPresets = listOf(9.0 to 16.0, 4.0 to 5.0, 1.0 to 1.0, 4.0 to 3.0, 16.0 to 9.0, 2.39 to 1.0)

fun EditorModel.setCanvas(c: cz.krechler.bombocut.model.Canvas) {
    if (project.canvas == c) return
    mutate { it.copy(canvas = c) }
}

/** The video's shape: a row of outlines with their ratio; picking one closes the panel. */
@Composable
fun CanvasSheet(model: EditorModel, close: () -> Unit) {
    Row(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for ((w, h) in canvasPresets) {
            val c = cz.krechler.bombocut.model.Canvas(w, h)
            val on = kotlin.math.abs(model.project.canvas.aspect - w / h) < 0.005
            Column(
                Modifier.weight(1f).height(74.dp)
                    .background(if (on) Theme.accent.copy(alpha = 0.1f) else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
                    .clickable { if (!on) model.setCanvas(c); close() },
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = androidx.compose.foundation.layout.Arrangement.Center,
            ) {
                val bw = if (w >= h) 30f else 30f * (w / h).toFloat()
                val bh = if (w >= h) 30f * (h / w).toFloat() else 30f
                Box(Modifier.size(bw.dp, bh.dp)
                    .background(if (on) Theme.accent.copy(alpha = 0.25f) else Color.Transparent, androidx.compose.foundation.shape.RoundedCornerShape(3.dp))
                    .border(2.dp, if (on) Theme.accent else Color.White.copy(alpha = 0.8f), androidx.compose.foundation.shape.RoundedCornerShape(3.dp)))
                androidx.compose.foundation.layout.Spacer(Modifier.height(7.dp))
                Text(c.label, color = if (on) Theme.accent else Color.White, fontWeight = FontWeight.Black, fontSize = 13.sp, maxLines = 1)
            }
        }
    }
}

// MARK: Fill / Reset (iOS EditorModel.fitClip, resetTransform)

/** Fill the canvas with the picked clip (no black bars), or fit it back. Older clips stored "fill" as a mode:
 *  it is folded into the scale so everything stays where it was. Keyframed moves get the same placement. */
fun EditorModel.fitClip(fill: Boolean) {
    val i = selectedIndex ?: return
    val a0 = project.canvas.aspect
    mutate { p ->
        var c = p.clips[i]
        val a = c.aspect ?: a0
        val fitB = cz.krechler.bombocut.model.Clip.baseFraction(a, false, a0)
        val fillB = cz.krechler.bombocut.model.Clip.baseFraction(a, true, a0)
        val fillScale = fillB.first / maxOf(fitB.first, 1e-6)
        val t = cz.krechler.bombocut.model.ClipTransform(scale = if (fill) fillScale else 1.0)
        c = c.copy(fill = false, transform = t,
                   keyframes = c.keyframes.map { k -> k.copy(look = k.look.copy(transform = t)) })
        p.copy(clips = p.clips.toMutableList().also { it[i] = c })
    }
}

/** Fill (or fit) every clip, keyframes too (iOS fitAll, the Fill button's hold menu). One undo step. */
fun EditorModel.fitAll(fill: Boolean) {
    val a0 = project.canvas.aspect
    mutate { p ->
        p.copy(clips = p.clips.map { c ->
            val a = c.aspect ?: a0
            val fitB = cz.krechler.bombocut.model.Clip.baseFraction(a, false, a0)
            val fillB = cz.krechler.bombocut.model.Clip.baseFraction(a, true, a0)
            val t = cz.krechler.bombocut.model.ClipTransform(scale = if (fill) fillB.first / maxOf(fitB.first, 1e-6) else 1.0)
            c.copy(fill = false, transform = t, keyframes = c.keyframes.map { k -> k.copy(look = k.look.copy(transform = t)) })
        })
    }
}

/** A captions track moved off the middle or turned (iOS captionsMoved). */
fun EditorModel.captionsMoved(k: Int): Boolean =
    project.captionTracks.getOrNull(k)?.style?.let { it.x != 0.0 || it.rotation != 0.0 } ?: false

/** Captions back to the middle, straight (iOS resetCaptionPlacement). */
fun EditorModel.resetCaptionPlacement(k: Int) {
    if (!captionsMoved(k)) return
    mutate { p -> p.copy(captionTracks = p.captionTracks.toMutableList().also { it[k] = it[k].copy(style = it[k].style.copy(x = 0.0, rotation = 0.0)) }) }
}

/** Back to fitted, in the middle, upright. */
fun EditorModel.resetTransform() {
    val i = selectedIndex ?: return
    val t = cz.krechler.bombocut.model.ClipTransform()
    // with keyframes: the one under the playhead (iOS resetTransform)
    if (project.clips[i].keyframes.isNotEmpty() && !project.clips[i].fill) { setPlace { t }; return }
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(fill = false, transform = t) }) }
}

// MARK: The playhead in the picked clip, its keyframes (the Transform panel itself is in TransformPanel.kt)

/** The picked clip's source time under the playhead (null when the playhead is off it). */
val EditorModel.selectedSource: Double?
    get() {
        val i = selectedIndex ?: return null
        val c = project.clips[i]
        val local = currentTime - project.clipStarts[i]
        if (local < -0.001 || local > c.duration + 0.001) return null
        return c.retime.source(local.coerceIn(0.0, c.duration))
    }

/** The playhead moved onto the picked clip when it is elsewhere (iOS playheadIntoSelected, before Transform). */
fun EditorModel.playheadIntoSelected() {
    selectedOverlay?.let { o -> if (currentTime < o.start || currentTime >= o.end) currentTime = o.start + minOf(0.01, o.duration / 2); return }
    selectedStack?.let { st -> project.stackTime(st)?.let { (a, b) -> if (currentTime < a || currentTime > b) currentTime = a + 0.01 }; return }
    val i = selectedIndex ?: return
    val start = project.clipStarts[i]
    val end = start + project.clips[i].duration
    if (currentTime < start || currentTime > end) currentTime = start + 0.01
}

/** The keyframe under the playhead (within a frame), if there is one. */
/** A keyframe under the playhead for what is picked (clip, Stack or layer): the diamond lights up. */
val EditorModel.anyKeyframeHere: Boolean
    get() {
        val ks = keySet ?: return false
        return ks.times.any { kotlin.math.abs(it - ks.now) < 1.0 / 30 }
    }

val EditorModel.keyframeHere: cz.krechler.bombocut.model.Keyframe?
    get() {
        val i = selectedIndex ?: return null
        val s = selectedSource ?: return null
        return project.clips[i].keyframes.firstOrNull { kotlin.math.abs(it.t - s) < 1.0 / 30 }
    }

/** The last keyframe is gone: its crop becomes the fixed one (one without a crop leaves the fixed one alone). */
private fun lastCrop(key: cz.krechler.bombocut.model.CropRect?, fixed: cz.krechler.bombocut.model.CropRect?) =
    if (key == null) fixed else key.takeIf { !it.isEmpty }

/** The diamond (iOS keyframe button): a keyframe at the playhead with the look it has there, or that one gone. */
fun EditorModel.toggleKeyframe() {
    // a Stack: its own keyframes in Stack time (iOS toggleKeyframe on a Stack)
    selectedStack?.let { st ->
        val l = stackLocal ?: return
        val here = st.keyframes.firstOrNull { kotlin.math.abs(it.t - l) < 1.0 / 30 }
        changeStack { s ->
            val keys = if (here != null) s.keyframes.filter { it.id != here.id }
                       else (s.keyframes + s.keyAt(l).copy(crop = s.cropAt(l))).sortedBy { it.t }
            // the last one gone: the picture stays as it was there, its crop too
            if (keys.isEmpty() && here != null) s.withLook(here.look).copy(keyframes = keys, crop = lastCrop(here.crop, s.crop)) else s.copy(keyframes = keys)
        }
        return
    }
    // a layer: its placement keys (iOS OverlayKey)
    selectedOverlay?.let { o ->
        val l = currentTime - o.start
        if (l < -1e-3 || l > o.duration + 1e-3) return
        val here = o.keys.firstOrNull { kotlin.math.abs(it.t - l) < 1.0 / 30 }
        changeOverlay(o.id) { x ->
            if (here != null) {
                val keys = x.keys.filter { it.id != here.id }
                if (keys.isEmpty()) x.copy(keys = keys, transform = here.transform, opacity = here.opacity, crop = lastCrop(here.crop, x.crop)) else x.copy(keys = keys)
            } else {
                // a picture or video: the key keeps the crop showing there, so it can change from here on (iOS 1.4.1)
                val k = x.cutKey(currentTime)
                x.copy(keys = (x.keys + if (x.isMedia) k.copy(crop = x.cropAt(currentTime)) else k).sortedBy { it.t })
            }
        }
        return
    }
    val i = selectedIndex ?: return
    val s = selectedSource ?: return
    val c = project.clips[i]
    val here = keyframeHere
    val keys = if (here != null) c.keyframes.filter { it.id != here.id }
               else (c.keyframes + c.keyAt(s).copy(crop = c.cropAt(s))).sortedBy { it.t }
    // the last keyframe gone: the look it had stays as the clip's own
    val n = if (keys.isEmpty() && here != null) c.withStaticLook(here.look).copy(keyframes = keys, crop = lastCrop(here.crop, c.crop)) else c.copy(keyframes = keys)
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = n }) }
}

// MARK: Transitions between clips (iOS openTransitionForSelection, setCutTransition, MotionBlurSheet's cut page)

/** The picked clip's or Stack's clips on the timeline (first, last index). */
val EditorModel.transitionRange: IntRange?
    get() {
        selectedStack?.let { st -> return project.stackRange(st) }
        return selectedIndex?.let { it..it }
    }

/** The cut the Transition panel shows: into the picked clip (or Stack) at its start, out of it at its end; null at
 *  the start or end of the video (then its own way in from black or out to black). */
val EditorModel.transitionCutForSelection: Int?
    get() {
        val r = transitionRange ?: return null
        return if (transitionAtStart) (r.first - 1).takeIf { it >= 0 } else r.last.takeIf { it + 1 < project.clips.size }
    }

/** Opens the Transition panel the way iOS does: a clip at its end (the last clip at its start), a Stack at its start. */
fun EditorModel.openTransitionForSelection() {
    transitionEdge = null
    val r = transitionRange ?: return
    transitionAtStart = selectedStack != null || r.last + 1 >= project.clips.size && r.first > 0
}

/**
 * The round button on a cut (nothing selected, iOS quickTransition, 1.5 10): nothing is added (the panel opens on None
 * until one is picked), the Transition panel is on that cut: clip k + 1 picked at its start, the playhead in the
 * middle of the transition.
 */
fun EditorModel.quickTransition(cut: Int) {
    if (cut < 0 || cut + 1 >= project.clips.size) return
    // iOS 1.5 10: the panel opens on None, nothing is added until a transition is picked
    selectedOverlayID = null; selectedAudioID = null; selectedCue = null; selectedStackID = null
    selectedClipID = project.clips[cut + 1].id
    transitionAtStart = true
    transitionEdge = null
    currentTime = project.cutButtonTime(cut)
}

/**
 * Half a button on the video's start or end (iOS 19 quickEdgeTransition): a fade from / to black when there is no way
 * in / out yet (one undo step), then the Transition panel on that edge with only the ways that work against black.
 */
fun EditorModel.quickEdgeTransition(start: Boolean) {
    val owner = project.edgeOwner(start) ?: return
    // iOS 1.5 10: the panel opens on None, nothing is added until a transition is picked
    selectedOverlayID = null; selectedAudioID = null; selectedCue = null; selectedClipID = null; selectedStackID = null
    when (owner) {
        is cz.krechler.bombocut.model.EdgeOwner.OfClip -> selectedClipID = project.clips[owner.index].id
        is cz.krechler.bombocut.model.EdgeOwner.OfStack -> selectedStackID = project.stacks[owner.index].id
    }
    transitionAtStart = start
    transitionEdge = start
    transitionRange?.let { r ->
        val starts = project.clipStarts
        currentTime = if (start) starts[r.first] else maxOf(starts[r.first], starts[r.last] + project.clips[r.last].duration - 1.0 / 30)
    }
}

/** Nothing picked, dragged or being picked: the cuts get their round transition buttons (iOS showCutButtons). */
val EditorModel.showCutButtons: Boolean get() =
    selectedClipID == null && selectedStackID == null && selectedOverlayID == null && selectedAudioID == null &&
        selectedCue == null && stackPick == null && captionPick == null && applyPick == null && captionTrackPick == null &&
        trackPick == null && pinPick == null && stackTrackPick == null && cz.krechler.bombocut.app.UIMode.isPro   // Basic has no transitions

/** The picked clip's or Stack's own way in / out (iOS setClipAnim), one undo step. */
fun EditorModel.setClipAnim(a: cz.krechler.bombocut.model.AnimPair) {
    if (selectedStack != null) { changeStack { it.copy(anim = a) }; return }
    val i = selectedIndex ?: return
    if (project.clips[i].anim == a) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(anim = a) }) }
}

/** Longest transition at cut k (iOS maxCutDuration): under half of each clip, plus the footage past their ends. */
fun EditorModel.maxCutDuration(k: Int): Double {
    if (k < 0 || k + 1 >= project.clips.size) return 0.5
    val a = project.clips[k]; val b = project.clips[k + 1]
    val capA = a.duration * 0.45; val capB = b.duration * 0.45
    val most = minOf(capB + minOf(b.headHandle, capA), capA + minOf(a.tailHandle, capB))
    return maxOf(0.1, maxOf(minOf(capA, capB), most))
}

/** The transition at cut k (between clip k and k + 1); None takes it away. One undo step. */
fun EditorModel.setCutTransition(k: Int, kind: cz.krechler.bombocut.model.MotionAnim) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val old = project.clips[k + 1].cut
    mutate { p ->
        val cut = if (kind == cz.krechler.bombocut.model.MotionAnim.none) null else {
            // a smooth cut is a few frames; the others start at half a second
            var d = old?.duration ?: cz.krechler.bombocut.model.Defaults.transitionLength
            if (kind == cz.krechler.bombocut.model.MotionAnim.smooth && old?.kind != kind) d = 0.2
            if (kind != cz.krechler.bombocut.model.MotionAnim.smooth && old?.kind == cz.krechler.bombocut.model.MotionAnim.smooth) d = cz.krechler.bombocut.model.Defaults.transitionLength
            (old ?: cz.krechler.bombocut.model.CutTransition()).copy(kind = kind, duration = d, handles = true, style = null)
        }
        p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = cut) })
    }
}

/** A transition look at cut k (iOS setCutStyle): a fade with the look over it, its factory settings. */
fun EditorModel.setCutStyle(k: Int, kind: cz.krechler.bombocut.model.CutStyleKind) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val old = project.clips[k + 1].cut
    if (old?.style?.kind == kind) return
    var d = old?.duration ?: cz.krechler.bombocut.model.Defaults.transitionLength
    if (old?.kind == cz.krechler.bombocut.model.MotionAnim.smooth) d = cz.krechler.bombocut.model.Defaults.transitionLength
    val cut = cz.krechler.bombocut.model.CutTransition(kind = cz.krechler.bombocut.model.MotionAnim.fade, duration = d, handles = true,
                                                      style = cz.krechler.bombocut.model.CutStyle.factory(kind))
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = cut) }) }
}

fun EditorModel.setCutDuration(k: Int, d: Double) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val old = project.clips[k + 1].cut ?: return
    if (old.duration == d) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = old.copy(duration = d, handles = true)) }) }
}

@Composable
fun TransitionSheet(model: EditorModel) {
    val r = model.transitionRange ?: return
    val stack = model.selectedStack
    // iOS 1.4 ClipAnimSheet: no Start / End switch; the cut the panel was opened on (the round button on a cut
    // opens that cut), else the clip's own way in and out
    // opened from a half button on the video's start or end: only that way in / out, against black (iOS 19 edgeEditor)
    model.transitionEdge?.let { e ->
        val n = model.project.clips.size
        if (if (e) r.first == 0 else r.last == n - 1) {
            val anim = stack?.anim ?: model.project.clips[r.first].anim
            val length = stack?.let { model.project.stackTime(it)?.let { t -> t.second - t.first } } ?: model.project.clips[r.first].duration
            Text(loc(if (e) "In" else "Out"), color = Color.White, fontWeight = FontWeight.Black)
            Text(loc(if (e) "From black" else "To black"), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
            AnimEditor(anim, length, { model.setClipAnim(it) }, only = e, preview = { model.previewEdge(it) })
            return
        }
    }
    val k = model.transitionCutForSelection
    var adjusting by remember(k, model.selectedClipID, model.selectedStackID) { mutableStateOf(false) }
    if (k != null) CutEditor(model, k, title = stack == null, adjusting = adjusting) { adjusting = it }
    // a Stack's own ways in and out; a single clip's way in from black and out to black
    if ((stack != null && !adjusting) || (stack == null && k == null)) {
        val anim = stack?.anim ?: model.project.clips[r.first].anim
        val length = stack?.let { model.project.stackTime(it)?.let { t -> t.second - t.first } } ?: model.project.clips[r.first].duration
        if (stack != null) {
            if (k == null) Text(loc("Transition"), color = Color.White, fontWeight = FontWeight.Black)
            Text(loc("The stack's own way in and out").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        } else Text(loc("Transition"), color = Color.White, fontWeight = FontWeight.Black)
        AnimEditor(anim, length, { model.setClipAnim(it) }, preview = { model.previewClipAnim() })
        if (stack == null) ApplyAllRow(model, ApplyKind.animation)
        CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.anim)
    }
}

/**
 * A library tile (iOS LibraryTile, transitions and effects): a little picture of it with its name under it, tap picks it;
 * with details, a Fine-tune button under it that picks it and opens them. Without a `picture` its name takes its place.
 */
@Composable
fun LibraryTile(title: String, selected: Boolean, modifier: Modifier = Modifier, pick: () -> Unit, adjust: (() -> Unit)? = null, badge: Int? = null,
                /** iOS 1.4 31: the heart (favorites), held or tapped; null: no heart (None). */
                liked: Boolean? = null, toggleLike: (() -> Unit)? = null, picture: (@Composable (Modifier) -> Unit)? = null) {
    val shape = androidx.compose.foundation.shape.RoundedCornerShape(12.dp)
    val rounded = androidx.compose.foundation.shape.RoundedCornerShape(8.dp)
    var menu by remember { mutableStateOf(false) }
    val like = if (liked == true) "Remove from Favorites" else "Add to Favorites"
    Box(modifier) {
        Column(Modifier.fillMaxWidth().background(Theme.panel2, shape).border(2.5.dp, if (selected) Theme.accent else Color.Transparent, shape).padding(6.dp),
               horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
            Column(Modifier.fillMaxWidth().then(if (toggleLike != null) Modifier.androidx_combinedClickable(pick) { menu = true } else Modifier.clickable(onClick = pick)),
                   horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                if (picture != null) {
                    picture(Modifier.fillMaxWidth().height(52.dp).clip(rounded))
                    FitText(loc(title), if (selected) Theme.accent else Color.White, 12.sp)
                } else Box(Modifier.fillMaxWidth().height(52.dp).background(Color.White.copy(alpha = 0.05f), rounded), contentAlignment = Alignment.Center) {
                    Text(loc(title), color = if (selected) Theme.accent else Color.White, fontWeight = FontWeight.Bold, fontSize = 12.sp, maxLines = 2,
                         textAlign = androidx.compose.ui.text.style.TextAlign.Center, modifier = Modifier.padding(horizontal = 4.dp))
                }
            }
            if (adjust != null) Row(Modifier.fillMaxWidth().height(26.dp)
                    .background(if (selected) Theme.accent else Color.White.copy(alpha = 0.08f), androidx.compose.foundation.shape.RoundedCornerShape(50))
                    .clickable(onClick = adjust).padding(horizontal = 6.dp),
                verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp, Alignment.CenterHorizontally)) {
                val ink = if (selected) Color.Black else Color.White
                androidx.compose.material3.Icon(androidx.compose.material.icons.Icons.Filled.Tune, null, tint = ink, modifier = Modifier.size(12.dp))
                FitText(loc("Fine-tune"), ink, 11.sp)
            } else Spacer(Modifier.height(26.dp))
        }
        // iOS 1.5 13: with two or more effects on, each shows its number in the order
        if (badge != null) {
            val says = cz.krechler.bombocut.app.locf("Number %lld in the order", badge)
            Text("$badge", color = Color.Black, fontWeight = FontWeight.Black, fontSize = 12.sp, lineHeight = 22.sp,
                 textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.align(Alignment.TopStart).padding(10.dp).size(22.dp).background(Theme.accent, androidx.compose.foundation.shape.CircleShape)
                     .semantics { contentDescription = says })
        }
        if (liked != null && toggleLike != null) {
            LikeHeart(liked, loc(like), Modifier.align(Alignment.TopEnd), toggleLike)
            androidx.compose.material3.DropdownMenu(menu, { menu = false }) {
                androidx.compose.material3.DropdownMenuItem({ Text(loc(like)) }, { menu = false; toggleLike() }, leadingIcon = {
                    androidx.compose.material3.Icon(if (liked) androidx.compose.material.icons.Icons.Filled.HeartBroken else androidx.compose.material.icons.Icons.Filled.FavoriteBorder, null)
                })
            }
        }
    }
}

/** A grid of library tiles, `columns` across (iOS Device.grid(3)). */
@Composable
fun <T> LibraryGrid(items: List<T>, columns: Int = 3, tile: @Composable (T, Modifier) -> Unit) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        for (row in items.chunked(columns)) Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
            for (it in row) tile(it, Modifier.weight(1f))
            repeat(columns - row.size) { Spacer(Modifier.weight(1f)) }
        }
    }
}

/** The top of a details page (iOS AdjustHeader): back to the library and the name of what is adjusted. */
@Composable
fun AdjustHeader(title: String, back: () -> Unit) {
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
        Text("\u2039", color = Color.White, fontWeight = FontWeight.Black, fontSize = 22.sp, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
             modifier = Modifier.size(36.dp).background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50)).clickable(onClick = back))
        Text(loc(title), color = Color.White, fontWeight = FontWeight.Black)
    }
}

/** The transition at cut k between two clips (iOS cutEditor): Length on top, the library, or a look's details. */
@Composable
private fun CutEditor(model: EditorModel, k: Int, title: Boolean, adjusting: Boolean, setAdjusting: (Boolean) -> Unit) {
    val cut = model.project.clips[k + 1].cut
    val style = cut?.style
    val current = cut?.kind ?: cz.krechler.bombocut.model.MotionAnim.none
    if (adjusting && style != null) {
        AdjustHeader(style.kind.title) { setAdjusting(false) }
        // the look's own settings (iOS CutStyleControls)
        CutStyleControls(style, live = { n -> model.tryCut { model.setCutStyleSettings(k, n) } }) { n -> model.cutDone(k) { model.setCutStyleSettings(k, n) } }
        return
    }
    if (adjusting && cut != null && cut.moves) {
        // a zoom, slide or pop (iOS TRANS-00 cutEditor): how snappy the move is and its motion blur
        AdjustHeader(if (current == cz.krechler.bombocut.model.MotionAnim.fade) "Crossfade" else current.title) { setAdjusting(false) }
        CutMotionSlider("Snappiness", cut.snapAmount, 0.0..1.0, { "${Math.round(it * 100)}" }, cz.krechler.bombocut.model.CutTransition.defaultSnap,
                        { model.tryCut { model.setCutMotion(k, snap = it) } }) {
            model.cutDone(k) { model.setCutMotion(k, snap = it) }
        }
        CutMotionSlider("Motion blur", cut.shutterAngle, 0.0..360.0, { "${Math.round(it)}°" }, cz.krechler.bombocut.model.CutTransition.defaultShutter,
                        { model.tryCut { model.setCutMotion(k, shutter = Math.round(it).toDouble()) } }) {
            model.cutDone(k) { model.setCutMotion(k, shutter = Math.round(it).toDouble()) }
        }
        return
    }
    if (title) Text(loc("Transition"), color = Color.White, fontWeight = FontWeight.Black)
    if (cut != null) {
        val maxLen = model.maxCutDuration(k)
        val range = if (current == cz.krechler.bombocut.model.MotionAnim.smooth && style == null) 0.04..maxOf(0.08, minOf(0.6, maxLen))
                    else 0.1..maxOf(0.2, minOf(3.0, maxLen))
        var len by remember(k, cut.duration) { mutableStateOf(cut.duration) }
        Column(Modifier.helperAnchor(HelperAnchor.panelTransitionLength), verticalArrangement = Arrangement.spacedBy(16.dp)) {
        Row {
            Text(loc("Length"), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(cz.krechler.bombocut.app.fmt(if (current == cz.krechler.bombocut.model.MotionAnim.smooth) "%.2f s" else "%.1f s", len), color = Color.White, fontWeight = FontWeight.Bold)
        }
        val usual = if (current == cz.krechler.bombocut.model.MotionAnim.smooth) 0.2 else cz.krechler.bombocut.model.Defaults.transitionLength
        SliderReset({ model.cutDone(k) { model.setCutDuration(k, usual) } }) {
            BSlider(len.coerceIn(range), range, { len = it; model.tryCut { model.setCutDuration(k, it) } }, { model.cutDone(k) { model.setCutDuration(k, len) } })
        }
        }
    }
    // the plain kinds (the moving ones with Fine-tune for snappiness and motion blur), then the 1.4 looks
    // Favorites, All and the categories on top (iOS 1.4 31); None always first
    val items = transitionTiles.filter { it != cz.krechler.bombocut.model.MotionAnim.none }
    LibraryShelfView(cz.krechler.bombocut.model.LibraryShelf.Library.transitions,
                     cz.krechler.bombocut.model.LibraryShelf.used(cz.krechler.bombocut.model.LibraryShelf.transitionCategories, items.map { cz.krechler.bombocut.model.LibraryShelf.transitionCategories(it) }),
                     "No favorites yet. Tap the heart on a transition (or hold it) to keep it here, in every project.") { shelf, favorites, toggle ->
    val shown = listOf<Any>(cz.krechler.bombocut.model.MotionAnim.none) + cz.krechler.bombocut.model.LibraryShelf.filter(items, shelf, favorites,
        { cz.krechler.bombocut.model.LibraryShelf.transitionID(it) }, { cz.krechler.bombocut.model.LibraryShelf.transitionCategories(it) })
    Column(Modifier.helperAnchor(HelperAnchor.panelTransitions)
        .helperAnchor(HelperAnchor.panelTransitionOn, on = current != cz.krechler.bombocut.model.MotionAnim.none || style != null)) { LibraryGrid(shown) { t, mod ->
        val fid = cz.krechler.bombocut.model.LibraryShelf.transitionID(t)
        val like = if (t == cz.krechler.bombocut.model.MotionAnim.none) null else fid in favorites
        val heart: (() -> Unit)? = if (like == null) null else { { toggle(fid) } }
        when (t) {
            is cz.krechler.bombocut.model.MotionAnim ->
                LibraryTile(if (t == cz.krechler.bombocut.model.MotionAnim.fade) "Crossfade" else t.title, model.transitionTileOn(k, t),
                            mod, pick = { model.setCutTransition(k, t); if (t != cz.krechler.bombocut.model.MotionAnim.none) model.previewCut(k) },
                            adjust = if (cz.krechler.bombocut.model.CutTransition(kind = t).moves) {
                                { if (!model.transitionTileOn(k, t)) model.setCutTransition(k, t); setAdjusting(true); model.previewCut(k) }
                            } else null, liked = like, toggleLike = heart)
            is cz.krechler.bombocut.model.CutStyleKind ->
                LibraryTile(t.title, model.transitionTileOn(k, t), mod, pick = { model.setCutStyle(k, t); model.previewCut(k) },
                            adjust = { model.setCutStyle(k, t); setAdjusting(true); model.previewCut(k) }, liked = like, toggleLike = heart)
        }
    } }
    }
    // iOS 25b: the same transition on every cut, or on the cuts picked in the timeline
    if (cut != null && model.project.clips.size > 2) {
        val close = LocalClosePanel.current
        Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 12.sp)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            Text(loc("All cuts"), color = Color.White, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.weight(1f).background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { model.applyCutToAll(k) }.padding(vertical = 10.dp))
            Text(loc("Pick cuts"), color = Color.White, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.weight(1f).background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { model.startCutPick(k); close() }.padding(vertical = 10.dp))
        }
    }
}

/** The transition at cut k, ready for other cuts: a cut is the clip after it (the first clip has no cut in front). */
private fun EditorModel.cutPick(k: Int): ApplyPick? {
    val src = project.clips.getOrNull(k + 1) ?: return null
    val c = src.cut ?: return null
    return ApplyPick(src.id, emptySet(), copy = { it.copy(cut = c) }, can = { it != project.clips.firstOrNull()?.id },
                     hintText = "Tap the cuts between clips", cuts = true)
}

/**
 * Pick cuts (iOS 1.4.1): taps on the dashed boxes at the cuts choose them, each gets the transition at cut k (look and
 * length included). ✓ applies.
 */
fun EditorModel.startCutPick(k: Int) { cutPick(k)?.let { applyPick = it } }

/** A Fine-tune slider of a move with its value and a tap on the value to go back to `reset` (iOS motionSlider). */
@Composable
private fun CutMotionSlider(label: String, value: Double, range: ClosedFloatingPointRange<Double>, text: (Double) -> String, reset: Double,
                            live: (Double) -> Unit = {}, done: (Double) -> Unit) {
    var v by remember(label, value) { mutableStateOf(value) }
    Row {
        Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
        Text(text(v), color = Color.White, fontWeight = FontWeight.Bold, modifier = Modifier.clickable { v = reset; done(reset) })
    }
    SliderReset({ v = reset; done(reset) }) { BSlider(v.coerceIn(range), range, { v = it; live(it) }, { done(v) }) }
}

/** Snappiness or motion blur of the move at cut k (iOS cutMotionChanged). */
fun EditorModel.setCutMotion(k: Int, snap: Double? = null, shutter: Double? = null) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val old = project.clips[k + 1].cut ?: return
    val n = old.copy(snap = snap ?: old.snap, shutter = shutter ?: old.shutter)
    if (n == old) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = n) }) }
}

/** The transition at cut k on every cut (iOS applyCutToAll). */
fun EditorModel.applyCutToAll(k: Int): ApplyOutcome? = cutPick(k)?.let { runApply(everyone(it)) }

/** The transition library in order (iOS cutEditor): the plain kinds, then the looks (only those have Fine-tune here). */
val transitionTiles: List<Any> get() = cz.krechler.bombocut.model.MotionAnim.transitions + cz.krechler.bombocut.model.CutStyleKind.offered

/** Whether tile `t` (a MotionAnim or a CutStyleKind) is the transition at cut k (a plain cut: None). */
fun EditorModel.transitionTileOn(k: Int, t: Any): Boolean {
    val cut = project.clips.getOrNull(k + 1)?.cut
    return when (t) {
        is cz.krechler.bombocut.model.CutStyleKind -> cut?.style?.kind == t
        is cz.krechler.bombocut.model.MotionAnim -> if (cut == null) t == cz.krechler.bombocut.model.MotionAnim.none else cut.style == null && cut.kind == t
        else -> false
    }
}

// MARK: Background (iOS BackgroundSheet): the color of the empty space around and behind the clips

fun EditorModel.setBackground(rgb: List<Double>?) {
    val v = rgb?.takeIf { it != listOf(0.0, 0.0, 0.0) }
    if (project.background == v) return
    mutate { it.copy(background = v) }
}

@Composable
fun BackgroundSheet(model: EditorModel) {
    val cur = model.project.background ?: listOf(0.0, 0.0, 0.0)
    Text(loc("Background"), color = Color.White, fontWeight = FontWeight.Black, fontSize = 18.sp)
    Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
    // a few colors (iOS: the same swatches as everywhere, any color from the bubble)
    Swatches(cz.krechler.bombocut.model.RGBA(cur[0], cur[1], cur[2])) { c -> model.setBackground(listOf(c.r, c.g, c.b)) }
    Text(loc("Shows wherever no clip covers the frame: borders, moved or smaller clips, and behind transitions."), color = Theme.muted, fontSize = 13.sp, fontWeight = FontWeight.SemiBold)
}

/** What the filter tiles show (iOS filterSourceFrame): a file and its time (null: a picture), for a clip, a picture
 *  or video layer, or a Stack (the clip under the playhead). */
fun EditorModel.filterSource(): Pair<String, Double?>? {
    val now = currentTime
    val under = project.clipStarts.indexOfLast { it <= now }.takeIf { it >= 0 }
    selectedOverlay?.let { o ->
        when (val k = o.kind) {
            is cz.krechler.bombocut.model.OverlayKind.Image -> return k.file to null
            is cz.krechler.bombocut.model.OverlayKind.Video -> return k.file to o.sourceTime(now)
            // what it changes: the clip under the playhead (iOS)
            cz.krechler.bombocut.model.OverlayKind.Adjustment -> {}
            else -> return null
        }
    }
    val i = selectedIndex ?: (if (selectedStackID != null || selectedOverlay?.kind is cz.krechler.bombocut.model.OverlayKind.Adjustment) under else null) ?: return null
    val c = project.clips.getOrNull(i) ?: return null
    if (c.stack != null && c.stack.isNotEmpty() && c.mediaFile.isEmpty()) return null
    if (c.still) return c.mediaFile to 0.0   // a picture clip is a short video of it (StillVideo)
    val local = (now - project.clipStarts[i]).coerceIn(0.0, maxOf(0.0, c.duration - 0.01))
    return c.mediaFile to c.retime.source(local)
}

/** A small frame (about 240 px) of a video at `time`, or of a picture (time null). */
fun filterFrame(file: String, time: Double?): android.graphics.Bitmap? = runCatching {
    val path = cz.krechler.bombocut.model.Paths.mediaFile(file).path
    if (time == null) {
        val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
        android.graphics.BitmapFactory.decodeFile(path, o)
        var sample = 1
        while (maxOf(o.outWidth, o.outHeight) / (sample * 2) >= 240) sample *= 2
        android.graphics.BitmapFactory.decodeFile(path, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })
            ?.copy(android.graphics.Bitmap.Config.ARGB_8888, false)
    } else {
        val r = android.media.MediaMetadataRetriever()
        try {
            r.setDataSource(path)
            r.getScaledFrameAtTime((time * 1_000_000).toLong(), android.media.MediaMetadataRetriever.OPTION_CLOSEST_SYNC, 240, 240)
                ?.copy(android.graphics.Bitmap.Config.ARGB_8888, false)
        } finally { r.release() }
    }
}.getOrNull()

// MARK: Filters (iOS FiltersSheet, compact): the built-in looks, after Adjust, with their strength

@Composable
fun FiltersSheet(model: EditorModel) {
    if (!model.hasFilterTarget) return
    val cur = model.editedFilter
    // the picked thing's picture at the playhead, small, for the tiles (iOS filterSourceFrame)
    // read when the selection changes, not on every playhead tick (iOS .task(id: the selection))
    val source = remember(model.selectedClipID, model.selectedStackID, model.selectedOverlayID) { model.filterSource() }
    val frame by androidx.compose.runtime.produceState<android.graphics.Bitmap?>(null, source) {
        value = source?.let { (file, time) -> kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.IO) { filterFrame(file, time) } }
    }
    Text(loc("Filters"), color = Color.White, fontWeight = FontWeight.Black)
    // iOS grid: 3 across the whole width, each look on a panel card, the picked one a lime card
    androidx.compose.foundation.layout.BoxWithConstraints(Modifier.fillMaxWidth()) {
        val tileW = (maxWidth - 18.dp) / 3   // a hair under a third, so rounding never wraps the third tile
        @Composable
        fun card(name: String, id: String?, lit: Boolean) {
            // the picture through the look (iOS), else a small warm-to-cool strip through it
            val tile by androidx.compose.runtime.produceState<android.graphics.Bitmap?>(null, frame, id) {
                value = frame?.let { f -> kotlinx.coroutines.withContext(kotlinx.coroutines.Dispatchers.Default) {
                    if (id == null) f else runCatching { cz.krechler.bombocut.engine.LookLut.picture(f, cz.krechler.bombocut.model.Effects(), cz.krechler.bombocut.model.LookFilter(id)) ?: f }.getOrNull()
                } }
            }
            Column(Modifier.width(tileW).background(if (lit) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
                    .clickable { model.setFilter(id?.let { cz.krechler.bombocut.model.LookFilter(it, strength = cur?.strength ?: 1.0) }) }
                    .padding(5.dp), horizontalAlignment = Alignment.CenterHorizontally) {
                val pic = tile
                val sq = Modifier.fillMaxWidth().aspectRatio(1f).clip(androidx.compose.foundation.shape.RoundedCornerShape(9.dp))
                if (pic != null) androidx.compose.foundation.Image(pic.asImageBitmap(), null, contentScale = androidx.compose.ui.layout.ContentScale.Crop, modifier = sq)
                else androidx.compose.foundation.Canvas(sq) {
                    val steps = 12
                    for (k in 0 until steps) {
                        val u = k / (steps - 1.0)
                        val src = doubleArrayOf(0.85 - 0.6 * u, 0.55, 0.3 + 0.6 * u)
                        val c = if (id == null) src else cz.krechler.bombocut.model.LUTLibrary.cube(id)?.apply(src) ?: cz.krechler.bombocut.model.FilterLooks.apply(id, src)
                        drawRect(Color(c[0].toFloat().coerceIn(0f, 1f), c[1].toFloat().coerceIn(0f, 1f), c[2].toFloat().coerceIn(0f, 1f)),
                                 androidx.compose.ui.geometry.Offset(size.width * k / steps, 0f),
                                 androidx.compose.ui.geometry.Size(size.width / steps + 1, size.height))
                    }
                }
                Text(loc(name), color = if (lit) Color.Black else Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold, maxLines = 1,
                     overflow = androidx.compose.ui.text.style.TextOverflow.Ellipsis, modifier = Modifier.padding(top = 5.dp))
            }
        }
        Column(verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
            androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp),
                verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
                card("None", null, cur == null)
                for (f in cz.krechler.bombocut.model.FilterLibrary.builtIn) card(f.name, f.id, cur?.id == f.id)
            }
            // the looks for log footage, Apple Log and Sony S-Log3, pictures too (iOS gallery tab LOG)
            Text("LOG", color = Theme.muted, fontWeight = FontWeight.Bold)
            androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp),
                verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
                for (f in cz.krechler.bombocut.model.FilterLibrary.log) card(f.name, f.id, cur?.id == f.id)
            }
            Text(loc("Log filters are for iPhone clips shot in ProRes Log (Apple Log). S-Log3 filters are for Sony cameras: the first three for S-Log3 with S-Gamut3.Cine, S-Gamut3 Neutral for S-Log3 with S-Gamut3. They turn the flat log picture into a finished one, on other clips they look too dark and contrasty."),
                 color = Theme.muted, fontSize = 12.sp, fontWeight = FontWeight.SemiBold)
        }
    }
    // your own looks, saved from Adjust (iOS Mine): a copy of the look travels with the clip
    cz.krechler.bombocut.model.MyFilterStore.version
    val saved = cz.krechler.bombocut.model.MyFilterStore.load()
    if (saved.isNotEmpty()) {
        Text(loc("Mine"), color = Theme.muted, fontWeight = FontWeight.Bold)
        androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp),
            verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
            for (f in saved) {
                val on = cur?.id == f.id
                Text(f.name, color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                     modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                         .clickable { model.setFilter(cz.krechler.bombocut.model.LookFilter(f.id, strength = cur?.strength ?: 1.0, own = f)) }
                         .padding(horizontal = 12.dp, vertical = 7.dp))
            }
        }
    }
    val context = androidx.compose.ui.platform.LocalContext.current
    var mine by remember { mutableStateOf(cz.krechler.bombocut.model.LUTLibrary.files()) }
    val pickLut = androidx.activity.compose.rememberLauncherForActivityResult(androidx.activity.result.contract.ActivityResultContracts.OpenDocument()) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        val name = runCatching {
            context.contentResolver.query(uri, arrayOf(android.provider.OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c -> if (c.moveToFirst()) c.getString(0) else null }
        }.getOrNull() ?: "LUT.cube"
        val text = runCatching { context.contentResolver.openInputStream(uri)?.use { it.bufferedReader().readText() } }.getOrNull()
        val added = text?.let { cz.krechler.bombocut.model.LUTLibrary.add(name, it) }
        if (added == null) android.widget.Toast.makeText(context, loc("This file isn't a LUT."), android.widget.Toast.LENGTH_SHORT).show()
        else { mine = cz.krechler.bombocut.model.LUTLibrary.files(); model.setFilter(cz.krechler.bombocut.model.LookFilter(cz.krechler.bombocut.model.LUTLibrary.lutID(added))) }
    }
    Text(loc("My LUTs"), color = Theme.muted, fontWeight = FontWeight.Bold)
    androidx.compose.foundation.layout.FlowRow(horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp),
        verticalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
        for (file in mine) {
            val id = cz.krechler.bombocut.model.LUTLibrary.lutID(file)
            val on = cur?.id == id
            Text(cz.krechler.bombocut.model.LUTLibrary.title(file), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
                 modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                     .clickable { model.setFilter(cz.krechler.bombocut.model.LookFilter(id, strength = cur?.strength ?: 1.0)) }
                     .padding(horizontal = 12.dp, vertical = 7.dp))
        }
        Text("+ " + loc("Add LUT"), color = Theme.accent, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                 .clickable { pickLut.launch(arrayOf("*/*")) }.padding(horizontal = 12.dp, vertical = 7.dp))
    }
    // the filter's own menu (iOS FilterAdjustMenu): strength, your saved filter's sliders or the film effects it comes with
    if (cur != null) FilterAdjust(model, cur)
    // a filter is on, or none is and something else has one: then Apply to takes it off there (iOS 1.4.1)
    if (cur != null || model.othersHaveFilter) ApplyAllRow(model, ApplyKind.filter)
    CrossCopyRow(model, cz.krechler.bombocut.model.CopyProp.filter)
}

// MARK: In / out animation of a text or layer (iOS AnimEditor in OverlaySheet's Transition tab)

@Composable
fun AnimEditor(anim: cz.krechler.bombocut.model.AnimPair, maxLength: Double, set: (cz.krechler.bombocut.model.AnimPair) -> Unit,
               choices: List<cz.krechler.bombocut.model.MotionAnim> = cz.krechler.bombocut.model.MotionAnim.animations,
               /** true: only the way in, false: only the way out (iOS AnimEditor `only`), null: both. */
               only: Boolean? = null,
               /** Plays the animation once after a pick or a length change (iOS AnimEditor preview); true: the way in. */
               preview: ((Boolean) -> Unit)? = null) {
    @Composable
    fun row(title: String, current: cz.krechler.bombocut.model.MotionAnim, duration: Double,
            pick: (cz.krechler.bombocut.model.MotionAnim) -> Unit, dur: (Double) -> Unit) {
        val isIn = title == "In"
        Row {
            Text(loc(title), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            if (current != cz.krechler.bombocut.model.MotionAnim.none) Text(cz.krechler.bombocut.app.fmt("%.1fs", duration), color = Color.White, fontWeight = FontWeight.Bold)
        }
        Row(Modifier.horizontalScroll(androidx.compose.foundation.rememberScrollState()),
            horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)) {
            for (a in choices) {
                val on = current == a
                Box(Modifier.size(72.dp, 48.dp).background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(12.dp))
                        .clickable { pick(a); preview?.invoke(isIn) }, contentAlignment = Alignment.Center) {
                    Text(loc(a.title), color = if (on) Color.Black else Color.White, fontSize = 11.sp, fontWeight = FontWeight.Bold,
                         maxLines = 2, textAlign = androidx.compose.ui.text.style.TextAlign.Center)
                }
            }
        }
        if (current != cz.krechler.bombocut.model.MotionAnim.none) {
            var d by remember(duration) { mutableStateOf(duration) }
            BSlider(d, 0.1..maxOf(0.2, minOf(2.0, maxLength / 2)), { d = it }, { dur(d); preview?.invoke(isIn) })
        }
    }
    if (only != false) row("In", anim.inAnim, anim.inDur, { set(anim.copy(inAnim = it)) }, { set(anim.copy(inDur = it)) })
    if (only != true) row("Out", anim.outAnim, anim.outDur, { set(anim.copy(outAnim = it)) }, { set(anim.copy(outDur = it)) })
}

@Composable
fun LayerAnimSheet(model: EditorModel) {
    val o = model.selectedOverlay ?: return
    Text(loc("Transition"), color = Color.White, fontWeight = FontWeight.Black)
    AnimEditor(o.anim, o.duration, { a -> model.changeOverlay(o.id) { it.copy(anim = a) } }, preview = { model.previewOverlayAnim() })
}


// MARK: Crop: what is cropped and where it shows (its panel: CropPanel.kt, on the preview: CropTools.kt, CurveEditor.kt)

/** From the cropped picture (0..1 from its top left) to the canvas (fractions from the middle, y down) under the
 *  playhead, mirror included; null while the playhead is off it. */
val EditorModel.cropMap: DoubleArray?
    get() {
        val m = selectedStack?.let { st -> stackLocal ?: return null; pictureMap { x, y -> stackPoint(st, x, y) } }
            ?: cropLayer?.let { o ->
                if (currentTime < o.start - 0.01 || currentTime >= o.end) return null
                pictureMap { x, y -> layerPoint(o, x, y) }
            }
            ?: selectedIndex?.let { cz.krechler.bombocut.model.ClipMap.map(project.clips[it], selectedSource ?: return null, project.canvas.aspect) }
            ?: return null
        val c = editedCrop ?: return m
        return cz.krechler.bombocut.model.ClipMap.times(m, doubleArrayOf(if (c.flipX) -1.0 else 1.0, 0.0, if (c.flipX) 1.0 else 0.0,
                                                                          0.0, if (c.flipY) -1.0 else 1.0, if (c.flipY) 1.0 else 0.0))
    }

/** The map whose inverse is `back` (a canvas spot 0..1 to the picture's), both plain moves, turns and zooms. */
private fun pictureMap(back: (Double, Double) -> Pair<Double, Double>): DoubleArray? {
    val o = back(0.5, 0.5); val x = back(1.5, 0.5); val y = back(0.5, 1.5)
    return cz.krechler.bombocut.model.ClipMap.inverse(doubleArrayOf(x.first - o.first, y.first - o.first, o.first,
                                                                     x.second - o.second, y.second - o.second, o.second))
}

/** The picked picture or video layer, when Crop works on it (iOS: a layer's own crop). */
val EditorModel.cropLayer: cz.krechler.bombocut.model.Overlay? get() = selectedOverlay?.takeIf { it.isMedia }

/** The crop the controls show: the picked layer's or clip's. */
val EditorModel.editedCrop: cz.krechler.bombocut.model.CropRect?
    get() = editedCrop(project)

/** The same in `p` (the project, or the change under the finger); with keyframes the crop at the playhead. A shape that
 *  cuts nothing yet (a curve with its first points) is what the keyframe there holds. */
fun EditorModel.editedCrop(p: cz.krechler.bombocut.model.Project): cz.krechler.bombocut.model.CropRect? {
    selectedStack?.let { s ->
        val l = stackLocal ?: 0.0
        return p.stacks.firstOrNull { it.id == s.id }?.let { st -> st.cropAt(l) ?: st.keyframes.firstOrNull { kotlin.math.abs(it.t - l) < 0.025 }?.crop }
    }
    cropLayer?.let { o -> return p.overlays.firstOrNull { it.id == o.id }?.let { l -> l.cropAt(currentTime) ?: l.keyIndex(currentTime)?.let { l.keys[it].crop } } }
    return selectedIndex?.let { p.clips.getOrNull(it)?.let { c ->
        val s = selectedSource ?: c.inPoint; val rt = c.retime; val here = rt.local(s)
        c.cropAt(s) ?: c.keyframes.firstOrNull { kotlin.math.abs(rt.local(it.t) - here) < 0.025 }?.crop
    } }
}

/** A canvas spot (0..1 from the top left) on layer `o`'s own picture (0..1), through where it shows at the playhead. */
fun EditorModel.layerPoint(o: cz.krechler.bombocut.model.Overlay, x: Double, y: Double): Pair<Double, Double> {
    val A = project.canvas.aspect
    val (tr, _) = project.drawnPose(o, currentTime)
    val (bw, bh) = o.baseFraction(A)
    val dx = (x - 0.5 - tr.x) * A; val dy = y - 0.5 - tr.y
    val c = kotlin.math.cos(-tr.rotation); val s = kotlin.math.sin(-tr.rotation)
    val k = maxOf(tr.scale, 1e-6)
    val lx = (c * dx - s * dy) / k; val ly = (s * dx + c * dy) / k
    return lx / (bw * A) + 0.5 to ly / bh + 0.5
}

/** A canvas spot (0..1 from the top left) on Stack `st`'s own picture (the canvas before its placement). */
fun EditorModel.stackPoint(st: cz.krechler.bombocut.model.ClipStack, x: Double, y: Double): Pair<Double, Double> {
    val A = project.canvas.aspect
    val tr = st.look(stackLocal ?: 0.0).transform
    val dx = (x - 0.5 - tr.x) * A; val dy = y - 0.5 - tr.y
    val c = kotlin.math.cos(-tr.rotation); val s = kotlin.math.sin(-tr.rotation)
    val k = maxOf(tr.scale, 1e-6)
    return (c * dx - s * dy) / k / A + 0.5 to (s * dx + c * dy) / k + 0.5
}

/** A crop change in `p` on what is picked, at the playhead (with keyframes: on the keyframe there, or a new one). */
fun EditorModel.cropChanged(p: cz.krechler.bombocut.model.Project,
                            change: (cz.krechler.bombocut.model.CropRect) -> cz.krechler.bombocut.model.CropRect): cz.krechler.bombocut.model.Project {
    // a Stack: the crop of its whole picture (iOS stack.crop)
    selectedStack?.let { s -> val l = stackLocal ?: 0.0; return p.copy(stacks = p.stacks.map { if (it.id == s.id) it.editCrop(l, change) else it }) }
    cropLayer?.let { o -> return p.copy(overlays = p.overlays.map { if (it.id == o.id) it.editCrop(currentTime, change) else it }) }
    val i = selectedIndex ?: return p
    return p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].editCrop(selectedSource ?: it[i].inPoint, change) })
}

fun EditorModel.setCrop(change: (cz.krechler.bombocut.model.CropRect) -> cz.krechler.bombocut.model.CropRect) {
    val now = editedCrop ?: cz.krechler.bombocut.model.CropRect()
    if (change(now) == now) return
    mutate { p -> cropChanged(p, change) }
}

// MARK: Slip: the footage slides inside the clip or sound, same place, same length (the finger's part: SlipMode.kt)

val EditorModel.canSlip: Boolean
    get() {
        selectedAudio?.let { return it.sourceDuration - it.duration * it.speed > 0.05 }
        // a video layer (iOS: Slip on a video overlay)
        selectedOverlay?.let { o -> return slipRoom(o) > 0.05 }
        val i = selectedIndex ?: return false
        val c = project.clips[i]
        return !c.still && c.sourceDuration - (c.outPoint - c.inPoint) > 0.05
    }

/** How far a video layer's footage can slide (0 for other layers and curved speed). */
fun slipRoom(o: cz.krechler.bombocut.model.Overlay): Double {
    val v = o.kind as? cz.krechler.bombocut.model.OverlayKind.Video ?: return 0.0
    if (o.isCurved) return 0.0
    return maxOf(0.0, v.sourceDuration - o.duration * o.speed)
}

/** The picked clip's footage starts at source second `newIn` (keyframes stay on their footage); one undo step. */
fun EditorModel.slipTo(newIn: Double) {
    selectedOverlay?.let { o ->
        val v = o.kind as? cz.krechler.bombocut.model.OverlayKind.Video ?: return
        val n = newIn.coerceIn(0.0, slipRoom(o))
        if (kotlin.math.abs(n - v.inPoint) > 1e-6) changeOverlay(o.id) { it.copy(kind = v.copy(inPoint = n)) }
        return
    }
    selectedAudio?.let { a ->
        val most = maxOf(0.0, a.sourceDuration - a.duration * a.speed)
        changeAudio(a.id) { it.copy(inPoint = newIn.coerceIn(0.0, most)) }
        return
    }
    val i = selectedIndex ?: return
    val c = project.clips[i]
    val len = c.outPoint - c.inPoint
    val n = newIn.coerceIn(0.0, maxOf(0.0, c.sourceDuration - len))
    val shift = n - c.inPoint
    if (kotlin.math.abs(shift) < 1e-6) return
    mutate { p ->
        p.copy(clips = p.clips.toMutableList().also {
            val moved = c.copy(inPoint = n, outPoint = n + len, keyframes = c.keyframes.map { k -> k.copy(t = k.t + shift) })
            it[i] = if (c.hasCurve && c.sticksCurve) moved.copy(speedCurve = moved.stuckCurve(c)) else moved
        })
    }
}

fun EditorModel.setCutStyleSettings(k: Int, st: cz.krechler.bombocut.model.CutStyle) {
    if (k < 0 || k + 1 >= project.clips.size) return
    val cut = project.clips[k + 1].cut ?: return
    if (cut.style == st) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k + 1] = it[k + 1].copy(cut = cut.copy(style = st)) }) }
}

@Composable
fun CutStyleControls(st: cz.krechler.bombocut.model.CutStyle, live: (cz.krechler.bombocut.model.CutStyle) -> Unit, done: (cz.krechler.bombocut.model.CutStyle) -> Unit) {
    // a slider that still moves only shows its change (`live`), the lifted finger and every tap save it (`done`)
    val moving = remember { booleanArrayOf(false) }
    val set = { n: cz.krechler.bombocut.model.CutStyle -> if (moving[0]) live(n) else done(n) }
    @Composable
    fun slider(label: String, value: Double, range: ClosedFloatingPointRange<Double> = 0.0..1.0, degrees: Boolean = false, done: (Double) -> Unit) {
        var v by remember(label, value) { mutableStateOf(value) }
        Row {
            Text(loc(label), color = Theme.muted, fontWeight = FontWeight.Bold, modifier = Modifier.weight(1f))
            Text(if (degrees) "${Math.round(v)}°" else "${Math.round(v * 100)}", color = Color.White, fontWeight = FontWeight.Bold)
        }
        BSlider(v.coerceIn(range), range, { v = it; moving[0] = true; done(it); moving[0] = false }, { done(v) })
    }
    @Composable
    fun pill(label: String, on: Boolean, tap: () -> Unit) {
        Text(loc(label), color = if (on) Color.Black else Color.White, fontWeight = FontWeight.Bold,
             modifier = Modifier.background(if (on) Theme.accent else Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(50))
                 .clickable(onClick = tap).padding(horizontal = 12.dp, vertical = 7.dp))
    }
    val gap = androidx.compose.foundation.layout.Arrangement.spacedBy(8.dp)
    when (st.kind) {
        cz.krechler.bombocut.model.CutStyleKind.flash -> {
            val f = st.flashSettings
            Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
            Swatches(f.color) { c -> set(st.copy(flash = f.copy(color = c))) }
            slider("Intensity", f.intensity) { set(st.copy(flash = f.copy(intensity = it))) }
            slider("Glow", f.glow) { set(st.copy(flash = f.copy(glow = it))) }
        }
        cz.krechler.bombocut.model.CutStyleKind.shake -> {
            val sh = st.shakeSettings
            slider("Intensity", sh.intensity) { set(st.copy(shake = sh.copy(intensity = it))) }
            slider("Speed", sh.frequency) { set(st.copy(shake = sh.copy(frequency = it))) }
            slider("Rotation", sh.rotation) { set(st.copy(shake = sh.copy(rotation = it))) }
            Row(horizontalArrangement = gap) { pill("Shuffle", false) { set(st.copy(shake = sh.copy(seed = sh.seed + 1))) } }
        }
        cz.krechler.bombocut.model.CutStyleKind.lightLeak -> {
            val l = st.leakSettings
            Row(horizontalArrangement = gap) { for (pal in cz.krechler.bombocut.model.LeakPalette.entries) pill(pal.title, l.palette == pal) { set(st.copy(leak = l.copy(palette = pal))) } }
            slider("Intensity", l.intensity) { set(st.copy(leak = l.copy(intensity = it))) }
            slider("Speed", l.speed) { set(st.copy(leak = l.copy(speed = it))) }
            Row(horizontalArrangement = gap) { pill("Shuffle", false) { set(st.copy(leak = l.copy(seed = l.seed + 1))) } }
        }
        cz.krechler.bombocut.model.CutStyleKind.glitch -> {
            val g = st.glitchSettings
            slider("Block size", g.blockSize) { set(st.copy(glitch = g.copy(blockSize = it))) }
            slider("Randomness", g.randomness) { set(st.copy(glitch = g.copy(randomness = it))) }
            slider("RGB split", g.rgbSplit) { set(st.copy(glitch = g.copy(rgbSplit = it))) }
            Row(horizontalArrangement = gap) {
                pill("Flash", g.flash) { set(st.copy(glitch = g.copy(flash = !g.flash))) }
                pill("Shuffle", false) { set(st.copy(glitch = g.copy(seed = g.seed + 1))) }
            }
        }
        cz.krechler.bombocut.model.CutStyleKind.flashMask -> {
            // iOS CutStyleControls.flashMask: whose silhouette, its color and glow, how long it holds, the flash
            val f = st.flashMaskSettings
            Row(horizontalArrangement = gap) {
                for (k in cz.krechler.bombocut.model.SubjectMask.Kind.offered) pill(k.title, f.subject == k) { set(st.copy(flashMask = f.copy(subject = k))) }
            }
            Text(loc("Color"), color = Theme.muted, fontWeight = FontWeight.Bold)
            Swatches(f.color) { c -> set(st.copy(flashMask = f.copy(color = c))) }
            slider("Glow", f.glow) { set(st.copy(flashMask = f.copy(glow = it))) }
            slider("Mask hold", f.hold, 0.2..0.85) { set(st.copy(flashMask = f.copy(hold = it))) }
            slider("Mask fade in", f.fadeIn) { set(st.copy(flashMask = f.copy(fadeIn = it))) }
            Row(horizontalArrangement = gap) { pill("Pop in", f.pop) { set(st.copy(flashMask = f.copy(pop = !f.pop))) } }
            slider("Flash", f.flash) { set(st.copy(flashMask = f.copy(flash = it))) }
            slider("Flash length", f.flashLength, 0.1..1.0) { set(st.copy(flashMask = f.copy(flashLength = it))) }
        }
        cz.krechler.bombocut.model.CutStyleKind.invertFrame -> {
            // iOS CutStyleControls.invert: how long the negative shows, its soft edges, a tint
            val t = st.invertSettings
            slider("Negative length", t.hold, 0.15..1.0) { set(st.copy(invert = t.copy(hold = it))) }
            slider("Softness", t.soft) { set(st.copy(invert = t.copy(soft = it))) }
            Text(loc("Tint"), color = Theme.muted, fontWeight = FontWeight.Bold)
            Swatches(t.tint) { c -> set(st.copy(invert = t.copy(tint = c, tintAmount = if (t.tintAmount < 0.05) 0.5 else t.tintAmount))) }
            slider("Tint amount", t.tintAmount) { set(st.copy(invert = t.copy(tintAmount = it))) }
        }
        cz.krechler.bombocut.model.CutStyleKind.subjectSlideUp, cz.krechler.bombocut.model.CutStyleKind.subjectSlideDown,
        cz.krechler.bombocut.model.CutStyleKind.subjectSlideLeft, cz.krechler.bombocut.model.CutStyleKind.subjectSlideRight -> {
            // iOS CutStyleControls.slideIn: whose shape, timing, snappiness, motion blur (each direction is a transition of its own)
            val sl = st.slideInSettings
            Row(horizontalArrangement = gap) {
                for (kk in cz.krechler.bombocut.model.SubjectMask.Kind.offered) pill(kk.title, sl.subject == kk) { set(st.copy(slideIn = sl.copy(subject = kk))) }
            }
            slider("Slide time", sl.slide, 0.3..0.9) { set(st.copy(slideIn = sl.copy(slide = it))) }
            slider("Snappiness", sl.snap) { set(st.copy(slideIn = sl.copy(snap = it))) }
            slider("Motion blur", sl.shutter, 0.0..360.0, degrees = true) { set(st.copy(slideIn = sl.copy(shutter = Math.round(it).toDouble()))) }
        }
    }
    Row(horizontalArrangement = gap) { pill("Reset", false) { set(cz.krechler.bombocut.model.CutStyle.factory(st.kind)) } }
}

/** Tap picks, holding it keeps it in Favorites (iOS 1.4 31). */
@OptIn(androidx.compose.foundation.ExperimentalFoundationApi::class)
fun Modifier.androidx_combinedClickable(tap: () -> Unit, hold: () -> Unit): Modifier =
    this.then(Modifier.combinedClickable(onClick = tap, onLongClick = hold))
