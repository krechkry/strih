// Pure math for fingers on the preview (iOS ClipTransform.moved(by:), the guides' snapping, EditorModel.applyLook):
// used by editor/PreviewTouch.kt, tested in PreviewGestureTest.
package cz.krechler.bombocut.model

import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.roundToInt
import kotlin.math.sin

/** A 2D affine map on screen pixels (y down): x' = a x + c y + tx, y' = b x + d y + ty (CGAffineTransform's names). */
data class Affine(val a: Double = 1.0, val b: Double = 0.0, val c: Double = 0.0, val d: Double = 1.0,
                  val tx: Double = 0.0, val ty: Double = 0.0) {
    fun apply(x: Double, y: Double): Pair<Double, Double> = (a * x + c * y + tx) to (b * x + d * y + ty)
    /** This map followed by `o`. */
    fun then(o: Affine) = Affine(
        a = o.a * a + o.c * b, b = o.b * a + o.d * b,
        c = o.a * c + o.c * d, d = o.b * c + o.d * d,
        tx = o.a * tx + o.c * ty + o.tx, ty = o.b * tx + o.d * ty + o.ty,
    )
    val scale: Double get() = hypot(a, b)
    val angle: Double get() = atan2(b, a)

    companion object {
        /** Scale by k and turn by `radians` (clockwise on screen) around (cx, cy), then move by (px, py). */
        fun around(cx: Double, cy: Double, k: Double, radians: Double, px: Double, py: Double): Affine {
            val co = cos(radians) * k; val si = sin(radians) * k
            return Affine(co, si, -si, co, cx - co * cx + si * cy + px, cy - si * cx - co * cy + py)
        }
    }
}

/**
 * ClipTransform.moved(by:) for the flat values: the picture's middle follows the fingers' map `g`, scale and angle
 * take its scale and angle. `w` x `h`: the preview in pixels.
 */
fun ClipTransform.movedOnScreen(g: Affine, w: Double, h: Double): ClipTransform {
    val (px, py) = g.apply(w / 2 + x * w, h / 2 + y * h)
    return copy(x = (px - w / 2) / maxOf(w, 1.0), y = (py - h / 2) / maxOf(h, 1.0),
                scale = (scale * g.scale).coerceIn(0.05, 20.0), rotation = rotation + g.angle)
}

/** Straight angles, the middle lines and 100 % pull the placement in when it comes close (iOS guides). */
fun ClipTransform.snapped(w: Double, h: Double, near: Double, scaleTargets: List<Double>): ClipTransform {
    var t = this
    val quarter = PI / 2
    val turns = (t.rotation / quarter).roundToInt()
    if (abs(t.rotation - turns * quarter) < 5 * PI / 180) t = t.copy(rotation = turns * quarter)
    if (abs(t.x * w) < near) t = t.copy(x = 0.0)
    if (abs(t.y * h) < near) t = t.copy(y = 0.0)
    for (s in scaleTargets) if (abs(t.scale - s) < 0.035 * s) { t = t.copy(scale = s); break }
    return t
}

/** A clip's look changed at source time s: the static look, the keyframe there, or a new keyframe (iOS applyLook). */
fun Clip.withTransformAt(s: Double, t: ClipTransform): Clip {
    if (keyframes.isEmpty()) return copy(transform = t)
    val tol = 0.5 / 30 + 1e-3
    val k = keyframes.indexOfFirst { abs(it.t - s) < tol }
    if (k >= 0) return copy(keyframes = keyframes.toMutableList().also { it[k] = it[k].copy(look = it[k].look.copy(transform = t)) })
    val here = lookAt(staticLook, keyframes, s).copy(transform = t)
    return copy(keyframes = (keyframes + Keyframe(t = s, look = here)).sortedBy { it.t })
}

