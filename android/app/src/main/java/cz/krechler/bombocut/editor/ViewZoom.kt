// Looking closer at the preview (iOS 1.5.2 30), ported from Bombocut/Editor/ViewZoom.swift: the view's zoom and shift
// (scaled around the canvas middle, then shifted). Only the view, never the edit. With it what the fingers did since
// they touched (iOS TouchSurface) and what a moved picture snaps to (iOS transformChanged). Pure numbers for the tests.
package cz.krechler.bombocut.editor

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.model.ClipTransform
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.roundToLong

/** A width and a height (the canvas on screen, the preview's area). */
data class Dim(val w: Double, val h: Double)

object ViewZoom {
    const val most = 8.0

    /** A point on the picture (canvas points) to where it is on screen. */
    fun screen(q: Pt, zoom: Double, offset: Pt, c: Dim) =
        Pt((q.x - c.w / 2) * zoom + c.w / 2 + offset.x, (q.y - c.h / 2) * zoom + c.h / 2 + offset.y)

    /** A point on the screen to the point of the picture shown there. */
    fun content(p: Pt, zoom: Double, offset: Pt, c: Dim) =
        Pt((p.x - c.w / 2 - offset.x) / zoom + c.w / 2, (p.y - c.h / 2 - offset.y) / zoom + c.h / 2)

    /** The shift kept within the picture's edges; a picture that fits stays in the middle. */
    fun clamp(o: Pt, zoom: Double, c: Dim, area: Dim): Pt {
        val mx = maxOf(0.0, (zoom * c.w - area.w) / 2); val my = maxOf(0.0, (zoom * c.h - area.h) / 2)
        return Pt(o.x.coerceIn(-mx, mx), o.y.coerceIn(-my, my))
    }

    /** Two fingers touched at `from` on a view zoomed `zoom0`, shifted `offset0`; they are now at `to`, `spread` times
     *  as far apart: the picture's point under them stays under them. Never smaller than fit, never past the edges. */
    fun pinch(zoom0: Double, offset0: Pt, from: Pt, to: Pt, spread: Double, c: Dim, area: Dim): Pair<Double, Pt> {
        val zoom = (zoom0 * spread).coerceIn(1.0, most)
        val q = content(from, zoom0, offset0, c)
        val o = Pt(to.x - c.w / 2 - (q.x - c.w / 2) * zoom, to.y - c.h / 2 - (q.y - c.h / 2) * zoom)
        return zoom to clamp(o, zoom, c, area)
    }

    /** The fingers' move on screen as a move of the picture under a zoomed view: one to one at any zoom. */
    fun onPicture(g: Affine, zoom: Double, offset: Pt, c: Dim): Affine {
        val toScreen = Affine.move(-c.w / 2, -c.h / 2).then(Affine.scale(zoom)).then(Affine.move(c.w / 2 + offset.x, c.h / 2 + offset.y))
        return toScreen.then(g).then(toScreen.inverted())
    }
}

/** The preview's view: how close, shifted where, and how big the canvas and the area around it are (pixels). */
class PreviewStage {
    var zoom by mutableStateOf(1.0)
    var offset by mutableStateOf(Pt(0.0, 0.0))
    var area by mutableStateOf(Dim(0.0, 0.0))
    var aspect by mutableStateOf(9.0 / 16)
    /** The canvas as it fits the area, not zoomed. */
    val canvas: Dim
        get() { val w = minOf(area.w, area.h * aspect); return Dim(w, w / maxOf(aspect, 0.01)) }
    private val inset: Pt get() = Pt((area.w - canvas.w) / 2, (area.h - canvas.h) / 2)
    val zoomed: Boolean get() = zoom > 1.01

    /** A point of the area to a point beside the canvas' top left corner on screen, and to one on the picture. */
    fun local(p: Pt) = Pt(p.x - inset.x, p.y - inset.y)
    fun content(p: Pt) = ViewZoom.content(local(p), zoom, offset, canvas)
    fun onPicture(g: Affine): Affine {
        val back = Affine.move(-inset.x, -inset.y)
        return ViewZoom.onPicture(back.inverted().then(g).then(back), zoom, offset, canvas)
    }

    fun pinched(from: Pt, to: Pt, spread: Double, zoom0: Double, offset0: Pt) {
        val (z, o) = ViewZoom.pinch(zoom0, offset0, local(from), local(to), spread, canvas, area)
        zoom = z; offset = o
    }

    /** One finger moves around the zoomed picture. */
    fun panned(dx: Double, dy: Double, offset0: Pt) { offset = ViewZoom.clamp(Pt(offset0.x + dx, offset0.y + dy), zoom, canvas, area) }

    /** The fingers' move `g` (area points, since they touched) applied to the view as it was then. */
    fun moved(g: Affine, zoom0: Double, offset0: Pt) {
        val back = Affine.move(-inset.x, -inset.y)
        val m = back.inverted().then(g).then(back)
        zoom = (zoom0 * m.zoom).coerceIn(1.0, ViewZoom.most)
        val mid = m.apply(Pt(canvas.w / 2 + offset0.x, canvas.h / 2 + offset0.y))
        offset = ViewZoom.clamp(Pt(mid.x - canvas.w / 2, mid.y - canvas.h / 2), zoom, canvas, area)
    }

    /** A tool on the picture holds both fingers itself (captions being sized, an ellipse crop): the view stays. */
    var held = false

    fun reset() { zoom = 1.0; offset = Pt(0.0, 0.0) }
    /** The fingers let go: nearly fitting snaps back to fit. */
    fun settle() { if (zoom < 1.05) reset() }
}

/**
 * How the fingers moved the picture on screen since the gesture began: move, scale and turn around them. A finger that
 * comes or goes carries on from where it was (iOS TouchSurface: baked, rebase, segment).
 */
class FingerMove {
    private var baked = Affine()
    private var ids: List<Long> = emptyList()
    private var at = Pt(0.0, 0.0)
    private var far = 1.0
    private var angle = 0.0
    var current = Affine()
        private set

    private fun mid(p: List<Pt>) = if (p.size == 1) p[0] else Pt((p[0].x + p[1].x) / 2, (p[0].y + p[1].y) / 2)

    fun update(points: List<Pair<Long, Pt>>): Affine {
        val now = points.take(2)
        if (now.isEmpty()) return current
        val p = now.map { it.second }
        if (now.map { it.first } != ids) {
            baked = current
            ids = now.map { it.first }
            at = mid(p)
            if (p.size == 2) { far = maxOf(hypot(p[1].x - p[0].x, p[1].y - p[0].y), 1.0); angle = atan2(p[1].y - p[0].y, p[1].x - p[0].x) }
            return current
        }
        val seg = if (p.size == 1) Affine.move(p[0].x - at.x, p[0].y - at.y)
                  else Affine.fingers(at, mid(p), maxOf(hypot(p[1].x - p[0].x, p[1].y - p[0].y), 1.0) / far,
                                      atan2(p[1].y - p[0].y, p[1].x - p[0].x) - angle)
        current = baked.then(seg)
        return current
    }
}

/** A line the moved picture snapped to. */
enum class SnapGuide { centerX, centerY, left, right, top, bottom, angle, scale }

object SnapRules {
    /** Points a middle or an edge catches from. */
    const val reach = 7.0

    private fun straight(t: ClipTransform, got: MutableSet<SnapGuide>): Pair<ClipTransform, Long> {
        val quarter = PI / 2
        val turns = (t.rotation / quarter).roundToLong()
        if (abs(t.rotation - turns * quarter) >= 5 * PI / 180) return t to turns
        got += SnapGuide.angle
        return t.copy(rotation = turns * quarter) to turns
    }

    private fun middle(t: ClipTransform, w: Double, h: Double, reach: Double, got: MutableSet<SnapGuide>): ClipTransform {
        var n = t
        if (abs(n.x * w) < reach) { n = n.copy(x = 0.0); got += SnapGuide.centerX }
        if (abs(n.y * h) < reach) { n = n.copy(y = 0.0); got += SnapGuide.centerY }
        return n
    }

    /** A layer or a Stack: straight angles, the middle, 100 %. */
    fun layer(t0: ClipTransform, w: Double, h: Double, reach: Double): Pair<ClipTransform, Set<SnapGuide>> {
        val got = mutableSetOf<SnapGuide>()
        var t = middle(straight(t0, got).first, w, h, reach, got)
        if (abs(t.scale - 1) < 0.035) { t = t.copy(scale = 1.0); got += SnapGuide.scale }
        return t to got
    }

    /** A clip `bw` x `bh` before its scale: also the size where it exactly fills or fits (`other`), and the canvas
     *  edges while it is upright. */
    fun clip(t0: ClipTransform, bw: Double, bh: Double, other: Double, w: Double, h: Double, reach: Double): Pair<ClipTransform, Set<SnapGuide>> {
        val got = mutableSetOf<SnapGuide>()
        var (t, turns) = straight(t0, got)
        for (target in listOf(1.0, other)) if (abs(t.scale - target) < 0.035 * target) { t = t.copy(scale = target); got += SnapGuide.scale }
        t = middle(t, w, h, reach, got)
        if (SnapGuide.angle in got && !t.anchored) {
            var pw = bw * t.scale * t.sx; var ph = bh * t.scale * t.sy
            if (turns % 2 != 0L) { val s = pw; pw = ph; ph = s }
            if (SnapGuide.centerX !in got) {
                val left = w / 2 + t.x * w - pw / 2
                if (abs(left) < reach) { t = t.copy(x = (pw / 2 - w / 2) / w); got += SnapGuide.left }
                else if (abs(left + pw - w) < reach) { t = t.copy(x = (w / 2 - pw / 2) / w); got += SnapGuide.right }
            }
            if (SnapGuide.centerY !in got) {
                val top = h / 2 + t.y * h - ph / 2
                if (abs(top) < reach) { t = t.copy(y = (ph / 2 - h / 2) / h); got += SnapGuide.top }
                else if (abs(top + ph - h) < reach) { t = t.copy(y = (h / 2 - ph / 2) / h); got += SnapGuide.bottom }
            }
        }
        return t to got
    }
}
