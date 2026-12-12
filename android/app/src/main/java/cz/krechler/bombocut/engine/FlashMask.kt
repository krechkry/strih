// TRANS-05 Flash Mask (iOS CutStyleRenderer.flashMaskShape): the silhouette of the clip coming in, found once in the
// first frame the transition shows and kept still (a freeze frame of the person). Android finds it with the stored
// subject masks (SubjectMasks, worked out once per file); with nobody found, or the mask not ready yet, a soft oval
// in the middle, like iOS.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.FlashMaskCut
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SubjectMask
import kotlin.math.exp
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.sqrt

object FlashMask {
    /** The Flash Mask settings of the transition into clip k, if it has that look. */
    fun settings(p: Project, k: Int): FlashMaskCut? =
        p.clips.getOrNull(k)?.cut?.style?.takeIf { it.kind == CutStyleKind.flashMask && k > 0 }?.flashMaskSettings

    /** The model iOS asks for (Custom has nothing painted here: the main subject). */
    fun kind(f: FlashMaskCut): SubjectMask.Kind = if (f.subject == SubjectMask.Kind.custom) SubjectMask.Kind.subject else f.subject

    /** Where clip k's frozen frame is in its footage: its first moment on the timeline. */
    fun sourceTime(p: Project, k: Int): Double = p.clips[k].retime.source(0.0)

    /** The stored mask clip k's silhouette is read from (a short span at its first frame; a picture: the picture). */
    fun source(p: Project, k: Int): MaskSource? {
        val f = settings(p, k) ?: return null
        val c = p.clips[k]
        if (c.isOff) return null
        if (c.still) return MaskSource(c.mediaFile, kind(f), 0.0, 0.0, still = true)
        val s = sourceTime(p, k)
        return MaskSource(c.mediaFile, kind(f), s, s + 0.1)
    }

    /**
     * The silhouette on the canvas, `mw` x `mh` (0...1, rows from the top), and the same blurred for the glow (iOS
     * blurs the shape by short side x (0.01 + 0.05 glow)).
     */
    fun shape(p: Project, k: Int, mw: Int, mh: Int): Pair<FloatArray, FloatArray> {
        val f = settings(p, k) ?: FlashMaskCut()
        val found = source(p, k)?.let { src ->
            val track = SubjectMasks.track(src) ?: return@let null
            val s = if (src.still) 0.0 else sourceTime(p, k)
            val raw = track.at(s)
            // nobody in the frame: the oval (iOS: no person found)
            if (raw.none { it > 0.5f }) return@let null
            SubjectMasks.placed(p.clips[k], s, p.canvas.aspect, raw, track.w, track.h, mw, mh)
        }
        val mask = found ?: oval(mw, mh)
        val g = f.glow.coerceIn(0.0, 1.0)
        val glow = if (g > 0.01) blur(mask, mw, mh, min(mw, mh) * (0.01 + 0.05 * g)) else FloatArray(mw * mh)
        return mask to glow
    }

    /** iOS fallback: white in the middle (radius 0.18 of the short side) fading out by 0.3. */
    fun oval(mw: Int, mh: Int): FloatArray {
        val short = min(mw, mh).toDouble()
        return FloatArray(mw * mh) { i ->
            val dx = (i % mw + 0.5) - mw / 2.0; val dy = (i / mw + 0.5) - mh / 2.0
            val r = sqrt(dx * dx + dy * dy)
            (1 - ((r - short * 0.18) / (short * 0.12)).coerceIn(0.0, 1.0)).toFloat()
        }
    }

    /** A Gaussian blur (separable, edges clamped like iOS clampedToExtent). */
    fun blur(m: FloatArray, w: Int, h: Int, sigma: Double): FloatArray {
        if (sigma < 0.3) return m.copyOf()
        val r = max(1, (sigma * 3).roundToInt())
        val k = FloatArray(2 * r + 1) { exp(-((it - r) * (it - r)) / (2 * sigma * sigma)).toFloat() }
        val sum = k.sum(); for (i in k.indices) k[i] /= sum
        val tmp = FloatArray(w * h); val out = FloatArray(w * h)
        for (y in 0 until h) for (x in 0 until w) {
            var a = 0f
            for (j in -r..r) a += k[j + r] * m[y * w + (x + j).coerceIn(0, w - 1)]
            tmp[y * w + x] = a
        }
        for (y in 0 until h) for (x in 0 until w) {
            var a = 0f
            for (j in -r..r) a += k[j + r] * tmp[(y + j).coerceIn(0, h - 1) * w + x]
            out[y * w + x] = a
        }
        return out
    }

    /** How the silhouette shows `p` into the transition (iOS flashMask): before the cut and after it. */
    /** `dark`: how much of the clip going out stays under the silhouette (a plain multiply, iOS 25b flashMaskDim). */
    data class Frame(val beforeCut: Boolean, val lit: Double, val scale: Double, val dark: Double, val flash: Double)

    /** How dark the clip going out gets under the lit silhouette at full light (iOS flashMaskDim): no more black frame. */
    const val dim = 0.65

    fun frame(f: FlashMaskCut, p: Double): Frame {
        val cut = f.cut
        if (p < cut) {
            val a = if (f.pop) cz.krechler.bombocut.model.CutStyleCurve.snappy(min(1.0, p / max(cut * 0.3, 0.01))) else 1.0
            val scale = if (f.pop) 0.86 + 0.14 * a + 0.04 * kotlin.math.sin(Math.PI * a) else 1.0
            return Frame(true, a, scale, 1 - (1 - dim) * a.coerceIn(0.0, 1.0), 0.0)
        }
        val q = min(1.0, (p - cut) / max((1 - cut) * f.flashLength.coerceIn(0.1, 1.0), 1e-3))
        val fade = (1 - q) * (1 - q)
        return Frame(false, fade, 1.0, 1.0, f.flash.coerceIn(0.0, 1.0) * fade)
    }
}
