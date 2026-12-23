// EFF-05 Dadcam (iOS DadcamRenderer): the picture as if shot on an early 2000s camcorder, step by step like the iPhone and
// all of it at the camcorder's own few lines: shrink, color, a soft glow, star streaks from the blown out points, the dirty
// lens, a soft square blur with hard sharpening, colors a pixel off, fine noise, back up (soft, not as blocks). The numbers
// and what Core Image's filters do with them were measured on the iPhone's own code.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.opengl.GLES20
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.DadcamColor
import cz.krechler.bombocut.model.DadcamFX
import cz.krechler.bombocut.model.DadcamLook
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** `start`: its noise counts from there. `shapeOnly` (a layer's see-through edge, LayerLooks): only the shrink, the soft
 *  blur and the fringes, on the layer's alpha as a gray picture. */
class DadcamEffect(private val d: DadcamFX, private val start: Double = 0.0, private val shapeOnly: Boolean = false) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, d, start, shapeOnly)

    private class Program(useHdr: Boolean, val d: DadcamFX, val start: Double, val shapeOnly: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private var w = 0; private var h = 0
        private var dirtTex = -1; private var dirtFor = 0 to 0

        override fun configure(inputWidth: Int, inputHeight: Int): Size { w = inputWidth; h = inputHeight; return Size(w, h) }

        private fun box(src: GlPasses.Target, radius: Double, name: String): GlPasses.Target {
            val n = boxWidth(radius)
            if (n <= 1) return src
            val a = gl.target("$name.h", src.w, src.h); val b = gl.target(name, src.w, src.h)
            gl.pass(BOX1, src.tex, a) { it.setFloatsUniform("uStep", floatArrayOf(1f / src.w, 0f)); it.setFloatUniform("uN", n.toFloat()) }
            gl.pass(BOX1, a.tex, b) { it.setFloatsUniform("uStep", floatArrayOf(0f, 1f / src.h)); it.setFloatUniform("uN", n.toFloat()) }
            return b
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val out = gl.bound()
            val k = d.strength.coerceIn(0.0, 1.0)
            if (k <= 0.001 || w <= 8 || h <= 8) { gl.pass(GlPasses.COPY, inputTexId, null); return }
            val s = DadcamLook.workScale(w.toDouble(), h.toDouble(), d.resolution)
            val lw = max(2, (w * s).roundToInt()); val lh = max(2, (h * s).roundToInt())
            val px = min(lw, lh) / 480.0     // sizes are set for 480 lines
            // 1. the camcorder's few lines
            val low = if (s < 0.999) gl.lanczos(inputTexId, w, h, lw, lh, "dc.low") else gl.shrink(inputTexId, w, h, lw, lh, "dc.low")
            var img = low
            if (!shapeOnly) {
                // 2. color, the deepest shadows crushed
                val (black, white) = DadcamLook.clip(k)
                val graded = gl.target("dc.grade", lw, lh)
                gl.pass(GRADE, low.tex, graded) { it.setFloatsUniform("uCut", floatArrayOf(black.toFloat(), white.toFloat(), k.toFloat(), if (d.color == DadcamColor.warm) 1f else 0f)) }
                // 3. glow, stars and 4. the dirty lens, light on top of the picture
                val glow = d.glow.coerceIn(0.0, 1.0) * k; val stars = d.stars.coerceIn(0.0, 1.0) * k; val dirt = d.dirt.coerceIn(0.0, 1.0) * k
                val soft = if (glow > 0.001) gl.blur(graded.tex, lw, lh, max(1.0, 3.5 * px).toFloat(), "dc.glow") else null
                val lit = gl.target("dc.lit", lw, lh)
                val streaks = if (stars > 0.001) streaks(low, px) else null
                gl.pass(LIGHT, graded.tex, lit) { g ->
                    g.setSamplerTexIdUniform("uSoft", (soft ?: graded).tex, 1); g.setFloatUniform("uGlow", (0.8 * glow).toFloat())
                    g.setSamplerTexIdUniform("uAcross", (streaks?.first ?: graded).tex, 2); g.setSamplerTexIdUniform("uDown", (streaks?.second ?: graded).tex, 3)
                    g.setFloatsUniform("uStars", floatArrayOf((2.2 * stars).toFloat(), (2.8 * stars).toFloat()))
                }
                img = if (dirt > 0.001) dirty(lit, dirt) else lit
            }
            // 5. soft, square edged blur, then the camera's hard sharpening on top of it
            img = box(img, max(1.0, 2 * px * k), "dc.square")
            val sharp = if (shapeOnly) 0.0 else d.sharpen.coerceIn(0.0, 1.0) * k
            val un = if (sharp > 0.001) gl.blur(img.tex, lw, lh, max(1.0, 2.4 * px).toFloat(), "dc.unsharp") else img
            // 6. colors a pixel off and fringed toward the edges, fine noise, a new one every frame
            val done = gl.target("dc.done", lw, lh)
            gl.pass(CAMERA, img.tex, done) { g ->
                g.setSamplerTexIdUniform("uBlur", un.tex, 1); g.setFloatUniform("uSharp", (2.2 * sharp).toFloat())
                g.setFloatsUniform("uSize", floatArrayOf(lw.toFloat(), lh.toFloat()))
                val ca = 0.006 * k
                g.setFloatsUniform("uOff", floatArrayOf((1 + ca).toFloat(), (1.2 * px * k).toFloat(), (1 - ca * 0.7).toFloat(), (-0.4 * px * k).toFloat()))
                g.setFloatUniform("uAmp", if (shapeOnly) 0f else (0.11 * k).toFloat())
                g.setFloatUniform("uFrame", (floor(max(0.0, presentationTimeUs / 1e6 - start) * 30 + 1e-6) % 4096).toFloat())
            }
            gl.focus(out, w, h)
            gl.pass(GlPasses.COPY, done.tex, null)
            for (u in intArrayOf(GLES20.GL_TEXTURE3, GLES20.GL_TEXTURE2)) { GLES20.glActiveTexture(u); GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0) }
            GlTidy.secondTexture()
        }

        /** The stars: only small lights fully blown out in the original, smeared across and longer up and down (the CCD). */
        private fun streaks(low: GlPasses.Target, px: Double): Pair<GlPasses.Target, GlPasses.Target> {
            val hw = max(1, low.w / 2); val hh = max(1, low.h / 2)
            val hot = gl.target("dc.hot", hw, hh)
            gl.pass(HOT, low.tex, hot)
            val crowd = box(hot, max(3.0, 20 * px), "dc.crowd")
            val points = gl.target("dc.points", hw, hh)
            gl.pass(POINTS, hot.tex, points) { it.setSamplerTexIdUniform("uCrowd", crowd.tex, 1) }
            val across = gl.target("dc.across", hw, hh); val down = gl.target("dc.down", hw, hh)
            gl.pass(STREAK, points.tex, across) { it.setFloatsUniform("uStep", floatArrayOf(1f / hw, 0f)); it.setFloatUniform("uSigma", (8 * px).toFloat()) }
            gl.pass(STREAK, points.tex, down) { it.setFloatsUniform("uStep", floatArrayOf(0f, 1f / hh)); it.setFloatUniform("uSigma", (13 * px).toFloat()) }
            return across to down
        }

        /** The dirty lens: smudges lit only where there is light, almost gone in the dark. */
        private fun dirty(img: GlPasses.Target, a: Double): GlPasses.Target {
            val tw = max(2, img.w / 8); val th = max(2, img.h / 8); val short = min(img.w, img.h)
            val tiny = gl.shrink(img.tex, img.w, img.h, tw, th, "dc.tiny")
            fun spread(t: GlPasses.Target, name: String) = gl.blur(box(t, max(2.0, short * 0.125 * 0.3), "$name.box").tex, tw, th, (short * 0.125 * 0.06).toFloat(), name)
            val bright = gl.target("dc.bright", tw, th)
            gl.pass(BRIGHT, tiny.tex, bright)
            val overall = spread(tiny, "dc.overall"); val around = spread(bright, "dc.around")
            val to = gl.target("dc.dirt", img.w, img.h)
            val tex = dirt(img.w, img.h)
            gl.pass(DIRT, img.tex, to) { g ->
                g.setSamplerTexIdUniform("uOverall", overall.tex, 1); g.setSamplerTexIdUniform("uAround", around.tex, 2); g.setSamplerTexIdUniform("uDirt", tex, 3)
                g.setFloatUniform("uAmount", (0.45 * a).toFloat())
            }
            return to
        }

        private fun dirt(tw: Int, th: Int): Int {
            if (dirtTex >= 0 && dirtFor == tw to th) return dirtTex
            if (dirtTex < 0) { val ids = IntArray(1); GLES20.glGenTextures(1, ids, 0); dirtTex = ids[0] }
            dirtFor = tw to th
            val b = LensDirt.bytes(tw, th)
            GLES20.glActiveTexture(GLES20.GL_TEXTURE0); GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, dirtTex)
            for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_LUMINANCE, tw, th, 0, GLES20.GL_LUMINANCE, GLES20.GL_UNSIGNED_BYTE, b)
            return dirtTex
        }

        override fun release() { super.release(); gl.release(); if (dirtTex >= 0) GLES20.glDeleteTextures(1, intArrayOf(dirtTex), 0); dirtTex = -1 }
    }

    companion object {
        /** How many pixels CIBoxBlur averages at this radius (measured: the odd number that fits in it). */
        fun boxWidth(radius: Double): Int = 2 * floor((radius - 1) / 2 + 1e-9).toInt().coerceAtLeast(0) + 1

        private const val HEAD = """
            precision highp float;
            uniform sampler2D uTex;
            varying vec2 vUv;"""
        private const val GRADE = HEAD + """
            uniform vec4 uCut;      // black, white, strength, warm
            void main() {
              vec4 p = texture2D(uTex, vUv);
              vec3 c = p.rgb;
              float l = dot(c, vec3(0.2125, 0.7154, 0.0721));
              c = mix(vec3(l), c, 1.0 + 0.08 * uCut.z);
              float g = 1.0 / (uCut.y - uCut.x);
              vec3 m = uCut.w > 0.5 ? vec3(1.0, 1.0 - 0.01 * uCut.z, 1.0 - 0.07 * uCut.z) : vec3(1.0);
              gl_FragColor = vec4(clamp(c * g * m - uCut.x * g, 0.0, 1.0), p.a);
            }"""
        /** Lighten with a small blur of itself (nothing gets brighter than the brightest pixel near it), then the stars. */
        private const val LIGHT = HEAD + """
            uniform sampler2D uSoft, uAcross, uDown;
            uniform float uGlow;
            uniform vec2 uStars;
            void main() {
              vec4 p = texture2D(uTex, vUv);
              vec3 c = mix(p.rgb, max(p.rgb, texture2D(uSoft, vUv).rgb), uGlow);
              float s = texture2D(uAcross, vUv).r * uStars.x + texture2D(uDown, vUv).r * uStars.y;
              gl_FragColor = vec4(clamp(c + min(s, 1.0) * step(0.001, uStars.x), 0.0, 1.0), p.a);
            }"""
        private const val HOT = HEAD + """
            void main() { gl_FragColor = vec4(vec3(clamp((dot(texture2D(uTex, vUv).rgb, vec3(0.2126, 0.7152, 0.0722)) - 0.985) / 0.015, 0.0, 1.0)), 1.0); }"""
        /** Nothing where much of the surroundings is blown out too (the sky along the horizon). */
        private const val POINTS = HEAD + """
            uniform sampler2D uCrowd;
            void main() { gl_FragColor = vec4(vec3(texture2D(uTex, vUv).r * (1.0 - clamp((texture2D(uCrowd, vUv).r - 0.22) * 5.0, 0.0, 1.0))), 1.0); }"""
        /** CIMotionBlur is a Gaussian along the line, its radius the sigma (measured); two pixels at a time, none left out. */
        private const val STREAK = HEAD + """
            uniform vec2 uStep;
            uniform float uSigma;
            void main() {
              float acc = 0.0, ws = 0.0;
              for (int i = -32; i < 32; i++) {
                float x = float(i) * 2.0 + 0.5;
                float w = exp(-0.5 * x * x / (uSigma * uSigma));
                vec2 p = vUv + uStep * x;
                float inside = step(0.0, p.x) * step(p.x, 1.0) * step(0.0, p.y) * step(p.y, 1.0);
                acc += texture2D(uTex, p).r * w * inside; ws += w;
              }
              gl_FragColor = vec4(vec3(acc / ws), 1.0);
            }"""
        private const val BOX1 = HEAD + """
            uniform vec2 uStep;
            uniform float uN;
            void main() {
              vec4 acc = vec4(0.0);
              for (int i = 0; i < 41; i++) {
                if (float(i) >= uN) break;
                acc += texture2D(uTex, clamp(vUv + uStep * (float(i) - (uN - 1.0) * 0.5), 0.0, 1.0));
              }
              gl_FragColor = acc / uN;
            }"""
        private const val BRIGHT = HEAD + """
            void main() { gl_FragColor = vec4(clamp((texture2D(uTex, vUv).rgb - 0.9) * 10.0, 0.0, 1.0), 1.0); }"""
        private const val DIRT = HEAD + """
            uniform sampler2D uOverall, uAround, uDirt;
            uniform float uAmount;
            void main() {
              vec4 p = texture2D(uTex, vUv);
              vec3 lit = max(clamp((texture2D(uOverall, vUv).rgb - 0.6) * 1.4, 0.0, 1.0), clamp(texture2D(uAround, vUv).rgb * 6.0, 0.0, 1.0));
              gl_FragColor = vec4(clamp(p.rgb + lit * texture2D(uDirt, vUv).r * uAmount, 0.0, 1.0), p.a);
            }"""
        private const val CAMERA = HEAD + """
            uniform sampler2D uBlur;
            uniform float uSharp, uAmp, uFrame;
            uniform vec2 uSize;
            uniform vec4 uOff;      // red's size and shift, blue's
            vec4 at(vec2 uv) {
              vec4 c = texture2D(uTex, clamp(uv, 0.0, 1.0));
              return vec4(clamp(c.rgb + (c.rgb - texture2D(uBlur, clamp(uv, 0.0, 1.0)).rgb) * uSharp, 0.0, 1.0), c.a);
            }
            float hash(vec2 p) { vec3 q = fract(vec3(p.xyx) * 0.1031); q += dot(q, q.yzx + 33.33); return fract((q.x + q.y) * q.z); }
            float soft(float b, float s) {
              if (s <= 0.5) return b - (1.0 - 2.0 * s) * b * (1.0 - b);
              float d = b <= 0.25 ? ((16.0 * b - 12.0) * b + 4.0) * b : sqrt(b);
              return b + (2.0 * s - 1.0) * (d - b);
            }
            void main() {
              vec2 m = vUv - 0.5;
              vec4 g = at(vUv);
              vec3 c = vec3(at((m - vec2(uOff.y / uSize.x, 0.0)) / uOff.x + 0.5).r, g.g, at((m - vec2(uOff.w / uSize.x, 0.0)) / uOff.z + 0.5).b);
              if (uAmp > 0.0) {
                float s = 0.5 + (hash(floor(vUv * uSize) + vec2(uFrame * 17.0, uFrame * 31.0)) - 0.5) * uAmp;
                c = vec3(soft(c.r, s), soft(c.g, s), soft(c.b, s));
              }
              gl_FragColor = vec4(clamp(c, 0.0, 1.0), g.a);
            }"""
    }
}

/** The dirt on the glass (iOS DadcamRenderer.dirtTexture), always the same: big faint smudges, a fingerprint, dust specks. */
object LensDirt {
    private val made = HashMap<Pair<Int, Int>, ByteArray>()

    /** Brightness, the bottom row first. */
    fun bytes(w: Int, h: Int): java.nio.ByteBuffer {
        val a = synchronized(made) { made.getOrPut(w to h) { if (made.size > 4) made.clear(); draw(w, h) } }
        return java.nio.ByteBuffer.allocateDirect(a.size).put(a).apply { position(0) }
    }

    private fun draw(w: Int, h: Int): ByteArray {
        val b = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val c = Canvas(b)
        c.drawColor(Color.BLACK)
        var seed = 0x5DADCA11L
        fun r(): Double { seed = seed * 6_364_136_223_846_793_005L + 1_442_695_040_888_963_407L; return (seed ushr 33) % 100_000 / 100_000.0 }
        fun gray(x: Double): Int { val v = (x * 255).roundToInt().coerceIn(0, 255); return Color.rgb(v, v, v) }
        val s = min(w, h).toDouble()
        val p = Paint(Paint.ANTI_ALIAS_FLAG)
        // big faint smudges (greasy patches). The rows go up like on the iPhone: row 0 is the bottom one
        repeat(26) {
            val rad = (s * (0.05 + 0.15 * r())).toFloat()
            val x = (w * r()).toFloat(); val y = (h * r()).toFloat()
            p.shader = RadialGradient(0f, 0f, rad, gray(0.25 + 0.45 * r()), Color.BLACK, Shader.TileMode.CLAMP)
            p.xfermode = PorterDuffXfermode(PorterDuff.Mode.LIGHTEN)
            c.save(); c.translate(x, y); c.rotate(Math.toDegrees(r() * Math.PI).toFloat()); c.scale(1f, (0.4 + 0.6 * r()).toFloat())
            c.drawCircle(0f, 0f, rad, p)
            c.restore()
        }
        p.shader = null; p.xfermode = null
        // a fingerprint: a few arcs together
        val fx = w * (0.2 + 0.6 * r()); val fy = h * (0.2 + 0.6 * r())
        p.style = Paint.Style.STROKE; p.strokeWidth = max(1.0, s * 0.006).toFloat(); p.color = gray(0.55)
        for (i in 0 until 9) {
            val rad = s * (0.012 + 0.011 * i)
            val a0 = 0.3 + r() * 0.4; val a1 = 2.6 + r() * 0.6
            c.drawArc(RectF((fx - rad).toFloat(), (fy - rad).toFloat(), (fx + rad).toFloat(), (fy + rad).toFloat()),
                      Math.toDegrees(a0).toFloat(), Math.toDegrees(a1 - a0).toFloat(), false, p)
        }
        // dust specks (little bright squares when the light is behind them)
        p.style = Paint.Style.FILL
        repeat(70) {
            val rad = max(0.8, s * (0.002 + 0.007 * r() * r()))
            p.color = gray(0.6 + 0.4 * r())
            val x = w * r(); val y = h * r()
            c.drawCircle(x.toFloat(), y.toFloat(), rad.toFloat(), p)
        }
        val px = IntArray(w * h); b.getPixels(px, 0, w, 0, 0, w, h); b.recycle()
        var v = FloatArray(w * h) { (px[it] and 255) / 255f }
        for (rad in listOf(max(1.0, s * 0.04), max(1.0, s * 0.012))) v = box(v, w, h, DadcamEffect.boxWidth(rad))
        return ByteArray(w * h) { ((v[it] * 1.6f + 0.14f).coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte() }
    }

    /** The mean of n x n around each spot, the edges held. */
    fun box(src: FloatArray, w: Int, h: Int, n: Int): FloatArray {
        if (n <= 1) return src
        val r = n / 2
        fun line(from: FloatArray, count: Int, len: Int, step: Int, next: Int): FloatArray {
            val out = FloatArray(from.size)
            for (l in 0 until count) {
                val o = l * next
                var sum = 0.0
                for (i in -r..r) sum += from[o + i.coerceIn(0, len - 1) * step]
                for (i in 0 until len) {
                    out[o + i * step] = (sum / n).toFloat()
                    sum += from[o + (i + r + 1).coerceAtMost(len - 1) * step] - from[o + (i - r).coerceAtLeast(0) * step]
                }
            }
            return out
        }
        return line(line(src, h, w, 1, w), w, h, w, 1)
    }
}
