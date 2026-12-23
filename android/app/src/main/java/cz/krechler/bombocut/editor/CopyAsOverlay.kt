// Copy as overlay (iOS 1.4.1 copyClipAsOverlay, liftBegin / liftMove / liftEnd): the picked clip copied as a video layer
// right above it, by the button or by swiping the clip up. The clip stays where it is, in its Stack too.
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKey
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project

/** A selected clip being swiped up: its copy on the way into the layers. `base`: the project before, no copy yet. */
data class ClipLift(val overlay: Overlay, val base: Project)

/**
 * The clip as a video overlay: the same file and the same part of it (not a render), where it sits, with what an overlay
 * can carry: placement, opacity and crop (with their keyframes), Adjust, filter, effect, speed (with its curve), in / out
 * animation, AutoZoom, stabilization, tracking and the subject mask (as a cut-out). Muted: the clip under it still plays
 * the same sound, twice would be louder, or an echo once moved. Null: too short.
 */
fun Project.overlayCopy(c: Clip, start: Double): Overlay? {
    val len = c.duration
    if (len <= 0.05) return null
    val a = canvas.aspect
    val o = Overlay(kind = OverlayKind.Video(c.mediaFile, c.sourceDuration, c.inPoint), start = start, duration = len, aspect = c.aspect ?: a)
    // the same size on the canvas: a clip fits (or fills) the canvas, an overlay starts at 70 % of it
    val k = c.baseFraction(a).first / maxOf(o.baseFraction(a).first, 1e-6)
    fun placed(t: ClipTransform) = t.copy(scale = t.scale * k)
    val first = c.keyframes.firstOrNull()?.look ?: c.staticLook
    val rt = c.retime
    return o.copy(
        // the same file as the Photos item (not a reversed copy, not a held picture made into video)
        asset = if (c.reversed == null && !c.still) c.asset else null,
        // a GIF stays a GIF (its loop ends still snap)
        loop = if (c.reversed == null) c.loop else null,
        speed = ((c.outPoint - c.inPoint) / len).coerceIn(0.1, 10.0),
        speedCurve = if (c.hasCurve) c.speedCurve else null,
        curveIn = if (c.hasCurve) c.inPoint else null,
        curveSpan = if (c.hasCurve) c.outPoint - c.inPoint else null,
        transform = placed(first.transform), opacity = first.opacity, effects = first.effects, fx = c.fx, moreFX = c.moreFX,
        keys = c.keyframes.map { kf ->
            OverlayKey(t = rt.local(kf.t).coerceIn(0.0, len), transform = placed(kf.look.transform), opacity = kf.look.opacity,
                       ease = kf.ease, easeDir = kf.easeDir, crop = kf.crop)
        },
        volume = 0.0,
        anim = c.anim,
        // an overlay's mask is a cut-out: no background to treat
        mask = c.mask?.copy(blur = 0.0, dim = 0.0, desaturate = 0.0),
        stabilization = c.stabilization, tracking = c.tracking, crop = c.crop, filter = c.filter, autoZoom = c.autoZoom)
}

/** The picked clip copied as a video overlay right above it, the copy picked. One undo step. */
fun EditorModel.copyClipAsOverlay() {
    val i = selectedIndex ?: return
    val o = project.overlayCopy(project.clips[i], project.clipStarts[i]) ?: return
    mutate { it.withNewOverlay(o) }
    if (project.overlays.any { it.id == o.id }) selectOverlay(o.id)
}

/** What a finger on the picked clip does, `dy` dp from where it went down (up is negative): up a little and the copy is
 *  there, back down takes it away (iOS swipeMoved). */
enum class LiftStep { begin, drop, none;
    companion object {
        fun of(lifted: Boolean, dy: Float): LiftStep = if (!lifted) (if (dy < -18) begin else none) else if (dy > -8) drop else none
    }
}
