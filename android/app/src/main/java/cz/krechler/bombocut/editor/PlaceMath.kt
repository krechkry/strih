// What the Transform panel and the fingers on the preview do to a placement, ported from Bombocut/Model/Models.swift
// (ClipTransform.moved) and Editor/TransformEdits.swift (withAnchor, anchored): canvas points, y down. The placement
// itself and the 3D card are in model/Card3D.kt. Pure numbers, so the panel, the outlines and the tests agree.
package cz.krechler.bombocut.editor

import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.anchorOnCanvas
import cz.krechler.bombocut.model.card
import cz.krechler.bombocut.model.onCanvas
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/** A point on the screen (or the picture). */
data class Pt(val x: Double, val y: Double)

/** A flat move / turn / scale, x' = a x + c y + tx, y' = b x + d y + ty (iOS CGAffineTransform). */
data class Affine(val a: Double = 1.0, val b: Double = 0.0, val c: Double = 0.0, val d: Double = 1.0, val tx: Double = 0.0, val ty: Double = 0.0) {
    /** This one first, then `n` (iOS concatenating). */
    fun then(n: Affine) = Affine(a * n.a + b * n.c, a * n.b + b * n.d, c * n.a + d * n.c, c * n.b + d * n.d,
                                 tx * n.a + ty * n.c + n.tx, tx * n.b + ty * n.d + n.ty)
    fun apply(p: Pt) = Pt(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty)
    val zoom: Double get() = hypot(a, b)
    val turn: Double get() = atan2(b, a)
    fun inverted(): Affine {
        val det = a * d - b * c
        if (abs(det) < 1e-12) return this
        return Affine(d / det, -b / det, -c / det, a / det, (c * ty - d * tx) / det, (b * tx - a * ty) / det)
    }
    companion object {
        fun move(x: Double, y: Double) = Affine(tx = x, ty = y)
        fun scale(x: Double, y: Double = x) = Affine(a = x, d = y)
        fun turn(r: Double) = Affine(cos(r), sin(r), -sin(r), cos(r))
        /** Two fingers: they were around `from`, are now around `to`, `spread` times as far apart and turned by `twist`. */
        fun fingers(from: Pt, to: Pt, spread: Double, twist: Double) =
            move(-from.x, -from.y).then(scale(spread)).then(turn(twist)).then(move(to.x, to.y))
    }
}

/** A placement on a canvas `w` x `h`, for a picture `bw` x `bh` before scale. */
object Place {
    /** Values at their defaults are left out, the way iOS writes a placement (an old project stays small). */
    fun tidy(t: ClipTransform): ClipTransform = t.copy(
        stretchX = t.stretchX?.takeIf { it != 1.0 }, stretchY = t.stretchY?.takeIf { it != 1.0 },
        anchorX = t.anchorX?.takeIf { it != 0.0 }, anchorY = t.anchorY?.takeIf { it != 0.0 },
        tiltX = t.tiltX?.takeIf { it != 0.0 }, tiltY = t.tiltY?.takeIf { it != 0.0 }, roll = t.roll?.takeIf { it != 0.0 },
        perspective = t.perspective?.takeIf { it != 0.5 }, depth = t.depth?.takeIf { it != 0.0 }, hideBack = t.hideBack?.takeIf { it })

    /** The flat placement back at its start, the 3D turn kept (iOS Reset on the Transform tab). */
    fun flatReset(t: ClipTransform) = ClipTransform(tiltX = t.tiltX, tiltY = t.tiltY, roll = t.roll, perspective = t.perspective, depth = t.depth, hideBack = t.hideBack)
    /** The 3D turn gone, the flat placement kept (iOS Reset on the 3D tab). */
    fun turnReset(t: ClipTransform) = t.copy(tiltX = null, tiltY = null, roll = null, perspective = null, depth = null, hideBack = null)

    private fun anchor(t: ClipTransform, bw: Double, bh: Double) = Pt((t.anchorX ?: 0.0) * bw, (t.anchorY ?: 0.0) * bh)

    /** Stretch, scale and turn without the pivot. */
    private fun linear(t: ClipTransform) = Affine.scale(t.scale * t.sx, t.scale * t.sy).then(Affine.turn(t.rotation))

    /** The whole flat placement: a picture centered on 0, 0 to the canvas. */
    fun onCanvas(t: ClipTransform, bw: Double, bh: Double, w: Double, h: Double): Affine =
        t.onCanvas(bw, bh, w, h).let { m -> Affine(m[0], m[1], m[2], m[3], m[4], m[5]) }

    /** Where the anchor sits on the canvas. */
    fun anchorOnCanvas(t: ClipTransform, bw: Double, bh: Double, w: Double, h: Double): Pt =
        t.anchorOnCanvas(bw, bh, w, h).let { (x, y) -> Pt(x, y) }

    /** The same with the 3D turn: its point on the turned card (the crosshair). */
    fun anchorShown(t: ClipTransform, bw: Double, bh: Double, w: Double, h: Double): Pt {
        val a = anchorOnCanvas(t, bw, bh, w, h)
        return t.card(bw, bh, w, h)?.apply(a.x, a.y)?.let { (x, y) -> Pt(x, y) } ?: a
    }

    /** Fingers moved the picture by `g`: the anchor's point on screen follows it, scale and angle take its own. */
    fun moved(t: ClipTransform, g: Affine, bw: Double, bh: Double, w: Double, h: Double): ClipTransform {
        val a = anchor(t, bw, bh)
        val p = g.apply(anchorOnCanvas(t, bw, bh, w, h))
        return t.copy(x = (p.x - a.x - w / 2) / maxOf(w, 1.0), y = (p.y - a.y - h / 2) / maxOf(h, 1.0),
                      scale = (t.scale * g.zoom).coerceIn(0.05, 20.0), rotation = t.rotation + g.turn)
    }

    /** The anchor moved to (ax, ay), the picture staying where it is on screen (the offset makes up for it). */
    fun withAnchor(t: ClipTransform, ax: Double, ay: Double, bw: Double, bh: Double, w: Double, h: Double): ClipTransform {
        val a0 = anchor(t, bw, bh)
        val n = t.copy(anchorX = ax, anchorY = ay)
        val a1 = anchor(n, bw, bh)
        val d = Pt(a1.x - a0.x, a1.y - a0.y)
        val ld = linear(t).apply(d)
        // o' = o + (L - I)(a' - a)
        return n.copy(x = t.x + (ld.x - d.x) / maxOf(w, 1.0), y = t.y + (ld.y - d.y) / maxOf(h, 1.0))
    }

    /** The anchor moved under the screen point `p`, the picture staying put. */
    fun anchoredAt(t: ClipTransform, p: Pt, bw: Double, bh: Double, w: Double, h: Double): ClipTransform {
        val a = anchor(t, bw, bh)
        val pivot = anchorOnCanvas(t, bw, bh, w, h)
        val local = linear(t).inverted().apply(Pt(p.x - pivot.x, p.y - pivot.y))
        return withAnchor(t, ((a.x + local.x) / maxOf(bw, 1.0)).coerceIn(-1.0, 1.0), ((a.y + local.y) / maxOf(bh, 1.0)).coerceIn(-1.0, 1.0), bw, bh, w, h)
    }
}
