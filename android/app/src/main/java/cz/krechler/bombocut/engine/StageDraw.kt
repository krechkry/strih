// The Stage's single steps: put a picture on the canvas, lay one over another, mix, cut by a mask, color, shadows. Every
// method draws into a fresh work texture of the pool and gives it back (the caller may return it with `done`).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.opengl.GLES20
import androidx.media3.common.util.GlProgram
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.ContactShadowFX
import cz.krechler.bombocut.model.DropShadowFX
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.Place
import cz.krechler.bombocut.model.SubjectMask
import java.nio.ByteBuffer
import java.nio.ByteOrder
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** A picture to be placed: its texture, its size in its own pixels (`w` x `h`, what the maps go by; the texture may hold
 *  fewer) and the see-through room around it (`pad` of those pixels each side). */
class Pic(val t: GlPasses.Target, val w: Double, val h: Double, val pad: Double = 0.0) {
    val roomW: Double get() = w + 2 * pad
    val roomH: Double get() = h + 2 * pad

    /** Canvas pixels to this texture's 0..1 (its bottom row at 0) for a picture placed by `map`; null: nothing to see. */
    fun inverse(map: DoubleArray): DoubleArray? =
        Place.inverse(map)?.let { Place.then(it, Place.affine(1 / roomW, 0.0, 0.0, -1 / roomH, pad / roomW, 1 - pad / roomH)) }
}

/** Only what a color table holds: two looks that differ in grain or glow share one. */
private val Effects.colorsOnly: Effects
    get() = Effects(exposure = exposure, contrast = contrast, saturation = saturation, temperature = temperature, tint = tint,
                    highlights = highlights, shadows = shadows, curve = curve, curveR = curveR, curveG = curveG, curveB = curveB,
                    hslHue = hslHue, hslSat = hslSat, hslLum = hslLum)

class StageDraw(private val tools: StageStore.Tools, val W: Int, val H: Int) {
    val gl get() = tools.gl
    val pool get() = tools.pool
    val short: Double = min(W, H).toDouble()

    fun canvas(): Tex = pool.get(W, H)
    fun done(vararg t: Tex) { for (x in t) pool.put(x) }

    private fun floats(m: DoubleArray, i: Int) = floatArrayOf(m[i].toFloat(), m[i + 1].toFloat(), m[i + 2].toFloat())

    /** `pic` placed by `maps` (several: the moments of an open shutter, averaged) on the canvas, or on the part of it from
     *  (x, y) of aw x ah pixels drawn into `to`. */
    fun place(pic: Pic, maps: List<DoubleArray>, alpha: Double = 1.0, to: Tex = canvas(), x: Double = 0.0, y: Double = 0.0,
              aw: Double = W.toDouble(), ah: Double = H.toDouble()): Tex {
        val inv = maps.mapNotNull { pic.inverse(it) }
        if (inv.isEmpty()) return clear(to)
        // a moment that doesn't show (its card turned away) is a see-through share of the exposure
        val share = alpha * inv.size / maps.size
        fun common(g: GlProgram) {
            g.setFloatsUniform("uArea", floatArrayOf(x.toFloat(), y.toFloat(), aw.toFloat(), ah.toFloat()))
            g.setFloatsUniform("uStep", floatArrayOf((aw / to.w).toFloat(), (ah / to.h).toFloat()))
            g.setFloatsUniform("uTexSize", floatArrayOf(pic.t.w.toFloat(), pic.t.h.toFloat()))
            g.setFloatUniform("uFine", if (inv.size == 1) 4f else 2f)
        }
        if (inv.size == 1) {
            gl.pass(StageShaders.PLACE1, pic.t.tex, to) { g ->
                common(g); g.setFloatUniform("uAlpha", share.toFloat())
                val m = inv[0]
                g.setFloatsUniform("uA", floats(m, 0)); g.setFloatsUniform("uB", floats(m, 3)); g.setFloatsUniform("uC", floats(m, 6))
            }
            return to
        }
        val parts = inv.chunked(StageShaders.MAPS)
        fun draw(part: List<DoubleArray>, t: Tex) {
            val v = FloatArray(StageShaders.MAPS * 9)
            part.forEachIndexed { k, m -> for (j in 0 until 9) v[k * 9 + j] = m[j].toFloat() }
            gl.pass(StageShaders.PLACE, pic.t.tex, t, late = { g -> GLES20.glUniform3fv(g.getUniformLocation("uM[0]"), StageShaders.MAPS * 3, v, 0) }) { g ->
                common(g); g.setFloatUniform("uN", part.size.toFloat()); g.setFloatUniform("uAlpha", share.toFloat())
            }
        }
        average(parts.size, { parts[it].size }, to) { i, t -> draw(parts[i], t) }
        return to
    }

    /** The weighted mean of `n` pictures drawn one after another. */
    fun average(n: Int, weight: (Int) -> Int, to: Tex, draw: (Int, Tex) -> Unit): Tex {
        if (n == 1) { draw(0, to); return to }
        var acc = pool.get(to.w, to.h); draw(0, acc)
        var sum = weight(0)
        for (i in 1 until n) {
            val next = pool.get(to.w, to.h); draw(i, next)
            sum += weight(i)
            val out = if (i == n - 1) to else pool.get(to.w, to.h)
            mix(acc, next, weight(i).toDouble() / sum, out)
            done(acc, next)
            acc = out
        }
        return to
    }

    fun clear(to: Tex = canvas(), r: Double = 0.0, g: Double = 0.0, b: Double = 0.0, a: Double = 0.0): Tex {
        gl.focus(to.fbo, to.w, to.h)
        GLES20.glClearColor((r * a).toFloat(), (g * a).toFloat(), (b * a).toFloat(), a.toFloat())
        GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        return to
    }

    fun copy(src: Tex, to: Tex = pool.get(src.w, src.h)): Tex { gl.pass(GlPasses.COPY, src.tex, to); return to }

    fun over(under: Tex, top: Tex, alpha: Double = 1.0, mode: BlendMode = BlendMode.normal, to: Tex = canvas()): Tex {
        gl.pass(StageShaders.OVER, under.tex, to) { g ->
            g.setSamplerTexIdUniform("uTop", top.tex, 1); g.setIntUniform("uMode", mode.ordinal); g.setFloatUniform("uAlpha", alpha.toFloat())
        }
        return to
    }

    /** The picture over the project's background color. */
    fun onto(bg: List<Double>, img: Tex, alpha: Double = 1.0, to: Tex = canvas()): Tex {
        gl.pass(StageShaders.ONTO, img.tex, to) { g ->
            g.setFloatsUniform("uBg", floatArrayOf(bg[0].toFloat(), bg[1].toFloat(), bg[2].toFloat())); g.setFloatUniform("uAlpha", alpha.toFloat())
        }
        return to
    }

    fun mix(a: Tex, b: Tex, k: Double, to: Tex = canvas()): Tex {
        gl.pass(StageShaders.MIX, a.tex, to) { g -> g.setSamplerTexIdUniform("uB", b.tex, 1); g.setFloatUniform("uK", k.toFloat()) }
        return to
    }

    /** `b` where the mask is, `a` elsewhere. */
    fun masked(a: Tex, b: Tex, mask: Tex, to: Tex = canvas()): Tex {
        gl.pass(StageShaders.MASKED, a.tex, to) { g -> g.setSamplerTexIdUniform("uB", b.tex, 1); g.setSamplerTexIdUniform("uMask", mask.tex, 2) }
        return to
    }

    /** The picture kept where the mask is (`matte`: the mask as white on black). */
    fun cut(a: Tex, mask: Tex, matte: Boolean = false, invert: Boolean = false, to: Tex = pool.get(a.w, a.h)): Tex {
        gl.pass(StageShaders.CUT, a.tex, to) { g ->
            g.setSamplerTexIdUniform("uMask", mask.tex, 1); g.setFloatUniform("uMatte", if (matte) 1f else 0f); g.setFloatUniform("uInvert", if (invert) 1f else 0f)
        }
        return to
    }

    /** The picture's plain colors, all of it opaque (black where nothing is). */
    fun unpremultiplied(a: Tex, to: Tex = pool.get(a.w, a.h)): Tex { gl.pass(StageShaders.STRAIGHT, a.tex, to); return to }

    /** A blur of any width with the edges held, null when it is too small to see. */
    fun blurred(src: Tex, sigma: Double, name: String = "st.blur"): Int? = gl.wideBlur(src.tex, src.w, src.h, sigma, name)

    /** What a Mask puts behind its subject: the picture blurred, drained, darkened. */
    fun behind(img: Tex, m: SubjectMask, to: Tex = canvas()): Tex {
        val src = if (m.blur > 0.001) blurred(img, m.blur * short * 0.03) ?: img.tex else img.tex
        gl.pass(StageShaders.BEHIND, src, to) { g -> g.setFloatUniform("uSat", (1 - m.desaturate).toFloat()); g.setFloatUniform("uDim", m.dim.toFloat()) }
        return to
    }

    // MARK: Colors

    private class Lut(val key: Any, val tex: Int, val n: Int, var last: Long)
    private val luts = HashMap<Any, Lut>()
    private val plans = HashMap<Any, Pair<Any, LookLut.Plan>>()
    private var frame = 0L

    /**
     * Adjust and a filter on a picture (then an outer look: nothing here, each step of the iPhone's order is its own
     * pass). `who`: whose colors; when their table changes from frame to frame (keyframes) a smaller one is worked out.
     */
    fun grade(img: Tex, e: Effects, filter: LookFilter?, who: Any): Tex? {
        val f = filter?.takeIf { it.strength > 0.001 }
        // a filter with a fine .cube of its own (Sony S-Log3) after curves or tones: a table each
        val fine = LookLut.ownSize(f, widest)
        if (fine != null && LookMath.needsTable(e)) {
            val a = grade(img, e, null, who) ?: return null
            return grade(a, Effects(), f, who to "filter").also { done(a) }
        }
        val what = e.colorsOnly to f
        val plan = plans[who]?.takeIf { it.first == what }?.second ?: (LookLut.plan(e, f) ?: return null).also { plans[who] = what to it }
        fun matrix(g: androidx.media3.common.util.GlProgram) {
            for ((i, n) in listOf("uR", "uG", "uB").withIndex()) g.setFloatsUniform(n, FloatArray(4) { plan.plain[i * 4 + it].toFloat() })
        }
        val to = pool.get(img.w, img.h)
        val table = plan.table
        if (table == null) { gl.pass(StageShaders.GRADE, img.tex, to) { matrix(it) }; return to }
        // what the table is made of (the matrix and the mix may move without it); a filter alone is one table for all clips
        val tones = LookMath.needsTable(e)
        val shared = if (!tones && f != null && f.own == null) "filter " + f.id else null
        val made: Any = shared ?: if (tones) e.colorsOnly.copy(exposure = 0.0, contrast = 0.0, saturation = 0.0, temperature = 0.0, tint = 0.0) to f
                                  else f!!.copy(strength = 1.0)
        val key = shared ?: who
        var l = luts[key]
        if (l == null || l.key != made) {
            val n = fine ?: if (l == null || frame - l.last > 1) LookLut.SIZE else AnimatedLook.N
            l = Lut(made, table(l?.tex, LookLut.texels(n, table), n), n, frame).also { luts[key] = it }
        }
        l.last = frame
        gl.pass(if (tools.hdr) StageShaders.GRADE_TABLE_HDR else StageShaders.GRADE_TABLE, img.tex, to) { g ->
            matrix(g)
            g.setSamplerTexIdUniform("uLut", l.tex, 1); g.setFloatUniform("uN", l.n.toFloat()); g.setFloatUniform("uMix", plan.mix.toFloat())
        }
        return to
    }

    private val widest: Int by lazy { IntArray(1).also { GLES20.glGetIntegerv(GLES20.GL_MAX_TEXTURE_SIZE, it, 0) }[0] }

    /** A color table as a picture, slices of blue side by side. */
    private fun table(old: Int?, px: FloatArray, n: Int): Int {
        val tex = old ?: IntArray(1).also { GLES20.glGenTextures(1, it, 0) }[0]
        GLES20.glActiveTexture(GLES20.GL_TEXTURE0)
        GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
        for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_LINEAR)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
        if (tools.deep) {
            val b = ByteBuffer.allocateDirect(px.size * 4).order(ByteOrder.nativeOrder()).asFloatBuffer().put(px).also { it.position(0) }
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, android.opengl.GLES30.GL_RGBA16F, n * n, n, 0, GLES20.GL_RGBA, GLES20.GL_FLOAT, b)
        } else {
            val b = ByteBuffer.allocateDirect(px.size)
            for (v in px) b.put((v.coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte())
            b.position(0)
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, n * n, n, 0, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, b)
        }
        return tex
    }

    // MARK: Shadows (iOS FXRenderer)

    /** Where a placed picture's corners are on the canvas: left, top, right, bottom. */
    fun bounds(pic: Pic, map: DoubleArray): DoubleArray? {
        val pts = listOf(-pic.pad to -pic.pad, pic.w + pic.pad to -pic.pad, pic.w + pic.pad to pic.h + pic.pad, -pic.pad to pic.h + pic.pad)
            .map { Place.apply(map, it.first, it.second) ?: return null }
        return doubleArrayOf(pts.minOf { it.first }, pts.minOf { it.second }, pts.maxOf { it.first }, pts.maxOf { it.second })
    }

    /** Drop Shadow under `img`; the shape is the picture placed by `maps`, the part outside the canvas too. */
    fun dropShadow(img: Tex, pic: Pic, maps: List<DoubleArray>, s: DropShadowFX, scale: Double): Tex {
        val a = s.opacity.coerceIn(0.0, 1.0) * s.color.a.coerceIn(0.0, 1.0)
        val (dx, dy, r0) = s.geometry(W.toDouble(), H.toDouble(), scale)
        val r = min(r0, 200.0)
        val box = maps.mapNotNull { bounds(pic, it) }
        if (a <= 0.001 || box.isEmpty()) return img
        // the part of the shape whose shadow can fall into the picture
        val m = 3 * r + 2
        val x0 = max(box.minOf { it[0] } - m, -dx - m); val y0 = max(box.minOf { it[1] } - m, -dy - m)
        val x1 = min(box.maxOf { it[2] } + m, W - dx + m); val y1 = min(box.maxOf { it[3] } + m, H - dy + m)
        if (x1 - x0 < 1 || y1 - y0 < 1) return img
        // a soft shadow needs few pixels
        val k = min(1.0, max(2.5 / max(r, 1e-6), 0.08))
        val sw = max(2, ceil((x1 - x0) * k).toInt()); val sh = max(2, ceil((y1 - y0) * k).toInt())
        val shape = place(pic, maps, to = pool.get(sw, sh), x = x0, y = y0, aw = x1 - x0, ah = y1 - y0)
        val soft = if (r * k > 0.3) gl.wideBlur(shape.tex, sw, sh, r * sh / (y1 - y0), "st.shadow") ?: shape.tex else shape.tex
        val out = canvas()
        gl.pass(StageShaders.SHADOW, img.tex, out) { g ->
            g.setSamplerTexIdUniform("uShape", soft, 1)
            g.setFloatsUniform("uArea", floatArrayOf(x0.toFloat(), y0.toFloat(), (x1 - x0).toFloat(), (y1 - y0).toFloat()))
            g.setFloatsUniform("uSize", floatArrayOf(W.toFloat(), H.toFloat()))
            g.setFloatsUniform("uOff", floatArrayOf(dx.toFloat(), dy.toFloat()))
            g.setFloatsUniform("uColor", Ink.rgb(s.color.r, s.color.g, s.color.b, tools.hdr) + a.toFloat())
        }
        done(shape, img)
        return out
    }

    private val spans = HashMap<Any, Pair<List<Double>, Pair<Double, Double>?>>()
    private val rows = ByteBuffer.allocateDirect(ROWS * 4).order(ByteOrder.nativeOrder())

    /** The strongest alpha of each row between y0 and y1 (y down, top first) of the placed picture. */
    private fun rowsOf(pic: Pic, map: DoubleArray, x0: Double, y0: Double, x1: Double, y1: Double): IntArray {
        val small = place(pic, listOf(map), to = pool.get(256, ROWS), x = x0, y = y0, aw = x1 - x0, ah = y1 - y0)
        // 8 bits a channel, so the rows can be read back whatever the video is
        val strip = gl.target("st.rows", 1, ROWS, hdr = false)
        gl.pass(StageShaders.ROWS, small.tex, strip)
        rows.position(0)
        GLES20.glReadPixels(0, 0, 1, ROWS, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, rows)
        done(small)
        return IntArray(ROWS) { rows.get((ROWS - 1 - it) * 4 + 3).toInt() and 0xFF }
    }

    /** The floor (lowest) and the top of a placed picture's shape, canvas pixels, y down (iOS ContactFloor.span). */
    private fun span(pic: Pic, map: DoubleArray): Pair<Double, Double>? {
        val b = bounds(pic, map) ?: return null
        // all of it, also outside the canvas (two of its sizes on every side)
        val x0 = max(b[0], -2.0 * W); val x1 = min(b[2], 3.0 * W); val y0 = max(b[1], -2.0 * H); val y1 = min(b[3], 3.0 * H)
        if (x1 - x0 < 1 || y1 - y0 < 1) return null
        val a = rowsOf(pic, map, x0, y0, x1, y1)
        val top = a.indexOfFirst { it >= ContactShadowEffect.THRESHOLD }.takeIf { it >= 0 } ?: return null
        val low = a.indexOfLast { it >= ContactShadowEffect.THRESHOLD }
        val rowH = (y1 - y0) / ROWS
        var floor = y0 + (low + 1) * rowH
        if (rowH > 1.01) {
            val f0 = max(y0, floor - 2 * rowH); val f1 = min(y1, floor + rowH)
            val fine = rowsOf(pic, map, x0, f0, x1, f1).indexOfLast { it >= ContactShadowEffect.THRESHOLD }
            if (fine >= 0) floor = f0 + (fine + 1) * (f1 - f0) / ROWS
        }
        return floor to min(y0 + top * rowH, floor - 1)
    }

    /** Contact Shadow alone for a placed picture. `still`: who it is when neither it nor its texture changes (the floor
     *  isn't looked for again). Null: nothing casts. */
    fun contact(pic: Pic, map: DoubleArray, s: ContactShadowFX, still: Any? = null): Tex? {
        if (s.opacity <= 0.001) return null
        val at = map.toList()
        val span = spans[still ?: Unit]?.takeIf { still != null && it.first == at }?.second ?: span(pic, map).also { if (still != null) { if (spans.size > 32) spans.clear(); spans[still] = at to it } }
        val (floor, top) = span ?: return null
        val height = floor - top
        val stretch = s.stretch
        val tip = floor - (if (s.behind) 1 else -1) * height * stretch
        if (height <= 1 || abs(tip - floor) <= 0.5) return null
        val m = pic.inverse(map) ?: return null
        val out = canvas()
        gl.pass(StageShaders.CONTACT, pic.t.tex, out) { g ->
            g.setFloatsUniform("uSize", floatArrayOf(W.toFloat(), H.toFloat()))
            g.setFloatsUniform("uTexSize", floatArrayOf(pic.t.w.toFloat(), pic.t.h.toFloat())); g.setFloatUniform("uFine", 1f)
            g.setFloatsUniform("uSpan", floatArrayOf(floor.toFloat(), top.toFloat(), tip.toFloat(), s.opacity.coerceIn(0.0, 1.0).toFloat()))
            g.setFloatsUniform("uLay", floatArrayOf((s.lean * stretch).toFloat(), (if (s.behind) stretch else -stretch).toFloat(),
                                                    (1 - s.fade.coerceIn(0.0, 1.0)).toFloat(), min(150.0, s.radius(height, short)).toFloat()))
            g.setFloatsUniform("uA", floats(m, 0)); g.setFloatsUniform("uB", floats(m, 3)); g.setFloatsUniform("uC", floats(m, 6))
        }
        return out
    }

    // MARK: Looking at a frame

    /** The picture small enough for a model (its long side `side`), read back. */
    fun read(img: Tex, side: Int): RgbImage {
        val k = min(1.0, side.toDouble() / max(img.w, img.h))
        val w = max(2, (img.w * k / 2).roundToInt() * 2); val h = max(2, (img.h * k / 2).roundToInt() * 2)
        val low = gl.shrink(img.tex, img.w, img.h, w, h, "st.read")
        val t = gl.target("st.read8", w, h, hdr = false)
        gl.pass(GlPasses.COPY, low.tex, t)
        val b = ByteBuffer.allocateDirect(w * h * 4).order(ByteOrder.LITTLE_ENDIAN)
        GLES20.glReadPixels(0, 0, w, h, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, b)
        val px = IntArray(w * h)
        for (y in 0 until h) for (x in 0 until w) {
            val c = b.getInt(((h - 1 - y) * w + x) * 4)   // ABGR
            px[y * w + x] = (0xFF shl 24) or ((c and 0xFF) shl 16) or (c and 0xFF00) or (c shr 16 and 0xFF)
        }
        return RgbImage(w, h, px)
    }

    fun frameDone() {
        frame++
        val old = luts.filterValues { frame - it.last > 60 }.keys
        if (plans.size > 200) plans.clear()
        for (k in old) luts.remove(k)?.let { GLES20.glDeleteTextures(1, intArrayOf(it.tex), 0) }
        GlTidy.others()
    }

    fun release() { for (l in luts.values) GLES20.glDeleteTextures(1, intArrayOf(l.tex), 0); luts.clear() }

    private companion object { const val ROWS = 512 }
}
