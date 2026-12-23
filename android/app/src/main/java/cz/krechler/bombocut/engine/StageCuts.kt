// The transition looks (iOS CutStyleRenderer): Flash, Camera Shake, Film Light Leak, Glitch Flash, Flash Mask, Inverted
// Frame and the Subject Slide Ins, drawn from the finished pictures of both clips.
package cz.krechler.bombocut.engine

import android.opengl.GLES20
import cz.krechler.bombocut.model.CutStyle
import cz.krechler.bombocut.model.CutStyleCurve
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.FlashCut
import cz.krechler.bombocut.model.FlashMaskCut
import cz.krechler.bombocut.model.GlitchCut
import cz.krechler.bombocut.model.InvertCut
import cz.krechler.bombocut.model.LeakCut
import cz.krechler.bombocut.model.Place
import cz.krechler.bombocut.model.RGBA
import cz.krechler.bombocut.model.ShakeCut
import cz.krechler.bombocut.model.SlideInCut
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.sin

class StageCuts(private val r: StageRenderer) {
    private val d get() = r.d
    private val gl get() = r.gl
    private val w get() = r.W.toDouble()
    private val h get() = r.H.toDouble()

    private fun unit(x: Double) = x.coerceIn(0.0, 1.0)
    private fun rgb(c: RGBA) = floatArrayOf(c.r.toFloat(), c.g.toFloat(), c.b.toFloat())

    /** The transition into `q`, `local` seconds in. The pictures stay the caller's; the result is a new one. */
    fun draw(s: CutStyle, out: Tex, into: Tex, local: Double, length: Double, q: CompositionBuilder.Placed): Tex {
        val len = max(length, 1e-3)
        val p = (local / len).coerceIn(0.0, 1.0)
        return when (s.kind) {
            CutStyleKind.flash -> flash(s.flashSettings, out, into, p)
            CutStyleKind.shake -> shake(s.shakeSettings, out, into, local, len)
            CutStyleKind.lightLeak -> leak(s.leakSettings, out, into, p)
            CutStyleKind.glitch -> glitch(s.glitchSettings, out, into, p, local)
            CutStyleKind.flashMask -> flashMask(s.flashMaskSettings, out, into, local, len, q)
            CutStyleKind.invertFrame -> invert(s.invertSettings, out, into, local, len)
            CutStyleKind.subjectSlideUp, CutStyleKind.subjectSlideDown, CutStyleKind.subjectSlideLeft, CutStyleKind.subjectSlideRight ->
                slide(s.slideInSettings, out, into, local, len, q)
        }
    }

    /** Brighter by `stops`, then `k` of the way over to a color; `glow`: how strong the picture's own glow is before that. */
    private fun expose(img: Tex, stops: Double, k: Double, color: RGBA, glow: Double = 0.0): Tex {
        val soft = if (glow > 0) d.blurred(img, d.short * 0.04) else null
        val to = d.canvas()
        gl.pass(StageShaders.EXPOSE, img.tex, to) { g ->
            g.setSamplerTexIdUniform("uGlow", soft ?: img.tex, 1)
            g.setFloatUniform("uGlowK", if (soft == null) 0f else glow.toFloat())
            g.setFloatUniform("uGain", 2.0.pow(stops).toFloat()); g.setFloatUniform("uK", k.toFloat())
            g.setFloatsUniform("uColor", rgb(color))
        }
        return to
    }

    private fun flash(f: FlashCut, out: Tex, into: Tex, p: Double): Tex {
        val pk = f.peak.coerceIn(0.1, 0.9)
        // the clips switch at the brightest moment, hidden under the flash
        val img = if (p < pk) out else into
        val a = CutStyleCurve.flash(p, pk)
        val glow = a * unit(f.glow); val k = a * unit(f.intensity)
        if (glow <= 0.01 && k <= 0.001) return d.copy(img)
        return expose(img, if (k > 0.001) k * 2 else 0.0, if (k > 0.001) min(1.0, k) else 0.0, f.color, if (glow > 0.01) glow * 1.5 else 0.0)
    }

    private fun shake(s: ShakeCut, out: Tex, into: Tex, local: Double, length: Double): Tex {
        fun map(u: Double): DoubleArray {
            val o = CutStyleCurve.shakePose(s, u, length, r.aspect)
            // the turn is counter-clockwise with y up
            val c = o.zoom * cos(o.turn); val n = o.zoom * sin(o.turn)
            return Place.then(Place.then(Place.move(-w / 2, -h / 2), Place.affine(c, -n, n, c, 0.0, 0.0)), Place.move(w / 2 + o.dx * w, h / 2 + o.dy * h))
        }
        val times = if (s.shutter > 1 && s.intensity > 0.001) Place.shutterTimes(local, s.shutter, r.live) { a, b ->
            val m = CutStyleCurve.shakePose(s, a.coerceIn(0.0, length), length, r.aspect); val n = CutStyleCurve.shakePose(s, b.coerceIn(0.0, length), length, r.aspect)
            hypot((n.dx - m.dx) * w, (n.dy - m.dy) * h) + (abs(n.turn - m.turn) + abs(n.zoom - m.zoom)) * hypot(w, h) / 2
        }.map { it.coerceIn(0.0, length) } else listOf(local)
        // the cut in the middle, at the hardest hit
        val (a, b) = times.partition { it < length / 2 }
        fun moved(img: Tex, us: List<Double>): Tex {
            val placed = d.place(Pic(img, w, h), us.map(::map)); val full = d.onto(r.bg, placed); d.done(placed); return full
        }
        if (b.isEmpty()) return moved(out, a)
        if (a.isEmpty()) return moved(into, b)
        val x = moved(out, a); val y = moved(into, b)
        return d.mix(x, y, b.size.toDouble() / times.size).also { d.done(x, y) }
    }

    /** Core Image reads a drawn color as sRGB and works in Rec. 709 with a gamma of 2.4: dark colors come out brighter. */
    private fun light(x: Double): Float = if (x <= 0) 0f else (if (x <= 0.04045) x / 12.92 else ((x + 0.055) / 1.055).pow(2.4)).pow(1 / 2.4).toFloat()

    private fun leak(l: LeakCut, out: Tex, into: Tex, p: Double): Tex {
        // the clips swap quickly under the brightest moment
        val x = unit((p - 0.44) / 0.12); val swap = x * x * (3 - 2 * x)
        val img = if (swap <= 0) out else if (swap >= 1) into else d.mix(out, into, swap)
        val k = CutStyleCurve.flash(p, 0.5) * unit(l.intensity)
        if (k <= 0.002) return if (img === out || img === into) d.copy(img) else img
        val colors = l.palette.colors
        val n = l.count.coerceIn(1, 6)
        val travel = 0.8 + 1.8 * unit(l.speed)
        val ps = FloatArray(24); val cs = FloatArray(24)
        for (i in 0 until n) {
            fun rnd(slot: Int) = CutStyleCurve.rand(l.seed, i * 16 + slot)
            val bw = w * (0.22 + 0.4 * rnd(0)); val bh = h * (0.45 + 0.9 * rnd(1))
            // each patch races across at its own pace, some the other way
            var f = 0.5 + (p - 0.5) * travel * (0.7 + 0.6 * rnd(3)) + (rnd(4) - 0.5) * 0.5
            if (rnd(5) > 0.7) f = 1 - f
            val c = colors[i % colors.size]; val b = k * (0.55 + 0.45 * rnd(6))
            ps[4 * i] = (-bw / 2 + (w + bw) * f).toFloat(); ps[4 * i + 1] = (h * rnd(2)).toFloat(); ps[4 * i + 2] = bw.toFloat(); ps[4 * i + 3] = bh.toFloat()
            // half as bright, so two patches on each other are not cut off before the blur
            cs[4 * i] = light(c.r * b) / 2; cs[4 * i + 1] = light(c.g * b) / 2; cs[4 * i + 2] = light(c.b * b) / 2
        }
        // the light is soft: a quarter of the pixels is plenty
        val lw = max(2, r.W / 4); val lh = max(2, r.H / 4)
        val light = r.tools.pool.get(lw, lh)
        gl.pass(StageShaders.LEAK, null, light, late = { g ->
            GLES20.glUniform4fv(g.getUniformLocation("uP[0]"), 6, ps, 0); GLES20.glUniform4fv(g.getUniformLocation("uC[0]"), 6, cs, 0)
        }) { g -> g.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat())) }
        val soft = d.blurred(light, d.short * 0.12 / 4, "st.leak") ?: light.tex
        val ww = k * k * 0.35
        val to = d.canvas()
        gl.pass(StageShaders.SCREEN, img.tex, to) { g ->
            g.setSamplerTexIdUniform("uB", soft, 1)
            g.setFloatsUniform("uWash", floatArrayOf(light(colors[0].r * ww), light(colors[0].g * ww), light(colors[0].b * ww)))
        }
        d.done(light); if (img !== out && img !== into) d.done(img)
        return to
    }

    private fun glitch(g: GlitchCut, out: Tex, into: Tex, p: Double, local: Double): Tex {
        val src = if (p < 0.5) out else into; val other = if (p < 0.5) into else out
        // 0 at both ends, 1 at the switch: the picture breaks up into it and builds back after it
        val chaos = CutStyleCurve.chaos(p)
        if (chaos <= 0.02) return d.copy(src)
        val frame = floor(local * 30).toInt()
        val block = max(2.0, w * (0.02 + 0.1 * unit(g.blockSize)) * (ceil(chaos * 5) / 5))
        val rnd = unit(g.randomness)
        val rows = min(12, (2 + 10 * rnd * chaos).toInt())
        val rs = FloatArray(48)
        for (i in 0 until rows) {
            fun j(slot: Int) = CutStyleCurve.rand(g.seed + frame, i * 4 + slot)
            rs[4 * i] = (floor(j(0) * h / block) * block).toFloat()
            rs[4 * i + 1] = (block * (1 + (j(1) * 3).toInt())).toFloat()
            // Swift rounds halves away from zero
            val x = (j(2) - 0.5) * 12 * rnd
            rs[4 * i + 2] = ((if (x < 0) -floor(-x + 0.5) else floor(x + 0.5)) * block).toFloat()
            rs[4 * i + 3] = if (j(3) < 0.45 * chaos) 2f else 1f
        }
        val split = w * 0.025 * unit(g.rgbSplit) * chaos
        val white = if (g.flash) max(0.0, 1 - abs(p - 0.5) / 0.09) else 0.0
        val to = d.canvas()
        gl.pass(StageShaders.GLITCH, src.tex, to, late = { q -> GLES20.glUniform4fv(q.getUniformLocation("uR[0]"), 12, rs, 0) }) { q ->
            q.setSamplerTexIdUniform("uB", other.tex, 1)
            q.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
            q.setFloatUniform("uBlock", block.toFloat()); q.setFloatUniform("uSplit", split.toFloat()); q.setFloatUniform("uWhite", (white * 0.85).toFloat())
        }
        return to
    }

    // MARK: Flash Mask

    /** The glowing silhouette over `base` (kept `dark` bright), `a` of the way in, `scale` from the middle. */
    private fun lit(base: Tex, f: FlashMaskCut, a: Double, scale: Double, dark: Double, mask0: Tex): Tex {
        val mask = if (abs(scale - 1) > 0.001) d.place(Pic(mask0, w, h), listOf(Place.pose(0.0, 0.0, scale, w, h))) else mask0
        val g = unit(f.glow)
        val halo = if (g > 0.01) d.blurred(mask, d.short * (0.01 + 0.05 * g)) else null
        val to = d.canvas()
        gl.pass(StageShaders.LIT, base.tex, to) { q ->
            q.setSamplerTexIdUniform("uMask", mask.tex, 1); q.setSamplerTexIdUniform("uHalo", halo ?: mask.tex, 2)
            q.setFloatUniform("uDark", dark.toFloat()); q.setFloatUniform("uLit", min(1.0, a).toFloat())
            q.setFloatUniform("uGlowK", if (halo == null) 0f else (0.6 + 0.9 * g).toFloat())
            q.setFloatsUniform("uColor", rgb(f.color))
        }
        if (mask !== mask0) d.done(mask)
        return to
    }

    private fun flashMask(f: FlashMaskCut, out: Tex, into: Tex, local: Double, length: Double, q: CompositionBuilder.Placed): Tex {
        val p = (local / length).coerceIn(0.0, 1.0)
        val track = CutMasks.source(q)?.let { SubjectMasks.track(it) }
        // the silhouette before the cut is the first frame the clip coming in shows, frozen
        val first = f.firstShown(q.start, length, r.frameTime)
        val still = track?.let { r.subjectOf(q, it, q.clip.retime.source(first), first) }
        val m = FlashMask.frame(f, p, f.showsInto(local, length), still != null)
        val base = if (m.beforeCut) out else into
        var img = base
        if (still != null && m.lit > 0.001) {
            // after the cut it moves with the person
            val live = if (m.beforeCut) still else r.subjectOf(q, track, q.clip.retime.source(local), local)
            if (live != null) img = lit(base, f, m.lit, m.scale, m.dark, live)
            if (live != null && live !== still) d.done(live)
        }
        if (still != null) d.done(still)
        if (m.flash <= 0.001) return if (img === base) d.copy(base) else img
        val res = expose(img, m.flash * 2, min(1.0, m.flash * 0.9), f.color)
        if (img !== base) d.done(img)
        return res
    }

    private fun invert(t: InvertCut, out: Tex, into: Tex, local: Double, length: Double): Tex {
        val s = t.shown(local, length, r.frameTime)
        val img = if (s.into) into else out
        if (!s.red && s.negative <= 0.001) return d.copy(img)
        val to = d.canvas()
        gl.pass(StageShaders.NEGATIVE, img.tex, to) { g ->
            g.setFloatUniform("uK", s.negative.toFloat()); g.setFloatUniform("uTint", unit(t.tintAmount).toFloat())
            g.setFloatUniform("uRed", if (s.red) 1f else 0f); g.setFloatsUniform("uColor", rgb(t.tint))
        }
        return to
    }

    private fun slide(s: SlideInCut, out: Tex, into: Tex, local: Double, length: Double, q: CompositionBuilder.Placed): Tex {
        val pose = s.pose((local / length).coerceIn(0.0, 1.0))
        // what stays behind the subject: the clip going out, the rest of the clip coming in filling in over it
        val behind = if (pose.fill <= 0.001) out else if (pose.fill >= 0.999) into else d.mix(out, into, pose.fill)
        val track = CutMasks.source(q)?.let { SubjectMasks.track(it) }
        // somebody in its first moment? else the whole picture slides in
        val somebody = track?.let { r.subjectOf(q, it, q.clip.retime.source(0.0), 0.0) }
        var layer = into
        if (somebody != null) {
            d.done(somebody)
            val now = r.subjectOf(q, track, q.clip.retime.source(local), local)
            layer = if (now == null) d.clear() else d.cut(into, now).also { d.done(now) }
        }
        fun map(u: Double) = s.pose((u / length).coerceIn(0.0, 1.0)).let { Place.move(it.dx * w, it.dy * h) }
        val still = abs(pose.dx) <= 1e-5 && abs(pose.dy) <= 1e-5
        val times = if (still || s.shutter <= 1) listOf(local) else Place.shutterTimes(local, s.shutter, r.live) { a, b ->
            val x = s.pose((a / length).coerceIn(0.0, 1.0)); val y = s.pose((b / length).coerceIn(0.0, 1.0))
            hypot((y.dx - x.dx) * w, (y.dy - x.dy) * h)
        }
        val moving = if (still) layer else d.place(Pic(layer, w, h), times.map(::map))
        val res = d.over(behind, moving)
        if (moving !== layer) d.done(moving)
        if (layer !== into) d.done(layer)
        if (behind !== out && behind !== into) d.done(behind)
        return res
    }
}

/** Where the masks of Flash Mask and the Subject Slide Ins come from: the clip coming in, over the frames it shows in them. */
object CutMasks {
    private fun source(c: cz.krechler.bombocut.model.Clip, length: Double): MaskSource? {
        val s = c.cut?.style ?: return null
        val kind = when {
            s.kind == CutStyleKind.flashMask -> s.flashMaskSettings.subject
            s.kind.slideEdge != null -> s.slideInSettings.subject
            else -> return null
        }.let { if (it == cz.krechler.bombocut.model.SubjectMask.Kind.custom || it == cz.krechler.bombocut.model.SubjectMask.Kind.magic) cz.krechler.bombocut.model.SubjectMask.Kind.subject else it }
        if (c.isOff) return null
        if (c.still) return MaskSource(c.mediaFile, kind, 0.0, 0.0, still = true)
        val rt = c.retime
        // Flash Mask: from its cut (a frame earlier: rounding), a slide: all of the transition
        val from = if (s.kind == CutStyleKind.flashMask) max(0.0, length * s.flashMaskSettings.cut - 0.04) else 0.0
        val a = rt.source(from); val b = rt.source(min(length, rt.outDuration))
        return MaskSource(c.mediaFile, kind, min(a, b), max(a, b) + 0.1)
    }

    /** For a clip as it is placed (the handles of its transition counted). */
    fun source(q: CompositionBuilder.Placed): MaskSource? = if (q.k <= 0 || q.window <= 0.001) null else source(q.clip, q.window)

    /** For clip k of a project. */
    fun source(p: cz.krechler.bombocut.model.Project, k: Int): MaskSource? {
        if (k <= 0 || k >= p.clips.size) return null
        val s = p.cutShape(k)
        val window = s.shrink + s.tail + s.head
        return if (window <= 0.001) null else source(p.clips[k].withHandles(s.head, 0.0), window)
    }
}
