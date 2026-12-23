// The faces and eyes found in one finished frame (iOS CensorSight): what Censor Blur and Censor Bar on an adjustment
// layer cover. A detector misses a face now and then, so what the frames just before saw stays covered for a moment.
package cz.krechler.bombocut.model

import kotlin.math.hypot

data class CensorSight(val faces: List<TrackSample> = emptyList(), val eyes: List<EyeSample> = emptyList()) {
    companion object {
        /** How long a face or a pair of eyes stays covered after the detector last saw it (seconds). */
        const val HOLD = 0.35

        private fun touch(a: NRect, b: NRect) = a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h

        /** This frame's sightings plus the ones from `recent` frames (time, sight; before `t`, within HOLD) that nothing
         *  in this frame stands for. The newest of them wins. */
        fun merged(now: CensorSight, t: Double, recent: List<Pair<Double, CensorSight>>): CensorSight {
            val faces = now.faces.toMutableList(); val eyes = now.eyes.toMutableList()
            for ((rt, r) in recent.sortedByDescending { it.first }) {
                if (rt >= t - 1e-6 || rt < t - HOLD - 1e-6) continue
                for (f in r.faces) { val b = CensorFaces.cover(f); if (faces.none { touch(CensorFaces.cover(it), b) }) faces += f }
                for (e in r.eyes) if (eyes.none { hypot(it.x - e.x, it.y - e.y) < 2 * maxOf(it.size, e.size) }) eyes += e
            }
            return CensorSight(faces, eyes)
        }
    }
}

/** What has to be looked for in a finished frame. */
val CensorFX.looksForFaces: Boolean get() = faces && !coversWhole
val CensorFX.looksForEyes: Boolean get() = eyes || (eyeBlur && !coversWhole)

/** The shapes to cover in a finished frame of w x h pixels: the drawn area (on the frame, not followed there), the faces
 *  and the eyes found in it. */
fun CensorFX.liveRegions(s: CensorSight, w: Double, h: Double): List<CensorRegion> {
    val out = ArrayList<CensorRegion>()
    if (area.drawn) out += CensorRegion(box.tidy.rect, area == CensorArea.ellipse)
    if (faces) s.faces.mapTo(out) { CensorRegion(CensorFaces.cover(it), true) }
    if (eyeBlur) s.eyes.mapTo(out) { CensorRegion(CensorEyes.area(it, w, h), true) }
    return out
}

fun CensorFX.liveBars(s: CensorSight, w: Double, h: Double): List<EyeBar> =
    if (!eyes) emptyList() else s.eyes.map { CensorEyes.bar(it, w, h, barThickness, barWidth) }
