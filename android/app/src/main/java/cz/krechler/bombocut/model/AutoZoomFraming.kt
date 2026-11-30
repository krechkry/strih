// Ported from Bombocut/Editor/Preview.swift (zoomWindow, zoomFraming, snapZoomMove, snapZoomSize, snap1D): what an
// AutoZoom framing shows on the unzoomed clip (canvas points, y down), and the snapping to the canvas edges and
// middle while it is dragged on the preview. Pure math, tested in AutoZoomFramingTest.
package cz.krechler.bombocut.model

import kotlin.math.abs

/** A rectangle in canvas points (x, y top-left, y down). */
data class CanvasBox(val x: Double, val y: Double, val w: Double, val h: Double) {
    val maxX get() = x + w
    val maxY get() = y + h
    val midX get() = x + w / 2
    val midY get() = y + h / 2
}

/** Canvas lines a framing snapped to (iOS Guide). */
enum class Guide { left, right, top, bottom, centerX, centerY }

object AutoZoomFraming {
    /** What framing `f` shows on the unzoomed clip placed by `t`, on a `cw` x `ch` canvas. */
    fun window(f: AutoZoom.Framing, t: ClipTransform, cw: Double, ch: Double): CanvasBox {
        val k = maxOf(f.zoom, 0.05)
        val cx = cw / 2 + t.x * cw + f.x * cw - t.x * cw / k
        val cy = ch / 2 + t.y * ch + f.y * ch - t.y * ch / k
        val ww = cw / k; val hh = ch / k
        return CanvasBox(cx - ww / 2, cy - hh / 2, ww, hh)
    }

    /** The framing whose window is centered on (cx, cy) at `zoom`. */
    fun framing(cx: Double, cy: Double, zoom: Double, t: ClipTransform, cw: Double, ch: Double): AutoZoom.Framing {
        val k = zoom
        return AutoZoom.Framing(zoom, (cx - cw / 2 - t.x * cw + t.x * cw / k) / cw, (cy - ch / 2 - t.y * ch + t.y * ch / k) / ch)
    }

    /** Moving a framing: its window snaps to the canvas edges and middle within `reach` points. */
    fun snapMove(f: AutoZoom.Framing, t: ClipTransform, cw: Double, ch: Double, reach: Double): Pair<AutoZoom.Framing, Set<Guide>> {
        val r = window(f, t, cw, ch)
        val sx = snap1D(listOf(0 - r.x to Guide.left, cw - r.maxX to Guide.right, cw / 2 - r.midX to Guide.centerX), reach)
        val sy = snap1D(listOf(0 - r.y to Guide.top, ch - r.maxY to Guide.bottom, ch / 2 - r.midY to Guide.centerY), reach)
        return f.copy(x = f.x + sx.first / cw, y = f.y + sy.first / ch) to setOfNotNull(sx.second, sy.second)
    }

    /** Resizing around the center (cx, cy): the edge closest to a canvas edge lands on it. */
    fun snapSize(zoom: Double, cx: Double, cy: Double, cw: Double, ch: Double, reach: Double): Pair<Double, Set<Guide>> {
        val hw = cw / zoom / 2; val hh = ch / zoom / 2
        val options = mutableListOf<Triple<Double, Double, Guide>>()
        if (cx > 1) options += Triple(abs(cx - hw), cw / (2 * cx), Guide.left)
        if (cw - cx > 1) options += Triple(abs(cw - (cx + hw)), cw / (2 * (cw - cx)), Guide.right)
        if (cy > 1) options += Triple(abs(cy - hh), ch / (2 * cy), Guide.top)
        if (ch - cy > 1) options += Triple(abs(ch - (cy + hh)), ch / (2 * (ch - cy)), Guide.bottom)
        val near = options.filter { it.first < reach && it.second >= 1 && it.second <= 4 }.minByOrNull { it.first }
            ?: return zoom to emptySet()
        return near.second to setOf(near.third)
    }

    /** The zoom the corner dragged to (qx, qy) asks for, around the window's center (cx, cy), or null. */
    fun cornerZoom(qx: Double, qy: Double, cx: Double, cy: Double, cw: Double, ch: Double): Double? {
        val zs = mutableListOf<Double>()
        if (qx - cx > 4) zs += cw / 2 / (qx - cx)
        if (qy - cy > 4) zs += ch / 2 / (qy - cy)
        if (zs.isEmpty()) return null
        return (zs.sum() / zs.size).coerceIn(1.0, 4.0)
    }

    private fun snap1D(options: List<Pair<Double, Guide>>, reach: Double): Pair<Double, Guide?> {
        val best = options.filter { abs(it.first) < reach }.minByOrNull { abs(it.first) } ?: return 0.0 to null
        return best.first to best.second
    }
}
