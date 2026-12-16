// Ported from Bombocut/Model/Pin.swift (iOS v1.4): PinPath (a pinned overlay's point on the canvas over timeline time,
// apply / remove), PinPath.make and OverlayPin.sample. The clip's placement on the canvas is Android's own
// (ClipMap: fit / fill, stabilization, the clip's move / zoom / turn), the same numbers iOS gets from
// FrameCompositor.placement for what Android draws (AutoZoom too; no anchor, 3D or subject follow yet).
package cz.krechler.bombocut.model

import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.sin

/** The followed point at source time s (linear between samples, held past the ends). */
fun OverlayPin.sample(s: Double): PinSample? {
    val first = samples.firstOrNull() ?: return null
    val last = samples.last()
    if (s <= first.t) return first
    if (s >= last.t) return last
    var lo = 0; var hi = samples.size - 1
    while (hi - lo > 1) { val mid = (lo + hi) / 2; if (samples[mid].t <= s) lo = mid else hi = mid }
    val a = samples[lo]; val b = samples[hi]
    val f = (s - a.t) / maxOf(b.t - a.t, 1e-9)
    fun mix(u: Double, v: Double) = u + (v - u) * f
    return PinSample(s, mix(a.x, b.x), mix(a.y, b.y), mix(a.a, b.a), mix(a.z, b.z))
}

/** The footage a pin follows (old pins name a clip: its file). */
fun Project.pinMedia(pin: OverlayPin): String? = pin.media ?: pin.clip?.let { id -> clips.firstOrNull { it.id == id }?.mediaFile }

/** Where a clip's footage lands on the canvas at one source moment: an affine map (a, b, c, d, e, f: x' = a x + b y + c,
 *  y' = d x + e y + f) from the upright source (0..1, top-left origin) to the canvas (fractions from its middle, y down). */
object ClipMap {
    fun map(c: Clip, s: Double, canvasAspect: Double): DoubleArray {
        val A = maxOf(canvasAspect, 1e-6)
        val sa = maxOf(c.aspect ?: A, 1e-6)
        // source 0..1, y down -> centered, y up, height 1
        var m = doubleArrayOf(sa, 0.0, -sa / 2, 0.0, -1.0, 0.5)
        // stabilization (iOS placement's stabT): zoom and turn, shift, the clip's zoom
        c.stabilization?.curve(sa)?.let { curve ->
            val p = curve.pose(s)
            val k = exp(p.z) * p.crop
            val co = cos(p.a); val si = sin(p.a)
            m = times(doubleArrayOf(k * co, -k * si, p.crop * p.x * sa, k * si, k * co, p.crop * p.y), m)
        }
        // fitted into the canvas (fill: covering it)
        val f = if (c.fill) maxOf(A / sa, 1.0) else minOf(A / sa, 1.0)
        m = times(doubleArrayOf(f, 0.0, 0.0, 0.0, f, 0.0), m)
        // the clip's own move / zoom / turn (ClipPlacement works in device coordinates: x / (A/2), y / (1/2))
        var tr = c.look(s).transform
        c.autoZoom?.let { z -> tr = z.apply(tr, (c.retime.local(s) / maxOf(c.duration, 0.01)).coerceIn(0.0, 1.0)) }
        val v = cz.krechler.bombocut.engine.ClipPlacement.values(tr, Math.round(1000 * A).toInt(), 1000)
        val ndc = doubleArrayOf(2 / A, 0.0, 0.0, 0.0, 2.0, 0.0)
        val place = doubleArrayOf(v[0].toDouble(), v[1].toDouble(), v[2].toDouble(), v[3].toDouble(), v[4].toDouble(), v[5].toDouble())
        // device coordinates (y up) -> canvas fractions from the middle (y down)
        val back = doubleArrayOf(0.5, 0.0, 0.0, 0.0, -0.5, 0.0)
        var device = times(place, times(ndc, m))
        // Track on the clip: the picture moved to follow its subject (ClipPlacement, iOS FrameCompositor.following)
        c.tracking?.curve()?.let { curve ->
            val fit = ClipFollow.fit(sa, A, c.fill)
            val stab = c.stabilization?.curve(sa)?.let { sc -> cz.krechler.bombocut.engine.ClipPlacement.stabValues(sc.pose(s), sa).map { it.toDouble() }.toDoubleArray() }
            val corr = ClipFollow.correction(curve.follow(s), fit, v.map { it.toDouble() }.toDoubleArray(), stab)
            device = times(doubleArrayOf(corr[0], corr[1], corr[2], corr[3], corr[4], corr[5]), device)
        }
        return times(back, device)
    }

    /** a after b. */
    fun times(a: DoubleArray, b: DoubleArray) = doubleArrayOf(
        a[0] * b[0] + a[1] * b[3], a[0] * b[1] + a[1] * b[4], a[0] * b[2] + a[1] * b[5] + a[2],
        a[3] * b[0] + a[4] * b[3], a[3] * b[1] + a[4] * b[4], a[3] * b[2] + a[4] * b[5] + a[5],
    )

    fun apply(m: DoubleArray, x: Double, y: Double) = (m[0] * x + m[1] * y + m[2]) to (m[3] * x + m[4] * y + m[5])

    fun inverse(m: DoubleArray): DoubleArray? {
        val det = m[0] * m[4] - m[1] * m[3]
        if (kotlin.math.abs(det) < 1e-12) return null
        val a = m[4] / det; val b = -m[1] / det; val d = -m[3] / det; val e = m[0] / det
        return doubleArrayOf(a, b, -(a * m[2] + b * m[5]), d, e, -(d * m[2] + e * m[5]))
    }
}

/** A pinned overlay's point on the canvas over timeline time: where it is (canvas fractions from the center, like
 *  ClipTransform), how it is turned and how big it is, worked out through the clip's placement. */
data class PinPath(
    val t: List<Double>, val x: List<Double>, val y: List<Double>, val a: List<Double>, val z: List<Double>,
    val ref: List<Double>, val position: Boolean, val rotation: Boolean, val scale: Boolean,
) {
    fun at(s: Double): List<Double> {
        if (t.isEmpty()) return ref
        if (s <= t.first()) return listOf(x[0], y[0], a[0], z[0])
        val n = t.size - 1
        if (s >= t.last()) return listOf(x[n], y[n], a[n], z[n])
        var lo = 0; var hi = n
        while (hi - lo > 1) { val mid = (lo + hi) / 2; if (t[mid] <= s) lo = mid else hi = mid }
        // a gap (footage the point isn't in plays there): it stays where it was last
        if (t[hi] - t[lo] > 0.06) return listOf(x[lo], y[lo], a[lo], z[lo])
        val f = (s - t[lo]) / maxOf(t[hi] - t[lo], 1e-9)
        fun mix(v: List<Double>) = v[lo] + (v[hi] - v[lo]) * f
        return listOf(mix(x), mix(y), mix(a), mix(z))
    }

    /** The overlay's own placement at timeline time `now`, moved with the point (A: canvas width / height). */
    fun apply(tr: ClipTransform, now: Double, A: Double): ClipTransform {
        val p = at(now); val r = ref
        val da = if (rotation) p[2] - r[2] else 0.0
        val k = if (scale) exp(p[3] - r[3]) else 1.0
        var out = tr
        if (position) {
            // the overlay keeps its offset from the point, turning and growing with it (canvas height = 1)
            val ox = (tr.x - r[0]) * A; val oy = tr.y - r[1]
            val c = cos(da); val s = sin(da)
            out = out.copy(x = p[0] + (c * ox - s * oy) * k / A, y = p[1] + (s * ox + c * oy) * k)
        }
        return out.copy(rotation = out.rotation + da, scale = out.scale * k)
    }

    /** The other way round: the overlay's own placement that shows `shown` at `now`. */
    fun remove(shown: ClipTransform, now: Double, A: Double): ClipTransform {
        val p = at(now); val r = ref
        val da = if (rotation) p[2] - r[2] else 0.0
        val k = if (scale) exp(p[3] - r[3]) else 1.0
        var out = shown
        if (position) {
            val nx = (shown.x - p[0]) * A; val ny = shown.y - p[1]
            val c = cos(-da); val s = sin(-da)
            out = out.copy(x = r[0] + (c * nx - s * ny) / k / A, y = r[1] + (s * nx + c * ny) / k)
        }
        return out.copy(rotation = out.rotation - da, scale = out.scale / k)
    }

    companion object {
        /** The path of a pinned overlay over its whole span: on every frame where a main clip plays the pinned footage,
         *  the point is mapped through that clip's placement. */
        fun make(o: Overlay, p: Project, A: Double): PinPath? {
            val pin = o.pin ?: return null
            val media = p.pinMedia(pin) ?: return null
            val first = pin.samples.firstOrNull() ?: return null
            val last = pin.samples.last()
            val clips = p.clips
            if (clips.isEmpty()) return null
            val starts = p.clipStarts
            fun plays(c: Clip) = c.mediaFile == media && !c.still && p.stack(c.id) == null
            val tt = mutableListOf<Double>(); val xs = mutableListOf<Double>(); val ys = mutableListOf<Double>()
            val aa = mutableListOf<Double>(); val zz = mutableListOf<Double>()
            var used: Int? = null
            val step = 1.0 / 30
            var now = o.start
            var j = 0
            while (true) {
                // the clip showing at `now` (in a crossfade, the one before up to its middle)
                while (j + 1 < clips.size && now >= (starts[j + 1] + starts[j] + clips[j].duration) / 2) j += 1
                val c = clips[j]
                val local = now - starts[j]
                if (plays(c) && local >= -0.001 && local <= c.duration + 0.001) {
                    val lc = local.coerceIn(0.0, c.duration)
                    val s = c.retime.source(lc)
                    if (s >= first.t - slack && s <= last.t + slack) point(pin, s, c, A)?.let { q ->
                        var angle = q[2]
                        // no jumps where the angle passes 180 degrees
                        aa.lastOrNull()?.let { prev -> angle = prev + Math.IEEEremainder(angle - prev, 2 * Math.PI) }
                        tt += now; xs += q[0]; ys += q[1]; aa += angle; zz += q[3]
                        if (used == null) used = j
                    }
                }
                if (now >= o.end) break
                now = minOf(now + step, o.end)
            }
            val u = used ?: return null
            // the picked frame, through a clip that shows it (else through the first one under the overlay)
            val shows = clips.indexOfFirst { c ->
                if (!plays(c)) false else { val l = c.retime.local(pin.ref); l >= -0.001 && l <= c.duration + 0.001 }
            }.takeIf { it >= 0 }
            val rc = clips[shows ?: u]
            val r = point(pin, pin.ref, rc, A) ?: return null
            val a0 = aa[0]
            return PinPath(tt, xs, ys, aa, zz, listOf(r[0], r[1], a0 + Math.IEEEremainder(r[2] - a0, 2 * Math.PI), r[3]),
                           pin.position, pin.rotation, pin.scale)
        }

        /** Source seconds a sample may be away from the tracked part and still count as tracked. */
        const val slack = 0.05

        /** The point at source time s of clip c, on the canvas (fractions from the middle, y down), with its turn and
         *  size from a short arrow along it. */
        fun point(pin: OverlayPin, s: Double, c: Clip, A: Double): List<Double>? {
            val p = pin.sample(s) ?: return null
            val sa = c.aspect ?: A
            val m = ClipMap.map(c, s, A)
            val len = 0.05 * exp(p.z)
            val head = ClipMap.apply(m, p.x + cos(p.a) * len / sa, p.y + sin(p.a) * len)
            val tail = ClipMap.apply(m, p.x, p.y)
            // in canvas pixels (height 1, width A) for the turn and the size
            val vx = (head.first - tail.first) * A; val vy = head.second - tail.second
            return listOf(tail.first, tail.second, atan2(vy, vx), ln(maxOf(hypot(vx, vy), 1e-6)))
        }

        private val cache = java.util.Collections.synchronizedMap(object : LinkedHashMap<Int, PinPath?>(16, 0.75f, true) {
            override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Int, PinPath?>?) = size > 32
        })

        /** make, remembered while the pin, the overlay's timing and the clips stay the same. */
        fun cached(o: Overlay, p: Project, A: Double): PinPath? {
            val key = java.util.Objects.hash(o.pin, o.start, o.end, p.clips, p.stacks, A)
            if (cache.containsKey(key)) return cache[key]
            return make(o, p, A).also { cache[key] = it }
        }
    }
}

/** Where an overlay shows at timeline time t: its own placement (keyframes), moved with its point when pinned, then its
 *  AutoZoom (a clip copied as an overlay brings its own). */
fun Project.shownPose(o: Overlay, t: Double): Pair<ClipTransform, Double> {
    val (tr, op) = pinnedPose(o, t)
    val z = o.autoZoom?.takeIf { o.duration > 0.01 } ?: return tr to op
    return z.apply(tr, ((t - o.start) / o.duration).coerceIn(0.0, 1.0)) to op
}

private fun Project.pinnedPose(o: Overlay, t: Double): Pair<ClipTransform, Double> {
    val (tr, op) = o.pose(t)
    if (o.pin == null) return tr to op
    val path = PinPath.cached(o, this, canvas.aspect) ?: return tr to op
    return path.apply(tr, t, canvas.aspect) to op
}
