// What the Adjust panel works on (iOS EditorModel adjustLook / editLook / lookEditBegan / lookEditEnded /
// resetParam / resetLookTabs / ApplyRow .adjust and .overlayAdjust): the picked Stack's look at the playhead, a
// layer's effects and opacity, or the picked clip's look at the playhead. With keyframes a change goes into the
// keyframe under the playhead, or adds one there. While a finger is on a slider the change is live (the preview
// follows) and becomes one undo step when it lets go.
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Keyframe
import cz.krechler.bombocut.model.Look
import cz.krechler.bombocut.model.LookParam
import cz.krechler.bombocut.model.LookTab
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.Project
import kotlin.math.abs

object AdjustMath {
    /** Changes a clip's look at source time `s`: its fixed look, the keyframe there, or a new keyframe (iOS applyLook). */
    fun applyLook(c: Clip, s: Double, change: (Look) -> Look): Clip {
        if (c.keyframes.isEmpty()) return c.withStaticLook(change(c.staticLook))
        val rt = c.retime
        val here = rt.local(s)
        val k = c.keyframes.indexOfFirst { abs(rt.local(it.t) - here) < 0.025 }
        if (k >= 0) return c.copy(keyframes = c.keyframes.toMutableList().also { it[k] = it[k].copy(look = change(it[k].look)) })
        return c.copy(keyframes = (c.keyframes + c.keyAt(s).let { it.copy(look = change(it.look)) }).sortedBy { it.t })
    }

    /**
     * The value is keyframed at source time `s` (iOS isKeyed / varies): there is a keyframe there and the value
     * changes between the keyframes (a single keyframe counts when it isn't neutral). Its slider handle is lime inside.
     */
    fun isKeyed(c: Clip, s: Double, p: LookParam): Boolean {
        if (c.keyframes.isEmpty()) return false
        val rt = c.retime
        val here = rt.local(s)
        val k = c.keyframes.indexOfFirst { abs(rt.local(it.t) - here) < 0.025 }
        if (k < 0) return false
        val values = c.keyframes.map { p.get(it.look) }
        if (values.size == 1) return abs(values[0] - p.neutral) > 0.0005
        return values.any { abs(it - values[k]) > 0.0005 }
    }

    /** A layer's effects (for the whole layer) and opacity (fixed, or its keyframe at `now`) changed like a look. */
    fun applyOverlay(o: Overlay, now: Double, change: (Look) -> Look): Overlay {
        val (tr, op) = o.pose(now)
        val l = change(Look(tr, op, o.effects))
        var n = o.copy(effects = l.effects)
        if (abs(l.opacity - op) > 1e-9) n = n.changePose(now) { t, _ -> t to l.opacity }
        return n
    }

    /** The reset of some tabs on a clip: its fixed look and every keyframe (the keyframes' timing stays). */
    fun resetTabs(c: Clip, tabs: List<LookTab>): Clip {
        fun r(l: Look) = tabs.fold(l) { acc, t -> t.reset(acc) }
        return c.withStaticLook(r(c.staticLook)).copy(keyframes = c.keyframes.map { it.copy(look = r(it.look)) })
    }

    /** Apply to all clips (iOS copy .adjust): the look at the playhead and the filter on every clip and its keyframes. */
    fun copyAdjust(from: Clip, look: Look, to: Clip): Clip =
        to.copy(effects = look.effects, opacity = look.opacity, filter = from.filter,
                keyframes = to.keyframes.map { it.copy(look = it.look.copy(effects = look.effects, opacity = look.opacity)) })
}

/** Something for Adjust to work on (a clip, a layer that isn't text, or a Stack). */
val EditorModel.hasAdjustTarget: Boolean
    get() = selectedStack != null || selectedOverlay?.let { it.takesFilter || it.isText } == true || selectedIndex != null

/** The picked clip's source time under the playhead in `p` (the playhead held inside the clip). */
private fun EditorModel.sourceAt(p: Project, i: Int): Double {
    val c = p.clips[i]
    return c.retime.source((currentTime - p.clipStarts[i]).coerceIn(0.0, c.duration))
}

/** What Adjust shows (the live change while a finger is on a slider). */
fun EditorModel.adjustLook(p: Project = shown): Look {
    selectedStackID?.let { id ->
        val st = p.stacks.firstOrNull { it.id == id } ?: return Look()
        val (a, b) = p.stackTime(st) ?: return st.look
        return st.look((currentTime - a).coerceIn(0.0, b - a))
    }
    selectedOverlayID?.let { id ->
        val o = p.overlays.firstOrNull { it.id == id } ?: return Look()
        val (tr, op) = o.pose(currentTime)
        return Look(tr, op, o.effects)
    }
    val i = selectedClipID?.let { id -> p.clips.indexOfFirst { it.id == id } }?.takeIf { it >= 0 } ?: return Look()
    return p.clips[i].look(sourceAt(p, i))
}

/** `p` with the picked thing's look changed at the playhead. */
fun EditorModel.withLook(p: Project, change: (Look) -> Look): Project {
    selectedStackID?.let { id ->
        return p.copy(stacks = p.stacks.map { st ->
            if (st.id != id) st else {
                val (a, b) = p.stackTime(st) ?: return@map st.withLook(change(st.look))
                st.applyLook((currentTime - a).coerceIn(0.0, b - a), change)
            }
        })
    }
    selectedOverlayID?.let { id ->
        return p.copy(overlays = p.overlays.map { if (it.id == id) AdjustMath.applyOverlay(it, currentTime, change) else it })
    }
    val i = selectedClipID?.let { id -> p.clips.indexOfFirst { it.id == id } }?.takeIf { it >= 0 } ?: return p
    return p.copy(clips = p.clips.toMutableList().also { it[i] = AdjustMath.applyLook(it[i], sourceAt(p, i), change) })
}

/** A finger lands on a slider: the playhead goes into what is adjusted, so the change is seen (iOS lookEditBegan). */
fun EditorModel.lookEditBegan() {
    selectedStack?.let { st ->
        val (a, b) = project.stackTime(st) ?: return
        if (currentTime < a || currentTime > b) currentTime = a + minOf(0.01, (b - a) / 2)
        return
    }
    selectedOverlay?.let { o ->
        if (currentTime < o.start || currentTime >= o.end) currentTime = o.start + minOf(0.05, o.duration / 2)
        return
    }
    val i = selectedIndex ?: return
    val a = project.clipStarts[i]
    if (currentTime < a - 0.001 || currentTime > a + project.clips[i].duration + 0.001) currentTime = a + 0.01
}

/** A live change (no undo step until [lookEditEnded]). */
fun EditorModel.editLook(change: (Look) -> Look) = editLive { withLook(it, change) }

fun EditorModel.lookEditEnded() = liveEnded()

/** One value back to neutral, one undo step. */
fun EditorModel.resetParam(p: LookParam) {
    val n = withLook(project) { p.set(it, p.neutral) }
    if (n != project) mutate { n }
}

/** The Adjust reset: only these tabs' values, everywhere on what is picked (fixed look and every keyframe). */
fun EditorModel.resetLookTabs(tabs: List<LookTab>) {
    fun r(l: Look) = tabs.fold(l) { acc, t -> t.reset(acc) }
    val n = selectedStackID?.let { id ->
        project.copy(stacks = project.stacks.map { st ->
            if (st.id != id) st else st.withLook(r(st.look)).copy(keyframes = st.keyframes.map { it.copy(look = r(it.look)) })
        })
    } ?: selectedOverlayID?.let { id ->
        project.copy(overlays = project.overlays.map { o -> if (o.id != id) o else o.copy(effects = r(Look(effects = o.effects)).effects) })
    } ?: selectedIndex?.let { i -> project.copy(clips = project.clips.toMutableList().also { it[i] = AdjustMath.resetTabs(it[i], tabs) }) }
    ?: return
    if (n != project) mutate { n }
}

/** How many could take Apply to (the picked one included); the row shows from two. */
val EditorModel.adjustApplyCount: Int
    get() = if (selectedOverlay != null) project.overlays.count { it.takesFilter || it.isText } else project.clips.size

/** Apply to all (iOS ApplyRow .adjust / .overlayAdjust): the picked clip's look at the playhead and its filter on
 *  every clip, or the picked layer's effects (and filter) on every picture, video and adjustment layer. */
fun EditorModel.applyAdjustAll(): ApplyOutcome? {
    selectedOverlay?.let { s -> return applyLayerAll(LayerApply.adjust) }
    return adjustPick()?.let { runApply(everyone(it)) }
}

/** The picked clip's Adjust (its look at the playhead and its filter), ready to pick clips for. */
fun EditorModel.adjustPick(): ApplyPick? {
    val src = selectedIndex?.let { project.clips[it] } ?: return null
    val look = adjustLook(project)
    return ApplyPick(src.id, emptySet(), { c -> AdjustMath.copyAdjust(src, look, c) })
}

/** One value of the picked thing's look, one undo step (Adjust without a finger on a slider). */
fun EditorModel.setLook(p: LookParam, v: Double) {
    val n = withLook(project) { p.set(it, v) }
    if (n != project) mutate { n }
}
