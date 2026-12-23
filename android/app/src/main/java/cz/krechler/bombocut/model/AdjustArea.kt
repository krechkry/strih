// Ported from Bombocut/Model/AdjustArea.swift (iOS 1.5.2 28): an adjustment layer can work on a part of the picture only:
// a rectangle or an ellipse with a soft edge, or the people / the main subject found in the frame under the layer. The
// rectangle and the ellipse are the layer's own placement (transform): the middle is its x / y, the size the whole canvas
// times its scale and stretch, the turn its rotation, so keyframes, easing and Track move the area like any layer.
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import kotlin.math.abs

/** Where an adjustment layer works. null on the layer: the whole frame, as before. */
@KeepGeneratedSerializer @Serializable(with = AdjustAreaKeep::class)
data class AdjustArea(
    val shape: Shape = Shape.rect,
    val feather: Double = 0.25,     // 0...1 soft edge
    val invert: Boolean = false,    // everything but the area
    override val extra: Extra? = null,
) : Keeps {
    @Serializable
    enum class Shape(val title: String) {
        rect("Rectangle"), ellipse("Ellipse"), people("People"), subject("Main subject");
        /** Drawn on the preview (moved, sized, keyframed and tracked), not found in the picture. */
        val drawn: Boolean get() = this == rect || this == ellipse
    }

    /** Soft edge in pixels for a canvas whose short side is `short` (up to 12 % of it). */
    fun softness(short: Double): Double = short * 0.12 * feather.coerceIn(0.0, 1.0)

    /** The same area read as a layer Mask's settings (People / Main subject go through the subject masks). */
    val subjectMask: SubjectMask
        get() = SubjectMask(kind = if (shape == Shape.subject) SubjectMask.Kind.subject else SubjectMask.Kind.person,
                            feather = feather.coerceIn(0.0, 1.0), invert = invert)

    companion object {
        /** Where a new rectangle or ellipse starts: in the middle, half the canvas each way. */
        const val startScale = 0.5

        /** The drawn area on a canvas `w` x `h` for the layer's placement (keyframes and pin applied), y down: its
         *  middle x, y, width, height and turn (radians, clockwise). */
        fun box(t: ClipTransform, w: Double, h: Double): DoubleArray =
            doubleArrayOf(w * (0.5 + t.x), h * (0.5 + t.y), w * abs(t.scale * t.sx), h * abs(t.scale * t.sy), t.rotation)
    }
}

/** The adjustment layer works on a drawn part of the picture (a rectangle or an ellipse). */
val Overlay.hasDrawnArea: Boolean get() = isAdjustment && area?.shape?.drawn == true

/**
 * An adjustment layer gets a drawn area: while its placement is still the unused one (the whole canvas), it becomes a box
 * half the canvas big in the middle, on every keyframe too. A placement set before is kept.
 */
fun Overlay.startDrawnArea(): Overlay {
    if (!transform.isIdentity || keys.any { !it.transform.isIdentity }) return this
    val t = ClipTransform(scale = AdjustArea.startScale)
    return copy(transform = t, keys = keys.map { it.copy(transform = t) })
}
