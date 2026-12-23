// Ported from Bombocut/Model/CensorFX.swift (iOS 1.5 09 and 11): Censor Blur covers a part of the clip's own picture
// (the whole picture, a rectangle or an ellipse that can follow what is under it, every face, whole people, the eyes),
// Censor Bar puts a bar over the eyes. All areas live on the upright source picture (normalized, top-left origin, like
// TrackSample), so preview and export read the same numbers, and the analyses an iPhone made play here unchanged.
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin
import kotlin.math.sqrt

@Serializable enum class CensorStyle(val title: String) { pixels("Squares"), blur("Blur") }

/** The drawn area. `none`: no drawn area (only faces, people or eyes). */
@Serializable enum class CensorArea(val title: String) {
    whole("Whole picture"), rect("Rectangle"), ellipse("Ellipse"), none("None");
    val drawn: Boolean get() = this == rect || this == ellipse
}

/** A box on the upright source picture, normalized, top-left origin (x, y: its top-left corner). */
@KeepGeneratedSerializer @Serializable(with = CensorBoxKeep::class)
data class CensorBox(val x: Double = 0.35, val y: Double = 0.2, val w: Double = 0.3, val h: Double = 0.35, override val extra: Extra? = null) : Keeps {
    val rect: NRect get() = NRect(x, y, w, h)
    /** Kept on the picture, at least 2 % each way. */
    val tidy: CensorBox get() {
        val ww = w.coerceIn(0.02, 1.0); val hh = h.coerceIn(0.02, 1.0)
        return CensorBox(x.coerceIn(0.0, 1 - ww), y.coerceIn(0.0, 1 - hh), ww, hh)
    }
    companion object { fun of(r: NRect) = CensorBox(r.x, r.y, r.w, r.h) }
}

/** A plain rectangle (normalized or pixels, as the caller says): top-left corner and size. */
data class NRect(val x: Double, val y: Double, val w: Double, val h: Double) {
    val midX: Double get() = x + w / 2
    val midY: Double get() = y + h / 2
}

/** One shape to cover at a moment (normalized upright source, top-left origin). */
data class CensorRegion(val rect: NRect, val ellipse: Boolean)

/** The drawn area followed through the clip, kept with the effect for the footage it was made on. */
@KeepGeneratedSerializer @Serializable(with = CensorAreaTrackKeep::class)
data class CensorAreaTrack(val file: String, val t0: Double, val t1: Double, val anchor: Double, val box: CensorBox, val samples: List<TrackSample>, override val extra: Extra? = null) : Keeps

/** Every face found in the clip, each with its own path (source time, normalized upright source boxes). */
@KeepGeneratedSerializer @Serializable(with = CensorFaceTrackKeep::class)
data class CensorFaceTrack(val file: String, val t0: Double, val t1: Double, val faces: List<List<TrackSample>>, override val extra: Extra? = null) : Keeps

/** Where two eyes are at a moment (normalized upright source, top-left origin). */
@KeepGeneratedSerializer @Serializable(with = EyeSampleKeep::class)
data class EyeSample(val t: Double, val lx: Double, val ly: Double, val rx: Double, val ry: Double, override val extra: Extra? = null) : Keeps {
    val x: Double get() = (lx + rx) / 2
    val y: Double get() = (ly + ry) / 2
    val size: Double get() = maxOf(hypot(rx - lx, ry - ly), 0.005)

    companion object {
        fun mix(a: EyeSample, b: EyeSample, f: Double, t: Double) =
            EyeSample(t, a.lx + (b.lx - a.lx) * f, a.ly + (b.ly - a.ly) * f, a.rx + (b.rx - a.rx) * f, a.ry + (b.ry - a.ry) * f)
    }
}

/** Every pair of eyes found in the clip, one path each. */
@KeepGeneratedSerializer @Serializable(with = CensorEyeTrackKeep::class)
data class CensorEyeTrack(val file: String, val t0: Double, val t1: Double, val eyes: List<List<EyeSample>>, override val extra: Extra? = null) : Keeps

/** One bar over a pair of eyes in pixels of the picture, top-left origin (y down): middle, length, thickness, turn. */
data class EyeBar(val cx: Double, val cy: Double, val length: Double, val thickness: Double, val angle: Double)

enum class CensorTrackState { none, ready, stale }

@KeepGeneratedSerializer @Serializable(with = CensorFXKeep::class)
data class CensorFX(
    val blockSize: Double = 0.3,
    val style: CensorStyle = CensorStyle.pixels,
    val area: CensorArea = CensorArea.whole,
    val box: CensorBox = CensorBox(),
    val anchor: Double = 0.0,
    val track: Boolean = false,
    val target: CensorBox? = null,
    val boxAt: Double? = null,
    val scale: Boolean = false,
    val feather: Double = 0.2,
    val faces: Boolean = false,
    val people: Boolean = false,
    val eyes: Boolean = false,
    val eyeBlur: Boolean = false,
    val barThickness: Double = 0.4,
    val barWidth: Double = 0.4,
    val barColor: RGBA = RGBA.black,
    val areaTrack: CensorAreaTrack? = null,
    val faceTrack: CensorFaceTrack? = null,
    val eyeTrack: CensorEyeTrack? = null,
    override val extra: Extra? = null,
) : Keeps {
    /** The settings to remember for next time (the analyses belong to one clip). */
    val remembered: CensorFX get() = copy(areaTrack = null, faceTrack = null, eyeTrack = null, eyes = false, eyeBlur = false,
        track = false, target = null, boxAt = null, faces = false, people = false, area = if (area.drawn) area else CensorArea.whole)

    val coversWhole: Boolean get() = area == CensorArea.whole
    val coversNothing: Boolean get() = area == CensorArea.none && !faces && !people && !eyes && !eyeBlur

    /** Censor Bar ("Cenzura 2"): the same settings read as the bar over the eyes alone. */
    val asBar: CensorFX get() = copy(area = CensorArea.none, faces = false, people = false, eyeBlur = false, track = false, eyes = true)

    /** An old Censor Blur that was only the bar over the eyes (before the bar became its own effect). */
    val onlyBar: Boolean get() = eyes && area == CensorArea.none && !faces && !people && !eyeBlur

    /** The box the tracker follows: the picked target, or the area itself. */
    val followed: CensorBox get() = target ?: box

    /** Where the area was placed (the moment its offset from the followed thing is measured at). */
    val placedAt: Double get() = if (target == null) anchor else (boxAt ?: anchor)

    fun areaState(file: String, t0: Double, t1: Double): CensorTrackState {
        val tr = areaTrack ?: return CensorTrackState.none
        if (tr.file != file || tr.box != followed || abs(tr.anchor - anchor) > 1e-3) return CensorTrackState.stale
        if (t0 < tr.t0 - REACH || t1 > tr.t1 + REACH) return CensorTrackState.stale
        return CensorTrackState.ready
    }

    fun faceState(file: String, t0: Double, t1: Double): CensorTrackState {
        val tr = faceTrack ?: return CensorTrackState.none
        if (tr.file != file || t0 < tr.t0 - REACH || t1 > tr.t1 + REACH) return CensorTrackState.stale
        return CensorTrackState.ready
    }

    fun eyeState(file: String, t0: Double, t1: Double): CensorTrackState {
        val tr = eyeTrack ?: return CensorTrackState.none
        if (tr.file != file || t0 < tr.t0 - REACH || t1 > tr.t1 + REACH) return CensorTrackState.stale
        return CensorTrackState.ready
    }

    /** The eye bars at source time `s` on an upright picture of w x h pixels. */
    fun eyeBars(s: Double, file: String?, w: Double, h: Double): List<EyeBar> =
        if (!eyes) emptyList() else eyesNow(s, file).map { CensorEyes.bar(it, w, h, barThickness, barWidth) }

    /** Every pair of eyes seen around source time `s`. */
    fun eyesNow(s: Double, file: String?): List<EyeSample> {
        val tr = eyeTrack ?: return emptyList()
        if (file == null || tr.file != file) return emptyList()
        return tr.eyes.mapNotNull { path ->
            val first = path.firstOrNull() ?: return@mapNotNull null
            val last = path.last()
            if (s < first.t - CensorFaces.HOLD || s > last.t + CensorFaces.HOLD) null else CensorEyes.sample(path, s)
        }
    }

    /** Eyes only: a soft ellipse over each pair of eyes, on an upright picture of w x h pixels. */
    fun eyeAreas(s: Double, file: String?, w: Double, h: Double): List<NRect> =
        if (!eyeBlur) emptyList() else eyesNow(s, file).map { CensorEyes.area(it, w, h) }

    /** The drawn area at source time `s` (moved the way the followed thing moved since it was placed). */
    fun areaBox(s: Double, file: String?): NRect = moved(box, placedAt, s, file)

    /** The picked target at source time `s`, null when the area follows itself. */
    fun targetBox(s: Double, file: String?): NRect? = target?.let { moved(it, anchor, s, file) }

    private fun moved(b: CensorBox, ref: Double, s: Double, file: String?): NRect {
        val tr = areaTrack
        if (!track || tr == null || file == null || tr.file != file || tr.box != followed || abs(tr.anchor - anchor) >= 1e-3) return b.rect
        val now = sample(tr.samples, s) ?: return b.rect
        val then = sample(tr.samples, ref) ?: return b.rect
        var w = b.w; var h = b.h
        if (scale) {
            val k = sqrt((now.w * now.h) / maxOf(then.w * then.h, 1e-8)).coerceIn(0.33, 3.0)
            w *= k; h *= k
        }
        val cx = b.x + b.w / 2 + (now.x - then.x); val cy = b.y + b.h / 2 + (now.y - then.y)
        return NRect(cx - w / 2, cy - h / 2, w, h)
    }

    /** The face boxes at source time `s` (each a little bigger than the face, to cover hair and chin). */
    fun faceBoxes(s: Double, file: String?): List<NRect> {
        val tr = faceTrack
        if (!faces || tr == null || file == null || tr.file != file) return emptyList()
        return tr.faces.mapNotNull { path ->
            val first = path.firstOrNull() ?: return@mapNotNull null
            if (s < first.t - CensorFaces.HOLD || s > path.last().t + CensorFaces.HOLD) null else sample(path, s)?.let { CensorFaces.cover(it) }
        }
    }

    /** Every shape to cover at source time `s` on an upright picture of w x h pixels. */
    fun regions(s: Double, file: String?, w: Double, h: Double): List<CensorRegion> {
        val out = ArrayList<CensorRegion>()
        if (area.drawn) out.add(CensorRegion(areaBox(s, file), area == CensorArea.ellipse))
        faceBoxes(s, file).forEach { out.add(CensorRegion(it, true)) }
        eyeAreas(s, file, w, h).forEach { out.add(CensorRegion(it, true)) }
        return out
    }

    companion object {
        /** Half a frame of slack at both ends. */
        const val REACH = 0.08

        /** A path at `s`, eased between its samples (held at the ends). */
        fun sample(path: List<TrackSample>, s: Double): TrackSample? {
            val first = path.firstOrNull() ?: return null
            val last = path.last()
            if (s <= first.t) return first
            if (s >= last.t) return last
            var lo = 0; var hi = path.size - 1
            while (hi - lo > 1) { val mid = (lo + hi) / 2; if (path[mid].t <= s) lo = mid else hi = mid }
            val a = path[lo]; val b = path[hi]
            val f = (s - a.t) / maxOf(b.t - a.t, 1e-9)
            return TrackSample(s, a.x + (b.x - a.x) * f, a.y + (b.y - a.y) * f, a.w + (b.w - a.w) * f, a.h + (b.h - a.h) * f)
        }
    }
}

/** Joins the faces found frame by frame into one path per face. */
object CensorFaces {
    const val HOLD = 0.4
    const val GAP = 0.6

    /** A face box made bigger for the censor: wider by a third, taller by a half, the middle a little higher. */
    fun cover(b: TrackSample): NRect {
        val w = b.w * 1.35; val h = b.h * 1.5
        val cy = b.y - b.h * 0.08
        return NRect(b.x - w / 2, cy - h / 2, w, h)
    }

    /** Frames of found faces (time, boxes as TrackSample centers) to paths (iOS CensorFaces.link). */
    fun link(frames: List<Pair<Double, List<TrackSample>>>): List<List<TrackSample>> {
        val paths = ArrayList<ArrayList<TrackSample>>()
        for ((t, boxes) in frames.sortedBy { it.first }) {
            val taken = HashSet<Int>()
            for (b in boxes.sortedByDescending { it.w * it.h }) {
                var best: Pair<Int, Double>? = null
                for ((i, p) in paths.withIndex()) {
                    if (i in taken) continue
                    val last = p.lastOrNull() ?: continue
                    if (t - last.t > GAP || t <= last.t) continue
                    val d = hypot(b.x - last.x, b.y - last.y)
                    val size = maxOf(maxOf(b.w, b.h), maxOf(last.w, last.h))
                    val ratio = (b.w * b.h) / maxOf(last.w * last.h, 1e-6)
                    if (d >= size || ratio <= 0.4 || ratio >= 2.5) continue
                    if (best == null || d < best.second) best = i to d
                }
                val s = b.copy(t = t)
                if (best != null) { paths[best.first].add(s); taken.add(best.first) }
                else { paths.add(arrayListOf(s)); taken.add(paths.size - 1) }
            }
        }
        return paths.map { smooth(it) }
    }

    /** A light moving average (3 sightings). */
    fun smooth(p: List<TrackSample>): List<TrackSample> {
        if (p.size <= 2) return p
        return p.indices.map { i ->
            val part = p.subList(maxOf(0, i - 1), minOf(p.size - 1, i + 1) + 1)
            val n = part.size.toDouble()
            TrackSample(p[i].t, part.sumOf { it.x } / n, part.sumOf { it.y } / n, part.sumOf { it.w } / n, part.sumOf { it.h } / n)
        }
    }
}

/** Censor stripe: pairs of eyes joined into paths, and the bar over them. */
object CensorEyes {
    /** The bar over eyes `e` on a picture of w x h pixels (top-left origin): along the eye line, 1.6 to 2.8 times
     *  the eyes' distance long, 0.3 to 1.1 times it tall. */
    fun bar(e: EyeSample, w: Double, h: Double, thickness: Double, width: Double): EyeBar {
        val ax = e.lx * w; val ay = e.ly * h; val bx = e.rx * w; val by = e.ry * h
        var dx = bx - ax; var dy = by - ay
        if (dx < 0) { dx = -dx; dy = -dy }
        val d = maxOf(hypot(dx, dy), 1.0)
        val k = width.coerceIn(0.0, 1.0); val t = thickness.coerceIn(0.0, 1.0)
        return EyeBar((ax + bx) / 2, (ay + by) / 2, d * (1.6 + 1.2 * k), d * (0.3 + 0.8 * t), atan2(dy, dx) + 0.0)
    }

    /** The patch over eyes `e` for Eyes only (normalized, top-left origin). */
    fun area(e: EyeSample, w0: Double, h0: Double): NRect {
        val w = maxOf(w0, 1.0); val h = maxOf(h0, 1.0)
        val dx = (e.rx - e.lx) * w; val dy = (e.ry - e.ly) * h
        val d = maxOf(hypot(dx, dy), 1.0)
        val a = atan2(dy, dx)
        val len = d * 2.4; val tall = d * 1.1
        val bw = abs(cos(a)) * len + abs(sin(a)) * tall; val bh = abs(sin(a)) * len + abs(cos(a)) * tall
        val cx = e.x * w; val cy = e.y * h
        return NRect((cx - bw / 2) / w, (cy - bh / 2) / h, bw / w, bh / h)
    }

    fun sample(path: List<EyeSample>, s: Double): EyeSample? {
        val first = path.firstOrNull() ?: return null
        val last = path.last()
        if (s <= first.t) return first
        if (s >= last.t) return last
        var lo = 0; var hi = path.size - 1
        while (hi - lo > 1) { val mid = (lo + hi) / 2; if (path[mid].t <= s) lo = mid else hi = mid }
        val a = path[lo]; val b = path[hi]
        return EyeSample.mix(a, b, (s - a.t) / maxOf(b.t - a.t, 1e-9), s)
    }

    /** Frames of found eye pairs to paths, the same way as faces; each pair keeps its eyes in the path's order. */
    fun link(frames: List<Pair<Double, List<EyeSample>>>): List<List<EyeSample>> {
        val paths = ArrayList<ArrayList<EyeSample>>()
        for ((t, pairs) in frames.sortedBy { it.first }) {
            val taken = HashSet<Int>()
            for (e in pairs.sortedByDescending { it.size }) {
                var best: Pair<Int, Double>? = null
                for ((i, p) in paths.withIndex()) {
                    if (i in taken) continue
                    val last = p.lastOrNull() ?: continue
                    if (t - last.t > CensorFaces.GAP || t <= last.t) continue
                    val d = hypot(e.x - last.x, e.y - last.y)
                    val ratio = e.size / last.size
                    if (d >= 2.5 * maxOf(e.size, last.size) || ratio <= 0.5 || ratio >= 2) continue
                    if (best == null || d < best.second) best = i to d
                }
                var s = e.copy(t = t)
                if (best != null) {
                    val last = paths[best.first].last()
                    if (hypot(s.lx - last.lx, s.ly - last.ly) > hypot(s.rx - last.lx, s.ry - last.ly)) s = EyeSample(s.t, s.rx, s.ry, s.lx, s.ly)
                    paths[best.first].add(s); taken.add(best.first)
                } else { paths.add(arrayListOf(s)); taken.add(paths.size - 1) }
            }
        }
        return paths.map { smooth(it) }
    }

    fun smooth(p: List<EyeSample>): List<EyeSample> {
        if (p.size <= 2) return p
        return p.indices.map { i ->
            val part = p.subList(maxOf(0, i - 1), minOf(p.size - 1, i + 1) + 1)
            val n = part.size.toDouble()
            EyeSample(p[i].t, part.sumOf { it.lx } / n, part.sumOf { it.ly } / n, part.sumOf { it.rx } / n, part.sumOf { it.ry } / n)
        }
    }
}

/** iOS 1.5 11: the tracker's path made calm (a median against one-frame jumps, then a short moving average). */
object CensorPath {
    fun steady(p: List<TrackSample>, spike: Int = 2, move: Double = 0.2, size: Double = 0.6): List<TrackSample> {
        if (p.size <= 2) return p
        val s = p.sortedBy { it.t }
        fun median(v: List<Double>, i: Int): Double {
            val part = v.subList(maxOf(0, i - spike), minOf(v.size - 1, i + spike) + 1).sorted()
            return part[part.size / 2]
        }
        val xs = s.map { it.x }; val ys = s.map { it.y }; val ws = s.map { it.w }; val hs = s.map { it.h }
        val mx = xs.indices.map { median(xs, it) }; val my = ys.indices.map { median(ys, it) }
        val mw = ws.indices.map { median(ws, it) }; val mh = hs.indices.map { median(hs, it) }
        val ts = s.map { it.t }
        fun average(v: List<Double>, i: Int, r: Double): Double {
            var lo = i; var hi = i
            while (lo > 0 && ts[i] - ts[lo - 1] <= r) lo--
            while (hi < v.size - 1 && ts[hi + 1] - ts[i] <= r) hi++
            val k = minOf(i - lo, hi - i)
            val part = v.subList(i - k, i + k + 1)
            return part.sum() / part.size
        }
        return s.indices.map { i -> TrackSample(ts[i], average(mx, i, move), average(my, i, move), average(mw, i, size), average(mh, i, size)) }
    }
}
