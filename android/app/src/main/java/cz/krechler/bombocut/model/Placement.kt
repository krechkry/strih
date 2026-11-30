// Ported from Bombocut/Model/Models.swift (ClipTransform geometry), Editor/TransformEdits.swift (the anchor math),
// Engine/FrameCompositor.swift (`placement`: fit / fill, mirror, stretch, scale and turn around the anchor) and
// EditorModel.swift (applyLook, keyframeAtPlayhead, the Fill scale). Pure math: the engine (engine/ClipPicture.kt),
// the Transform panel and the preview's fingers all use the same numbers.
package cz.krechler.bombocut.model

import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

/** A point (Swift CGPoint). */
data class Pt(val x: Double, val y: Double)

/**
 * Swift's CGAffineTransform: x' = a x + c y + tx, y' = b x + d y + ty.
 * `then(o)` is Swift `concatenating(o)`: this one first, then `o`.
 */
data class Affine(val a: Double = 1.0, val b: Double = 0.0, val c: Double = 0.0, val d: Double = 1.0,
                  val tx: Double = 0.0, val ty: Double = 0.0) {
    fun then(o: Affine) = Affine(
        a = a * o.a + b * o.c, b = a * o.b + b * o.d,
        c = c * o.a + d * o.c, d = c * o.b + d * o.d,
        tx = tx * o.a + ty * o.c + o.tx, ty = tx * o.b + ty * o.d + o.ty,
    )

    fun apply(p: Pt) = Pt(a * p.x + c * p.y + tx, b * p.x + d * p.y + ty)

    /** Like CGAffineTransform.inverted(): a transform that can't be inverted comes back unchanged. */
    fun inverted(): Affine {
        val det = a * d - b * c
        if (kotlin.math.abs(det) < 1e-12) return this
        return Affine(d / det, -b / det, -c / det, a / det, (c * ty - d * tx) / det, (b * tx - a * ty) / det)
    }

    companion object {
        val identity = Affine()
        fun translation(x: Double, y: Double) = Affine(tx = x, ty = y)
        fun scale(x: Double, y: Double) = Affine(a = x, d = y)
        fun rotation(angle: Double) = Affine(cos(angle), sin(angle), -sin(angle), cos(angle))
    }
}

// MARK: ClipTransform geometry (Models.swift)

/** The anchor on screen, from the picture's middle, for a picture `bw` x `bh` points before scale (y down). */
fun ClipTransform.anchorPoint(bw: Double, bh: Double) = Pt(anchorX * bw, anchorY * bh)

/**
 * Stretch, scale and rotation around the anchor, for a picture `bw` x `bh` that is centered on 0, 0 (fitted,
 * before scale). `yUp`: y-up coordinates (a clockwise turn is a negative angle there).
 */
fun ClipTransform.picture(bw: Double, bh: Double, yUp: Boolean): Affine {
    val a = anchorPoint(bw, bh)
    val ay = if (yUp) -a.y else a.y
    val angle = if (yUp) -rotation else rotation
    return Affine.translation(-a.x, -ay)
        .then(Affine.scale(scale * stretchX, scale * stretchY))
        .then(Affine.rotation(angle))
        .then(Affine.translation(a.x, ay))
}

/** The whole flat placement in screen points (y down): a picture `bw` x `bh` centered on 0, 0 to the canvas. */
fun ClipTransform.onCanvas(bw: Double, bh: Double, cw: Double, ch: Double): Affine =
    picture(bw, bh, yUp = false).then(Affine.translation(cw / 2 + x * cw, ch / 2 + y * ch))

/** Where the anchor sits on the canvas (screen points, y down) for a picture `bw` x `bh` before scale. */
fun ClipTransform.anchorOnCanvas(bw: Double, bh: Double, cw: Double, ch: Double): Pt {
    val a = anchorPoint(bw, bh)
    return Pt(cw / 2 + x * cw + a.x, ch / 2 + y * ch + a.y)
}

/**
 * Fingers moved the picture by `g` (screen points, y down: a pan, pinch and turn as one 2D affine): the new
 * placement. The anchor's point on screen follows `g`, scale and angle take its scale and angle (stretch and the
 * 3D values stay). `bw` x `bh`: the picture before scale (ClipPlacement.base), `cw` x `ch`: the canvas.
 */
fun ClipTransform.moved(g: Affine, bw: Double, bh: Double, cw: Double, ch: Double): ClipTransform {
    val a = anchorPoint(bw, bh)
    val p1 = g.apply(anchorOnCanvas(bw, bh, cw, ch))
    return copy(
        x = (p1.x - a.x - cw / 2) / maxOf(cw, 1.0),
        y = (p1.y - a.y - ch / 2) / maxOf(ch, 1.0),
        scale = (scale * hypot(g.a, g.b)).coerceIn(0.05, 20.0),
        rotation = rotation + atan2(g.b, g.a),
    )
}

// MARK: The anchor (TransformEdits.swift)

/** Stretch, scale and turn without the pivot (screen points, y down). */
val ClipTransform.linear: Affine get() = Affine.scale(scale * stretchX, scale * stretchY).then(Affine.rotation(rotation))

/** The anchor moved to (ax, ay) with the picture staying where it is on screen (the offset makes up for it). */
fun ClipTransform.withAnchor(ax: Double, ay: Double, bw: Double, bh: Double, cw: Double, ch: Double): ClipTransform {
    val a0 = anchorPoint(bw, bh)
    val t = copy(anchorX = ax, anchorY = ay)
    val a1 = t.anchorPoint(bw, bh)
    val d = Pt(a1.x - a0.x, a1.y - a0.y)
    val ld = linear.apply(d)
    // o' = o + (L - I)(a' - a)
    return t.copy(x = x + (ld.x - d.x) / maxOf(cw, 1.0), y = y + (ld.y - d.y) / maxOf(ch, 1.0))
}

/** The anchor moved under the screen point `p` (canvas points, flat placement), the picture staying put. */
fun ClipTransform.anchored(p: Pt, bw: Double, bh: Double, cw: Double, ch: Double): ClipTransform {
    val a = anchorPoint(bw, bh)
    val pivot = anchorOnCanvas(bw, bh, cw, ch)
    // the picture's own point under the finger: a + L^-1 (p - pivot)
    val local = linear.inverted().apply(Pt(p.x - pivot.x, p.y - pivot.y))
    val q = Pt(a.x + local.x, a.y + local.y)
    val ax = (q.x / maxOf(bw, 1.0)).coerceIn(-1.0, 1.0)
    val ay = (q.y / maxOf(bh, 1.0)).coerceIn(-1.0, 1.0)
    return withAnchor(ax, ay, bw, bh, cw, ch)
}

// MARK: A clip on the canvas (FrameCompositor.placement)

object ClipPlacement {
    /** Where a clip shows at one moment: its placement, opacity (look x in / out animation) and animation pose. */
    data class At(val transform: ClipTransform, val opacity: Double, val anim: Pose?, val source: Double)

    /**
     * Clip `c` at `local` seconds from its start on the timeline (the clip as given: with a transition's handles,
     * `lead` / `trail` are how much of it is handle). The look comes from the keyframes at the frame's source time
     * (Retime: local -> source), the in / out animation runs on the clip's own part (iOS clipImage).
     */
    fun at(c: Clip, local: Double, lead: Double = 0.0, trail: Double = 0.0): At {
        val src = c.retime.source(local)
        val look = c.look(src)
        val own = local - lead
        val length = maxOf(0.01, c.duration - lead - trail)
        val anim = if (c.anim.isNone) null else c.anim.pose(own, length)
        return At(look.transform, look.opacity * (anim?.opacity ?: 1.0), anim, src)
    }

    /**
     * Source pixels (upright, y down, `w` x `h`) -> canvas pixels (y down, `cw` x `ch`): fitted (or filled for old
     * projects' `fill`), as wide as an anamorphic picture really is, mirrored around its middle, stretched, scaled
     * and turned around the anchor, moved by x / y from the canvas middle. iOS `placement` in y-down coordinates.
     */
    fun sourceToCanvas(w: Double, h: Double, fill: Boolean, t: ClipTransform, flipX: Boolean, flipY: Boolean,
                       desqueeze: Double, cw: Double, ch: Double): Affine {
        val d = maxOf(desqueeze, 0.01)
        val sx = cw / maxOf(w * d, 1e-6); val sy = ch / maxOf(h, 1e-6)
        val s = if (fill) maxOf(sx, sy) else minOf(sx, sy)
        val bw = w * s * d; val bh = h * s
        return Affine.scale(s * d, s)
            .then(Affine.translation(-bw / 2, -bh / 2))
            .then(Affine.scale(if (flipX) -1.0 else 1.0, if (flipY) -1.0 else 1.0))
            .then(t.picture(bw, bh, yUp = false))
            .then(Affine.translation(cw / 2 + t.x * cw, ch / 2 + t.y * ch))
    }

    /**
     * AutoZoom on the clip's placement at `local` seconds from its start (the clip's own part: a transition's
     * handles `lead` / `trail` are left out), from the first framing on its first frame to the last on its last.
     */
    fun zoomed(c: Clip, t: ClipTransform, local: Double, lead: Double = 0.0, trail: Double = 0.0): ClipTransform {
        val z = c.autoZoom ?: return t
        if (c.duration <= 0.01) return t
        val length = maxOf(0.01, c.duration - lead - trail)
        return z.apply(t, ((local - lead) / length).coerceIn(0.0, 1.0))
    }

    /**
     * Stabilization on the upright source (`w` x `h` pixels, y down): undo the shake (zoom, turn, shift around the
     * frame's center), then zoom in just enough to hide the edges. iOS `placement`'s stabT, in y-down pixels (its
     * path is y up: the turn and the vertical shift change sign).
     */
    fun stabilized(w: Double, h: Double, st: StabPose): Affine =
        Affine.translation(-w / 2, -h / 2)
            .then(Affine.scale(kotlin.math.exp(st.z), kotlin.math.exp(st.z)))
            .then(Affine.rotation(-st.a))
            .then(Affine.translation(st.x * w, -st.y * h))
            .then(Affine.scale(st.crop, st.crop))
            .then(Affine.translation(w / 2, h / 2))

    /**
     * Tracking (iOS FrameCompositor.following): shifts placement `placed` (stabilized source pixels -> canvas, y
     * down) so the subject stays centered or where it was picked; with no borders it zooms so the picture always
     * covers the canvas, with retain size it zooms so the subject keeps its size. `stab`: the stabilization before it.
     */
    fun following(placed: Affine, stab: Affine, w: Double, h: Double, f: Follow?, cw: Double, ch: Double): Affine {
        if (f == null || f.mode == FollowMode.off) return placed
        var m = placed
        fun onCanvas(u: Double, v: Double) = m.apply(stab.apply(Pt(u * w, v * h)))
        val now = onCanvas(f.now.first, f.now.second)
        val target = if (f.mode == FollowMode.center) Pt(cw / 2, ch / 2) else onCanvas(f.start.first, f.start.second)
        m = m.then(Affine.translation(target.x - now.x, target.y - now.y))
        fun bounds(a: Affine): DoubleArray {
            val pts = listOf(Pt(0.0, 0.0), Pt(w, 0.0), Pt(0.0, h), Pt(w, h)).map { a.apply(it) }
            return doubleArrayOf(pts.minOf { it.x }, pts.minOf { it.y }, pts.maxOf { it.x }, pts.maxOf { it.y })
        }
        if (f.grow > 0) {
            // retain size: covers the canvas on the reference frame, then zooms around the subject as much as it
            // shrank or grew since (zooming out shows borders)
            val r = bounds(m)
            val cover = maxOf(cw / maxOf(r[2] - r[0], 1e-6), ch / maxOf(r[3] - r[1], 1e-6))
            val k = maxOf(cover, 1.0) * f.grow
            if (kotlin.math.abs(k - 1) > 0.0001) {
                m = m.then(Affine.translation(-target.x, -target.y)).then(Affine.scale(k, k))
                    .then(Affine.translation(target.x, target.y))
            }
        } else if (f.fill) {
            // no borders: grow the picture until it covers the canvas, then keep its edges outside
            val cx = cw / 2; val cy = ch / 2
            var r = bounds(m)
            val rw = r[2] - r[0]; val rh = r[3] - r[1]
            val cover = maxOf(cw / maxOf(rw, 1e-6), ch / maxOf(rh, 1e-6))
            // zoom enough that the subject can stay where it is held over the whole clip (up to 3x)
            val sx = minOf(f.span.first, 0.33); val sy = minOf(f.span.second, 0.33)
            val need = maxOf(cw / maxOf(rw * (1 - 2 * sx), 1e-6), ch / maxOf(rh * (1 - 2 * sy), 1e-6))
            val k = maxOf(cover, need, 1.0)
            if (k > 1.0001) {
                m = m.then(Affine.translation(-cx, -cy)).then(Affine.scale(k, k)).then(Affine.translation(cx, cy))
                r = bounds(m)
            }
            var dx = 0.0; var dy = 0.0
            if (r[0] > 0) dx = -r[0] else if (r[2] < cw) dx = cw - r[2]
            if (r[1] > 0) dy = -r[1] else if (r[3] < ch) dy = ch - r[3]
            m = m.then(Affine.translation(dx, dy))
        }
        return m
    }

    /**
     * The clip's motion at source time `src` for a `w` x `h` upright source on a `cw` x `ch` canvas: the
     * stabilization (source -> stabilized source) and the placement with tracking (stabilized source -> canvas).
     * `place`: the flat placement (sourceToCanvas); `curves`: the clip's (worked out once, see `curves`).
     */
    fun motion(curves: Curves, src: Double, w: Double, h: Double, place: Affine, cw: Double, ch: Double): Pair<Affine?, Affine> {
        val stab = curves.stab?.let { stabilized(w, h, it.pose(src)) }
        val follow = curves.track?.follow(src)
        return stab to following(place, stab ?: Affine.identity, w, h, follow, cw, ch)
    }

    /** A clip's stabilization and tracking, ready to draw (iOS Clip.lookState's stab / track). */
    data class Curves(val stab: StabCurve?, val track: TrackCurve?)

    fun curves(c: Clip) = Curves(c.stabilization?.curve(c.aspect ?: (16.0 / 9)), c.tracking?.curve())

    /** The clip's own in / out animation on top of its placement, around the canvas middle (iOS clipImage). */
    fun animated(m: Affine, a: Pose?, cw: Double, ch: Double): Affine {
        if (a == null || (kotlin.math.abs(a.dx) <= 1e-4 && kotlin.math.abs(a.dy) <= 1e-4 && kotlin.math.abs(a.scale - 1) <= 1e-4)) return m
        return m.then(Affine.translation(-cw / 2, -ch / 2))
            .then(Affine.scale(a.scale, a.scale))
            .then(Affine.translation(cw / 2 + a.dx * cw, ch / 2 + a.dy * ch))
    }

    /** The scale that makes a fitted clip fill the canvas (EditorModel.fitClip). */
    fun fillScale(aspect: Double, canvasAspect: Double): Double {
        val fit = Clip.baseFraction(aspect, false, canvasAspect)
        val fill = Clip.baseFraction(aspect, true, canvasAspect)
        return fill.first / maxOf(fit.first, 1e-6)
    }

    /** The clip's size on a `cw` x `ch` canvas before its scale (TransformEdits transformBase). */
    fun base(c: Clip, cw: Double, ch: Double): Pair<Double, Double> {
        val b = c.baseFraction(cw / maxOf(ch, 1e-6))
        return b.first * cw to b.second * ch
    }
}

// MARK: Looks and keyframes (EditorModel.swift)

/** Changes the look at source time s: the static look, the keyframe there, or a new keyframe (iOS applyLook). */
fun Clip.applyingLook(atSource: Double, change: (Look) -> Look): Clip {
    if (keyframes.isEmpty()) return withStaticLook(change(staticLook))
    val rt = retime
    val here = rt.local(atSource)
    val k = keyframes.indexOfFirst { kotlin.math.abs(rt.local(it.t) - here) < 0.025 }
    if (k >= 0) return copy(keyframes = keyframes.toMutableList().also { it[k] = it[k].copy(look = change(it[k].look)) })
    val n = Keyframe(t = atSource, look = change(look(atSource)))
    return copy(keyframes = (keyframes + n).sortedBy { it.t })
}

/** Index of the keyframe sitting at `local` seconds into the clip (within about a frame at `fps`), or -1. */
fun Clip.keyframeIndex(atLocal: Double, fps: Double = 30.0): Int {
    val rt = retime
    return keyframes.indexOfFirst { kotlin.math.abs(rt.local(it.t) - atLocal) < 0.5 / fps + 1e-3 }
}

/** Diamond button: a keyframe at source time s with the look there, or the one at `atLocal` removed. */
fun Clip.togglingKeyframe(atLocal: Double, fps: Double = 30.0): Clip {
    val k = keyframeIndex(atLocal, fps)
    if (k >= 0) {
        val removed = keyframes[k]
        val rest = keyframes.toMutableList().also { it.removeAt(k) }
        // last one gone: keep the picture as it was
        return if (rest.isEmpty()) copy(keyframes = rest).withStaticLook(removed.look) else copy(keyframes = rest)
    }
    val s = retime.source(atLocal)
    return copy(keyframes = (keyframes + Keyframe(t = s, look = look(s))).sortedBy { it.t })
}

/** Fit (scale 1) or fill the clip at source time s, centered and straight; an old "fill" mode is folded into the scale. */
fun Clip.fitted(fill: Boolean, atSource: Double, canvasAspect: Double): Clip {
    val k = ClipPlacement.fillScale(aspect ?: canvasAspect, canvasAspect)
    var c = this
    if (c.fill) {
        // older clips stored "fill" as a mode: fold it into the scale so everything stays where it was
        c = c.copy(fill = false, transform = c.transform.copy(scale = c.transform.scale * k),
                   keyframes = c.keyframes.map { it.copy(look = it.look.copy(transform = it.look.transform.copy(scale = it.look.transform.scale * k))) })
    }
    return c.applyingLook(atSource) { it.copy(transform = ClipTransform(scale = if (fill) k else 1.0)) }
}

/**
 * A layer on the canvas (iOS OverlayRenderer.layer, y down): the shown transform with the in / out animation folded
 * in, and the matrix from the layer's own pixels to canvas pixels. Pictures and videos fit their share of the canvas
 * (Overlay.baseFraction), as wide as an anamorphic picture really is, mirrored around their middle; a text keeps the
 * size it was drawn at (`natural`).
 */
object LayerPlacement {
    /** Transform and opacity at timeline time t, the animation in / out included. */
    fun shown(o: Overlay, t: Double): Pair<ClipTransform, Double> {
        var (tr, opacity) = o.pose(t)
        // AutoZoom on the keyframed placement, then the way in / out (iOS OverlayRenderer.layer)
        o.autoZoom?.let { z -> if (o.duration > 0.01) tr = z.apply(tr, ((t - o.start) / o.duration).coerceIn(0.0, 1.0)) }
        val a = o.anim.pose(t - o.start, o.duration)
        return tr.copy(x = tr.x + a.dx, y = tr.y + a.dy, scale = tr.scale * a.scale) to opacity * a.opacity
    }

    fun sourceToCanvas(o: Overlay, tr: ClipTransform, w: Double, h: Double, cw: Double, ch: Double, natural: Boolean): Affine {
        val d = if (natural) 1.0 else maxOf(o.desqueeze ?: 1.0, 0.01)
        val s = if (natural) 1.0 else {
            val (fw, fh) = o.baseFraction(cw / maxOf(ch, 1e-6))
            minOf(fw * cw / maxOf(w * d, 1e-6), fh * ch / maxOf(h, 1e-6))
        }
        val bw = w * s * d; val bh = h * s
        val flip = if (o.isMedia) o.crop?.flipScale ?: (1.0 to 1.0) else (1.0 to 1.0)
        return Affine.scale(s * d, s)
            .then(Affine.translation(-bw / 2, -bh / 2))
            .then(Affine.scale(flip.first, flip.second))
            .then(tr.picture(bw, bh, yUp = false))
            .then(Affine.translation(cw / 2 + tr.x * cw, ch / 2 + tr.y * ch))
    }
}

/**
 * How much of a picture's pixel stays under its crop (iOS FrameCompositor.cropped / CropShapeMask), the same numbers
 * as the clip shader (engine/ClipPicture.kt): a rectangle with rounded corners and a soft edge, or an ellipse with a
 * feathered edge, maybe kept outside. Pixel (x, y) of a `w` x `h` picture, y down; 1 = kept.
 */
class CropShape(c: CropRect, private val w: Double, private val h: Double) {
    private val kind = when {
        c.keepsAll -> 0
        c.kind == CropKind.rect -> 1
        c.kind == CropKind.ellipse -> 2
        else -> 0     // the drawn curve: not yet (iOS too shows all of it with fewer than 3 points)
    }
    private val r = c.rect
    private val lo = Pt(r[0] * w, r[1] * h)
    private val size = Pt(r[2] * w, r[3] * h)
    private val radius = minOf(c.radius * minOf(size.x, size.y) / 2, 0.5 * minOf(size.x, size.y))
    private val sigma = c.softness * minOf(w, h) * 0.04
    private val band = maxOf(0.006, minOf(c.feather, 1.0) * 0.7)
    private val el = c.ellipse(w / maxOf(h, 1e-6))
    private val invert = c.invert && kind == 2
    val cuts: Boolean get() = kind != 0

    fun alpha(x: Double, y: Double): Double {
        val m = when (kind) {
            1 -> rect(x, y)
            2 -> ellipse(x / w, y / h)
            else -> 1.0
        }
        return if (invert) 1 - m else m
    }

    private fun rect(px: Double, py: Double): Double {
        val cx = lo.x + size.x / 2; val cy = lo.y + size.y / 2
        val qx = kotlin.math.abs(px - cx) - (size.x / 2 - radius)
        val qy = kotlin.math.abs(py - cy) - (size.y / 2 - radius)
        val outside = hypot(maxOf(qx, 0.0), maxOf(qy, 0.0)) + minOf(maxOf(qx, qy), 0.0) - radius
        val inside = -outside
        if (sigma < 0.01) return (inside + 0.5).coerceIn(0.0, 1.0)
        val z = (inside - 1.6 * sigma) / sigma
        val k = ((z + 2.2) / 4.4).coerceIn(0.0, 1.0)
        return k * k * (3 - 2 * k)
    }

    private fun ellipse(u: Double, v: Double): Double {
        val dx = (u - el.cx) / maxOf(el.rx, 0.001); val dy = (v - el.cy) / maxOf(el.ry, 0.001)
        return ((1 - hypot(dx, dy)) / band).coerceIn(0.0, 1.0)
    }
}
