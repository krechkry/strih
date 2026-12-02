// Android side of iOS FrameCompositor.following (1.4): Track on a clip moves the placed picture so the tracked subject
// stays centered or where it was picked; "Fill, no borders" zooms so the picture always covers the canvas and keeps
// its edges outside; "Retain size" zooms so the subject keeps the size it had on one frame. Worked out in Media3's
// normalized device coordinates (-1..1, y up) of the canvas, as one more matrix after the clip's placement.
package cz.krechler.bombocut.model

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

object ClipFollow {
    /** 3 x 3 matrices row by row (a, b, c, d, e, f, 0, 0, 1). */
    fun times(a: DoubleArray, b: DoubleArray): DoubleArray = DoubleArray(9) { i ->
        val r = i / 3; val c = i % 3
        a[r * 3] * b[c] + a[r * 3 + 1] * b[3 + c] + a[r * 3 + 2] * b[6 + c]
    }

    private fun apply(m: DoubleArray, x: Double, y: Double) = (m[0] * x + m[1] * y + m[2]) to (m[3] * x + m[4] * y + m[5])
    private fun translate(dx: Double, dy: Double) = doubleArrayOf(1.0, 0.0, dx, 0.0, 1.0, dy, 0.0, 0.0, 1.0)
    private fun scaleAround(k: Double, cx: Double, cy: Double) = doubleArrayOf(k, 0.0, cx - k * cx, 0.0, k, cy - k * cy, 0.0, 0.0, 1.0)

    /**
     * The extra matrix (canvas NDC) for following `f`. `fit`: the source frame's NDC onto the canvas (Presentation,
     * fit or fill), `place`: the clip's own placement after it, `stab`: the stabilization on the source (or null).
     */
    fun correction(f: Follow, fit: DoubleArray, place: DoubleArray, stab: DoubleArray?): DoubleArray {
        if (f.mode == FollowMode.off) return translate(0.0, 0.0)
        var m = times(place, fit)
        val withStab = if (stab != null) times(m, stab) else m
        // a source point (0..1 from the top-left) on the canvas
        fun onCanvas(p: Pair<Double, Double>) = apply(withStab, 2 * p.first - 1, 1 - 2 * p.second)
        val now = onCanvas(f.now)
        val target = if (f.mode == FollowMode.center) 0.0 to 0.0 else onCanvas(f.start)
        var out = translate(target.first - now.first, target.second - now.second)
        m = times(out, m)
        // the picture's box on the canvas
        fun rect(mm: DoubleArray): DoubleArray {
            val pts = listOf(-1.0 to -1.0, 1.0 to -1.0, 1.0 to 1.0, -1.0 to 1.0).map { apply(mm, it.first, it.second) }
            return doubleArrayOf(pts.minOf { it.first }, pts.minOf { it.second }, pts.maxOf { it.first }, pts.maxOf { it.second })
        }
        if (f.grow > 0) {
            // retain size: covering the canvas on the reference frame, then zoomed by how much the subject shrank or grew
            val r = rect(m)
            val cover = max(2 / max(r[2] - r[0], 1e-6), 2 / max(r[3] - r[1], 1e-6))
            val k = max(cover, 1.0) * f.grow
            if (abs(k - 1) > 1e-4) out = times(scaleAround(k, target.first, target.second), out)
        } else if (f.fill) {
            // no borders: grow until it covers the canvas (and enough for the subject's whole path), edges kept outside
            var r = rect(m)
            val cover = max(2 / max(r[2] - r[0], 1e-6), 2 / max(r[3] - r[1], 1e-6))
            val sx = min(f.span.first, 0.33); val sy = min(f.span.second, 0.33)
            val need = max(2 / max((r[2] - r[0]) * (1 - 2 * sx), 1e-6), 2 / max((r[3] - r[1]) * (1 - 2 * sy), 1e-6))
            val k = maxOf(cover, need, 1.0)
            if (k > 1.0001) {
                out = times(scaleAround(k, 0.0, 0.0), out)
                r = rect(times(out, times(place, fit)))
            }
            var dx = 0.0; var dy = 0.0
            if (r[0] > -1) dx = -1 - r[0] else if (r[2] < 1) dx = 1 - r[2]
            if (r[1] > -1) dy = -1 - r[1] else if (r[3] < 1) dy = 1 - r[3]
            out = times(translate(dx, dy), out)
        }
        return out
    }

    /** Presentation's fit (or fill) of a source of aspect `src` (w / h) into a canvas of aspect `canvas`, in NDC. */
    fun fit(src: Double, canvas: Double, fill: Boolean): DoubleArray {
        val wide = src > canvas
        val (kx, ky) = if (wide != fill) 1.0 to canvas / src else src / canvas to 1.0
        return doubleArrayOf(kx, 0.0, 0.0, 0.0, ky, 0.0, 0.0, 0.0, 1.0)
    }

    /** Samples of a followed patch (Analyzer.pin: middle, turn, zoom) as subject boxes of `box` w x h, grown with it. */
    fun samples(pins: List<PinSample>, boxW: Double, boxH: Double): List<TrackSample> =
        pins.map { p -> val k = kotlin.math.exp(p.z); TrackSample(p.t, p.x, p.y, boxW * k, boxH * k) }
}
