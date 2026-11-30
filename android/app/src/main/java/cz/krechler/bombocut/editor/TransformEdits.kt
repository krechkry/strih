// Ported from Bombocut/Editor/TransformEdits.swift and EditorModel.swift (fitClip, fitAll, resetTransform,
// sourceTime, lookAtPlayhead, keyframeAtPlayhead, toggleKeyframe, stepKeyframe, setCrop / setCropShape,
// setDesqueeze, setCanvas, setBackground): the Transform panel's edits on the selected main-track clip.
<<<<<<< HEAD
// Each edit is one undo step; the math is in model/Placement.kt. A picked Stack: the same edits on its own layer
// (its keyframes on Stack time, its picture = the whole canvas). Layers come with their panels.
=======
// Each edit is one undo step; the math is in model/Placement.kt. A picked layer (text, picture, video) is edited the
// same way (iOS TransformEdits on an overlay): its placement or its keyframe at the playhead, its crop and mirror
// (pictures and videos). Stacks: not yet.
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.Canvas
import cz.krechler.bombocut.model.ClipPlacement
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.togglingKey
import cz.krechler.bombocut.model.applyingLook
import cz.krechler.bombocut.model.fitted
import cz.krechler.bombocut.model.keyframeIndex
import cz.krechler.bombocut.model.togglingKeyframe
import cz.krechler.bombocut.model.withAnchor
import kotlin.math.abs

/** Seconds from clip i's start to the playhead (clamped to the clip). */
fun EditorModel.clipLocal(i: Int): Double =
    (currentTime - project.clipStarts[i]).coerceIn(0.0, maxOf(0.0, project.clips[i].duration))

/** Source time under the playhead for clip i (clamped to the clip). */
fun EditorModel.sourceTime(i: Int): Double = project.clips[i].retime.source(clipLocal(i))

/** The look of clip i at the playhead. */
fun EditorModel.lookAtPlayhead(i: Int) = project.clips[i].look(sourceTime(i))

/** Index of the keyframe of clip i under the playhead (within about a frame), or null. */
fun EditorModel.keyframeAtPlayhead(i: Int): Int? =
    project.clips[i].keyframeIndex(currentTime - project.clipStarts[i]).takeIf { it >= 0 }

/** The picked layer when the panel works on one (a text, a picture or a video, not an adjustment layer). */
val EditorModel.transformLayer: Overlay?
    get() = if (selectedOverlayID != null) selectedOverlay?.takeIf { !it.isAdjustment } else null

val EditorModel.playheadInSelected: Boolean
    get() {
        transformLayer?.let { return currentTime >= it.start - 0.001 && currentTime <= it.end + 0.001 }
        val i = selectedIndex ?: return false
        val start = project.clipStarts[i]
        return currentTime >= start - 0.001 && currentTime <= start + project.clips[i].duration + 0.001
    }

/** The playhead onto the selected clip, so the preview shows what the panel works on (`scrub` seeks the player). */
fun EditorModel.playheadIntoSelected(scrub: (Double) -> Unit) {
<<<<<<< HEAD
    selectedStackSpan?.let { (a, b) -> if (currentTime < a || currentTime >= b) scrub(a + 0.01); return }
    val i = selectedIndex ?: return
=======
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
    if (playheadInSelected) return
    transformLayer?.let { o ->
        scrub(if (abs(currentTime - o.start) <= abs(currentTime - o.end)) o.start + 0.01 else maxOf(o.start, o.end - 1.0 / 30))
        return
    }
    val i = selectedIndex ?: return
    val start = project.clipStarts[i]
    val end = start + project.clips[i].duration
    scrub(if (abs(currentTime - start) <= abs(currentTime - end)) start + 0.01 else maxOf(start, end - 1.0 / 30))
}

/** The placement the Transform panel shows: the selected clip's at the playhead (its keyframe there, or between). */
val EditorModel.editedTransform: ClipTransform?
<<<<<<< HEAD
    get() = selectedStackIndex?.let { stackTransformNow(it) } ?: selectedIndex?.let { lookAtPlayhead(it).transform }

/** Index of Stack k's keyframe under the playhead (within about a frame), or null (iOS stackKeyAtPlayhead). */
fun EditorModel.stackKeyAtPlayhead(k: Int): Int? {
    val here = stackLocal(k)
    return project.stacks[k].keyframes.indexOfFirst { abs(it.t - here) < 0.5 / 30 + 1e-3 }.takeIf { it >= 0 }
}

/** The playhead is on a keyframe of the selected clip (the values show lime). */
val EditorModel.transformKeyed: Boolean
    get() = selectedStackIndex?.let { stackKeyAtPlayhead(it) != null } ?: selectedIndex?.let { keyframeAtPlayhead(it) != null } ?: false

/** One change from the panel as one undo step: the fixed placement, the keyframe at the playhead or a new one there. */
fun EditorModel.setTransform(change: (ClipTransform) -> ClipTransform) {
    selectedStackIndex?.let { k ->
        val here = stackLocal(k)
        changeSelectedStack { st -> st.applyLook(here) { it.copy(transform = change(it.transform)) } }
        return
    }
=======
    get() = transformLayer?.pose(currentTime)?.first ?: if (selectedOverlayID != null) null else selectedIndex?.let { lookAtPlayhead(it).transform }

/** The playhead is on a keyframe of the selected clip (the values show lime). */
val EditorModel.transformKeyed: Boolean
    get() {
        transformLayer?.let { return it.keyIndex(currentTime) != null }
        if (selectedOverlayID != null) return false
        return selectedIndex?.let { keyframeAtPlayhead(it) != null } ?: false
    }

/** One change from the panel as one undo step: the fixed placement, the keyframe at the playhead or a new one there. */
fun EditorModel.setTransform(change: (ClipTransform) -> ClipTransform) {
    transformLayer?.let { o -> changeOverlay(o.id) { it.changePose(currentTime) { t, op -> change(t) to op } }; return }
    if (selectedOverlayID != null) return
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
    val i = selectedIndex ?: return
    val s = sourceTime(i)
    val c = project.clips[i]
    val n = c.applyingLook(s) { it.copy(transform = change(it.transform)) }
    if (n == c) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = n }) }
}

/** The picture's size before scale on a canvas of the project's shape (only proportions matter). */
private val EditorModel.unitCanvas: Pair<Double, Double>
    get() = 1000 * maxOf(project.canvas.aspect, 0.01) to 1000.0

/** Moves the anchor (fractions of the picture from its middle) without moving the picture. */
fun EditorModel.setAnchor(ax: Double, ay: Double) {
    val (cw, ch) = unitCanvas
<<<<<<< HEAD
    // a Stack's picture is the whole canvas
    if (selectedStackIndex != null) { setTransform { it.withAnchor(ax, ay, cw, ch, cw, ch) }; return }
=======
    transformLayer?.let { o ->
        val (fw, fh) = o.baseFraction(cw / ch)
        setTransform { it.withAnchor(ax, ay, fw * cw, fh * ch, cw, ch) }
        return
    }
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
    val i = selectedIndex ?: return
    val (bw, bh) = ClipPlacement.base(project.clips[i], cw, ch)
    setTransform { it.withAnchor(ax, ay, bw, bh, cw, ch) }
}

/**
 * One-shot: the clip centered, straight, and sized to fit inside (or fill) the canvas at the playhead (at its
 * start when the playhead is elsewhere).
 */
fun EditorModel.fitClip(fill: Boolean) {
    if (selectedStackIndex != null) { fitStack(fill); return }
    val i = selectedIndex ?: return
    val s = if (playheadInSelected) sourceTime(i) else project.clips[i].inPoint
    val n = project.clips[i].fitted(fill, s, project.canvas.aspect)
    if (n == project.clips[i]) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = n }) }
}

/** Fit or fill every clip at once (all their keyframes too). */
fun EditorModel.fitAll(fill: Boolean) {
    // a Stack: every clip in it (iOS stackTools' Fill menu)
    if (selectedStackIndex != null) { fitStack(fill); return }
    val a = project.canvas.aspect
    mutate { p ->
        p.copy(clips = p.clips.map { c ->
            val t = ClipTransform(scale = if (fill) ClipPlacement.fillScale(c.aspect ?: a, a) else 1.0)
            c.copy(fill = false, transform = t, keyframes = c.keyframes.map { it.copy(look = it.look.copy(transform = t)) })
        })
    }
}

/** Reset: back to the plain fitted placement at the playhead. */
fun EditorModel.resetTransform() = setTransform { ClipTransform() }

/** Diamond button: add a keyframe at the playhead, or remove the one that is there. */
fun EditorModel.toggleKeyframe() {
<<<<<<< HEAD
    selectedStackIndex?.let { k -> toggleStackKey(k); return }
    val i = selectedIndex ?: return
=======
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
    if (!playheadInSelected) return
    transformLayer?.let { o -> changeOverlay(o.id) { it.togglingKey(currentTime) }; return }
    val i = selectedIndex ?: return
    val n = project.clips[i].togglingKeyframe(currentTime - project.clipStarts[i])
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = n }) }
}

/** Timeline times of the selected clip's keyframes. */
fun EditorModel.selectedKeyframeTimes(): List<Double> {
<<<<<<< HEAD
    selectedStack?.let { st ->
        val t = project.stackTime(st) ?: return emptyList()
        return st.keyframes.map { t.first + it.t }
    }
=======
    transformLayer?.let { o -> return o.keys.map { o.start + it.t } }
    if (selectedOverlayID != null) return emptyList()
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
    val i = selectedIndex ?: return emptyList()
    val c = project.clips[i]
    val rt = c.retime
    val start = project.clipStarts[i]
    return c.keyframes.map { start + rt.local(it.t) }
}

/** The previous (-1) / next (1) keyframe's time from the playhead, or null. */
fun EditorModel.keyframeStep(dir: Int): Double? {
    val times = selectedKeyframeTimes()
    return if (dir > 0) times.firstOrNull { it > currentTime + 0.03 } else times.lastOrNull { it < currentTime - 0.03 }
}

/** iOS toggleStackKey: a keyframe of Stack k at the playhead, or the one there removed (the last keeps its look). */
fun EditorModel.toggleStackKey(k: Int) {
    if (!playheadInSelectedStack) return
    val here = stackLocal(k)
    val j = stackKeyAtPlayhead(k)
    changeSelectedStack { st ->
        if (j != null) {
            val rest = st.keyframes.toMutableList()
            val removed = rest.removeAt(j)
            if (rest.isEmpty()) st.copy(keyframes = rest).withLook(removed.look) else st.copy(keyframes = rest)
        } else {
            st.copy(keyframes = (st.keyframes + cz.krechler.bombocut.model.Keyframe(t = here, look = st.look(here))).sortedBy { it.t })
        }
    }
}

// MARK: Crop and mirror

<<<<<<< HEAD
val EditorModel.editedCrop: CropRect? get() = selectedStack?.crop ?: selectedIndex?.let { project.clips[it].crop }
=======
val EditorModel.editedCrop: CropRect?
    get() = if (selectedOverlayID != null) transformLayer?.crop else selectedIndex?.let { project.clips[it].crop }

/** The panel's Crop tab and Mirror: clips, pictures and videos (a text has neither, like iOS). */
val EditorModel.cropsSelected: Boolean
    get() = if (selectedOverlayID != null) transformLayer?.isMedia == true else selectedIndex != null
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7

fun EditorModel.setCrop(c: CropRect?) = storeCrop(if (c == null || c.isEmpty) null else c)

/** A shape change (tab, invert, mirror, reset of one shape): kept as it is, so the other shapes keep their settings. */
fun EditorModel.setCropShape(c: CropRect) = storeCrop(if (c == CropRect()) null else c)

private fun EditorModel.storeCrop(v: CropRect?) {
<<<<<<< HEAD
    if (selectedStackIndex != null) { changeSelectedStack { it.copy(crop = v) }; return }
=======
    transformLayer?.let { o -> if (o.isMedia) changeOverlay(o.id) { it.copy(crop = v) }; return }
    if (selectedOverlayID != null) return
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
    val i = selectedIndex ?: return
    if (project.clips[i].crop == v) return
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = it[i].copy(crop = v) }) }
}

// MARK: Anamorphic de-squeeze

val EditorModel.editedDesqueeze: Double?
    get() = if (selectedOverlayID != null) transformLayer?.takeIf { it.isMedia }?.let { it.desqueeze ?: 1.0 }
            else selectedIndex?.let { project.clips[it].desqueeze ?: 1.0 }

/** Anamorphic footage shown as wide as it was shot: the picture's shape becomes `d` times wider. */
fun EditorModel.setDesqueeze(d: Double) {
    val a = project.canvas.aspect
    val new: Double? = if (abs(d - 1) < 0.001) null else d
    transformLayer?.let { o ->
        if (!o.isMedia || o.desqueeze == new) return
        val native = (o.aspect ?: 1.0) / (o.desqueeze ?: 1.0)
        changeOverlay(o.id) { it.copy(desqueeze = new, aspect = native * (new ?: 1.0)) }
        return
    }
    val i = selectedIndex ?: return
    val c = project.clips[i]
    if (c.desqueeze == new) return
    val native = (c.aspect ?: a) / (c.desqueeze ?: 1.0)
    mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = c.copy(desqueeze = new, aspect = native * (new ?: 1.0)) }) }
}

// MARK: Canvas and background

fun EditorModel.setCanvas(c: Canvas) {
    if (project.canvas == c) return
    mutate { it.copy(canvas = c) }
}

/** The color of the empty space around and behind the clips (nil: black). */
fun EditorModel.setBackground(rgb: List<Double>?) {
    val v = rgb?.takeIf { it != listOf(0.0, 0.0, 0.0) }
    if (project.background == v) return
    mutate { it.copy(background = v) }
}
