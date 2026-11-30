// A Stack's own layer on the picture of its clips (iOS FrameCompositor.stackLayer): the canvas treated like a clip
// of its own whose source is that picture. Android draws it inside its clips' own passes: its placement (keyframes,
// in / out animation) goes after each clip's (ClipPicture, before a transition's roll move), its opacity with the
// clip's, its Adjust colors and filter after the clip's own (ClipColor.stack, keyframed on Stack time), so the A / B
// rolls and the layer compositor stay as they are. Its layers (iOS 1.4: texts, pictures, videos) get its placement
// and opacity (TextLayer, ClipPicture.layer).
// Not yet (iOS has them): its crop, its colors on its layers, AutoZoom, Spin, stabilization, tracking, chroma key,
// subject mask, its motion blur, film effects.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.ClipPlacement
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.Project

/** Where a Stack with a layer of its own plays: its start and end on the timeline, its colors over time. */
class StackSpan(val stack: ClipStack, val start: Double, val end: Double) {
    val length: Double get() = maxOf(end - start, 0.01)
    val filter: LookFilter? = LookColor.colorFilter(stack.filter)
    val colors = ColorTimeline(stack.keyframes, stack.effects, { t -> (t - start).coerceIn(0.0, end - start) })
    val changesColor: Boolean = !colors.isStatic || LookColor.changes(colors.fixed, filter)

    /**
     * The Stack's placement at timeline time `t` on a `cw` x `ch` canvas (canvas pixels, y down, to canvas pixels)
     * and its opacity, or null outside the Stack.
     */
    fun place(t: Double, cw: Double, ch: Double, clamp: Boolean = false): Pair<cz.krechler.bombocut.model.Affine, Double>? {
        if (!clamp && (t < start - 1e-4 || t >= end - 1e-4)) return null
        val local = (t - start).coerceIn(0.0, end - start)
        val look = stack.look(local)
        val anim = if (stack.anim.isNone) null else stack.anim.pose(local, length)
        val crop = stack.crop
        val m = ClipPlacement.animated(
            ClipPlacement.sourceToCanvas(cw, ch, false, look.transform, crop?.flipX == true, crop?.flipY == true, 1.0, cw, ch), anim, cw, ch)
        return m to look.opacity * (anim?.opacity ?: 1.0)
    }

    companion object {
        /** Layer id -> the Stack it belongs to, for Stacks that draw something (iOS OverlayStore.members). */
        fun members(project: Project): Map<java.util.UUID, StackSpan> =
            of(project).flatMap { sp -> sp.stack.layerIDs.map { it to sp } }.toMap()

        /** Clip id -> its Stack, for Stacks that draw something. */
        fun forClips(project: Project): Map<java.util.UUID, StackSpan> =
            of(project).flatMap { sp -> sp.stack.clipIDs.map { it to sp } }.toMap()

        /** The project's Stacks that draw something (closed or open: the layer stays on while it is edited). */
        fun of(project: Project): List<StackSpan> = project.stacks.filter { it.hasLayer }.mapNotNull { s ->
            project.stackTime(s)?.let { StackSpan(s, it.first, it.second) }
        }
    }
}

