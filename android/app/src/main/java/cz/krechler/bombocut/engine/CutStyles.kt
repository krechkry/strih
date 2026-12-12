// The transition looks of iOS 1.4 (CutStyleRenderer: Flash, Camera Shake, Film Light Leak, Glitch) as one GL pass
// over the whole picture before the texts, during each styled transition. iOS draws them from the two clips' own
// pictures; Android's compositor only gives the crossfaded frame, so the look goes over the crossfade (Android-obdoba).
// Timing curves, random numbers and the shake's motion are the same as iOS (CutStyleCurve). Flash Mask: the rolls
// cut hard at its hold point (CutTransition.poses), so the frame here is the clip going out before it and the one
// coming in after it, like the two pictures iOS draws from; the silhouette is a still mask (FlashMask).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.CutStyle
import cz.krechler.bombocut.model.CutStyleCurve
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.Project
import kotlin.math.ceil
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt

object CutStyles {
    /** A styled transition on the timeline: from `start` for `length` seconds. */
    data class Window(val start: Double, val length: Double, val style: CutStyle, val k: Int = 0)

    fun windows(p: Project): List<Window> {
        val starts = p.clipStarts
        return p.clips.indices.drop(1).mapNotNull { k ->
            val c = p.clips[k].cut ?: return@mapNotNull null
            val s = c.style ?: return@mapNotNull null
            Window(starts[k], maxOf(c.duration, 0.05), s, k)
        }
    }

    /** A moving transition (slide, zoom, pop, Subject Slide In) on the timeline, for its motion blur. */
    data class Move(val start: Double, val length: Double, val cut: cz.krechler.bombocut.model.CutTransition)

    fun moves(p: Project): List<Move> {
        val starts = p.clipStarts
        return p.clips.indices.drop(1).mapNotNull { k ->
            val c = p.clips[k].cut ?: return@mapNotNull null
            if (!(c.moves || c.style?.kind?.slideEdge != null) || c.blurShutter < 1) return@mapNotNull null
            Move(starts[k], maxOf(c.duration, 0.05), c)
        }
    }

    /** The blur of a move `local` seconds in, as one frame's exposure: sideways / down (canvas fractions) and zoom (log scale). */
    fun blurOf(c: cz.krechler.bombocut.model.CutTransition, local: Double, length: Double, fps: Double = 30.0): Triple<Double, Double, Double> {
        val (dx, dy, dz) = c.motion(local, length)
        val open = c.blurShutter / 360.0 / fps
        return Triple(dx * open, dy * open, dz * open)
    }

    fun effect(p: Project): GlEffect? {
        val ws = windows(p)
        val mv = moves(p)
        if (ws.isEmpty() && mv.isEmpty()) return null
        // the Flash Mask silhouettes, worked out once (a still picture), long side MASK pixels
        val a = p.canvas.aspect
        val mw = if (a >= 1) MASK else maxOf(8, (MASK * a).toInt())
        val mh = if (a >= 1) maxOf(8, (MASK / a).toInt()) else MASK
        val shapes = ws.filter { it.style.kind == CutStyleKind.flashMask }.associate { it.k to FlashMask.shape(p, it.k, mw, mh) }
        return GlEffect { _, useHdr -> Program(useHdr, ws, shapes, mw, mh, mv) }
    }

    private const val MASK = 256

    private class Program(useHdr: Boolean, val windows: List<Window>, val shapes: Map<Int, Pair<FloatArray, FloatArray>> = emptyMap(),
                          val mw: Int = 1, val mh: Int = 1, val moves: List<Move> = emptyList()) : BaseGlShaderProgram(useHdr, 1) {
        private var maskTex = -1
        private var maskOf = -1
        private var w = 1f; private var h = 1f
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        override fun configure(inputWidth: Int, inputHeight: Int): Size { w = inputWidth.toFloat(); h = inputHeight.toFloat(); return Size(inputWidth, inputHeight) }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val t = presentationTimeUs / 1e6
            val win = windows.firstOrNull { t >= it.start && t <= it.start + it.length }
            gl.use()
            gl.setSamplerTexIdUniform("uTex", inputTexId, 0)
            gl.setFloatsUniform("uSize", floatArrayOf(w, h))
            var mode = 0
            if (win != null) {
                val local = t - win.start
                val p = (local / win.length).coerceIn(0.0, 1.0)
                val s = win.style
                when (s.kind) {
                    CutStyleKind.flash -> {
                        mode = 1
                        val f = s.flashSettings
                        val a = CutStyleCurve.flash(p, f.peak)
                        gl.setFloatUniform("uAmount", (a * f.intensity.coerceIn(0.0, 1.0)).toFloat())
                        gl.setFloatUniform("uGlow", (a * f.glow.coerceIn(0.0, 1.0)).toFloat())
                        gl.setFloatsUniform("uColor", floatArrayOf(f.color.r.toFloat(), f.color.g.toFloat(), f.color.b.toFloat()))
                    }
                    CutStyleKind.shake -> {
                        mode = 2
                        val o = CutStyleCurve.shakePose(s.shakeSettings, local, win.length, (w / h).toDouble())
                        gl.setFloatsUniform("uPose", floatArrayOf(o.dx.toFloat(), o.dy.toFloat(), o.turn.toFloat(), o.zoom.toFloat()))
                    }
                    CutStyleKind.lightLeak -> { mode = 3; leak(s, p) }
                    CutStyleKind.glitch -> { mode = 4; glitch(s, p, local) }
                    CutStyleKind.flashMask -> { mode = 5; flashMask(win, p) }
                    CutStyleKind.invertFrame -> {
                        // the clip coming in (CutTransition.poses switches to it) turned into its negative, tinted
                        mode = 6
                        val iv = s.invertSettings
                        gl.setFloatUniform("uAmount", iv.phase(local, win.length).second.toFloat())
                        gl.setFloatUniform("uGlow", iv.tintAmount.coerceIn(0.0, 1.0).toFloat())
                        gl.setFloatsUniform("uColor", floatArrayOf(iv.tint.r.toFloat(), iv.tint.g.toFloat(), iv.tint.b.toFloat()))
                    }
                    else -> {}
                }
            }
            // the moves' motion blur (iOS: Apple's frame engine / shutter samples; Android-obdoba: the whole frame
            // smeared along the move for one frame's exposure)
            if (mode == 0) moves.firstOrNull { t >= it.start && t <= it.start + it.length }?.let { m ->
                val (bx, by, bz) = blurOf(m.cut, t - m.start, m.length)
                if (kotlin.math.abs(bx) + kotlin.math.abs(by) + kotlin.math.abs(bz) > 1e-4) {
                    mode = 7
                    gl.setFloatsUniform("uPose", floatArrayOf(bx.toFloat(), (-by).toFloat(), bz.toFloat(), 0f))
                }
            }
            if (maskTex >= 0) gl.setSamplerTexIdUniform("uMask", maskTex, 1) else gl.setSamplerTexIdUniform("uMask", inputTexId, 1)
            gl.setIntUniform("uMode", mode)
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
        }

        /** iOS leak: patches of light racing across, soft, plus a warm wash at the peak (screen-blended). */
        private fun leak(s: CutStyle, p: Double) {
            val l = s.leakSettings
            val env = CutStyleCurve.flash(p, 0.5)
            val k = env * l.intensity.coerceIn(0.0, 1.0)
            val colors = l.palette.colors
            val n = l.count.coerceIn(1, 6)
            val travel = 0.8 + 1.8 * l.speed.coerceIn(0.0, 1.0)
            for (i in 0 until 6) {
                if (i >= n || k <= 0.002) { gl.setFloatsUniform("uL$i", floatArrayOf(0f, 0f, 0f, 0f)); gl.setFloatsUniform("uLC$i", floatArrayOf(0f, 0f, 0f)); continue }
                fun r(slot: Int) = CutStyleCurve.rand(l.seed, i * 16 + slot)
                val bw = w * (0.22 + 0.4 * r(0)); val bh = h * (0.45 + 0.9 * r(1))
                val cy = h * r(2)
                var f = 0.5 + (p - 0.5) * travel * (0.7 + 0.6 * r(3)) + (r(4) - 0.5) * 0.5
                if (r(5) > 0.7) f = 1 - f
                val cx = -bw / 2 + (w + bw) * f
                val c = colors[i % colors.size]
                val b = k * (0.55 + 0.45 * r(6))
                gl.setFloatsUniform("uL$i", floatArrayOf(cx.toFloat(), cy.toFloat(), bw.toFloat(), bh.toFloat()))
                gl.setFloatsUniform("uLC$i", floatArrayOf((c.r * b).toFloat(), (c.g * b).toFloat(), (c.b * b).toFloat()))
            }
            val wash = colors[0]; val ww = k * k * 0.35
            gl.setFloatsUniform("uWash", floatArrayOf((wash.r * ww).toFloat(), (wash.g * ww).toFloat(), (wash.b * ww).toFloat()))
            gl.setFloatUniform("uSoft", (min(w, h) * 0.12f))
        }

        /** iOS glitch: blocks growing in steps, rows jumping sideways, red and blue apart, a white flash at the switch. */
        private fun glitch(s: CutStyle, p: Double, local: Double) {
            val g = s.glitchSettings
            val chaos = CutStyleCurve.chaos(p)
            val frame = (local * 30).toInt()
            val maxBlock = w * (0.02 + 0.1 * g.blockSize.coerceIn(0.0, 1.0))
            val block = if (chaos > 0.02) maxOf(2.0, maxBlock * (ceil(chaos * 5.0) / 5.0)) else 0.0
            gl.setFloatUniform("uBlock", block.toFloat())
            val rnd = g.randomness.coerceIn(0.0, 1.0)
            val rows = if (chaos > 0.02) min(6, (2 + 10 * rnd * chaos).toInt()) else 0
            for (r in 0 until 6) {
                if (r >= rows || block <= 0) { gl.setFloatsUniform("uR$r", floatArrayOf(0f, 0f, 0f, 0f)); continue }
                val y = Math.floor(CutStyleCurve.rand(g.seed + frame, r * 4) * h / block) * block
                val tall = block * (1 + (CutStyleCurve.rand(g.seed + frame, r * 4 + 1) * 3).toInt())
                val shift = ((CutStyleCurve.rand(g.seed + frame, r * 4 + 2) - 0.5) * 12 * rnd).roundToInt() * block
                gl.setFloatsUniform("uR$r", floatArrayOf(y.toFloat(), tall.toFloat(), shift.toFloat(), 1f))
            }
            gl.setFloatUniform("uSplit", (w * 0.025 * g.rgbSplit.coerceIn(0.0, 1.0) * chaos).toFloat())
            gl.setFloatUniform("uWhite", if (g.flash) (maxOf(0.0, 1 - kotlin.math.abs(p - 0.5) / 0.09) * 0.85).toFloat() else 0f)
        }

        /** iOS flashMask: the glowing still silhouette over the darkened clip going out, then the flash into the next. */
        private fun flashMask(win: Window, p: Double) {
            val f = win.style.flashMaskSettings
            val shape = shapes[win.k]
            if (shape != null && maskOf != win.k) {
                if (maskTex < 0) {
                    val ids = IntArray(1); GLES20.glGenTextures(1, ids, 0); maskTex = ids[0]
                    GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTex)
                    for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_LINEAR)
                    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
                    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
                }
                val (m, g) = shape
                val b = java.nio.ByteBuffer.allocateDirect(mw * mh * 2)
                for (i in 0 until mw * mh) {
                    b.put((m[i].coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte())
                    b.put((g[i].coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte())
                }
                b.position(0)
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTex)
                GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
                GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_LUMINANCE_ALPHA, mw, mh, 0, GLES20.GL_LUMINANCE_ALPHA, GLES20.GL_UNSIGNED_BYTE, b)
                maskOf = win.k
            }
            val fr = FlashMask.frame(f, p)
            gl.setFloatsUniform("uFm", floatArrayOf(fr.lit.toFloat(), fr.scale.toFloat(), fr.dark.toFloat(), fr.flash.toFloat()))
            val g = f.glow.coerceIn(0.0, 1.0)
            gl.setFloatUniform("uGlowK", if (g > 0.01) (0.6 + 0.9 * g).toFloat() else 0f)
            gl.setFloatsUniform("uColor", floatArrayOf(f.color.r.toFloat(), f.color.g.toFloat(), f.color.b.toFloat()))
            gl.setFloatUniform("uHasMask", if (maskOf == win.k) 1f else 0f)
        }

        override fun release() { super.release(); if (maskTex >= 0) GLES20.glDeleteTextures(1, intArrayOf(maskTex), 0); gl.delete() }
    }

    private const val VERTEX = """
        attribute vec4 aFramePosition;
        varying vec2 vUv;
        void main() { gl_Position = aFramePosition; vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5); }"""

    private const val FRAGMENT = """
        precision highp float;
        uniform sampler2D uTex;
        uniform vec2 uSize;
        uniform int uMode;
        uniform float uAmount, uGlow;
        uniform vec3 uColor;
        uniform vec4 uPose;
        uniform vec4 uL0, uL1, uL2, uL3, uL4, uL5;
        uniform vec3 uLC0, uLC1, uLC2, uLC3, uLC4, uLC5, uWash;
        uniform float uSoft;
        uniform float uBlock, uSplit, uWhite;
        uniform vec4 uR0, uR1, uR2, uR3, uR4, uR5;
        uniform sampler2D uMask;
        uniform vec4 uFm;
        uniform float uGlowK, uHasMask;
        varying vec2 vUv;
        vec3 at(vec2 px) { return texture2D(uTex, clamp(px / uSize, 0.0, 1.0)).rgb; }
        float leakPatch(vec4 r, vec2 px) {
          if (r.z <= 0.0) return 0.0;
          vec2 d = abs(px - r.xy) - r.zw * 0.5;
          float out_ = length(max(d, 0.0));
          return 1.0 - smoothstep(0.0, uSoft, out_ + uSoft * 0.5);
        }
        float rowShift(vec4 r, float y) { return (r.w > 0.0 && y >= r.x && y < r.x + r.y) ? r.z : 0.0; }
        void main() {
          vec2 px = vUv * uSize;
          vec3 c = at(px);
          if (uMode == 1) {
            // flash: brighter first, then over to the flash color (a soft glow on the bright parts)
            vec3 b = c * pow(2.0, uAmount * 2.0);
            b += max(b - 0.7, 0.0) * uGlow * 1.5;
            c = mix(min(b, vec3(1.0)), uColor, min(1.0, uAmount));
          } else if (uMode == 2) {
            // shake: the picture moved, turned and zoomed around the middle (y up, like Core Image)
            vec2 ctr = uSize * 0.5;
            vec2 q = px - ctr - vec2(uPose.x * uSize.x, -uPose.y * uSize.y);
            float cs = cos(-uPose.z), sn = sin(-uPose.z);
            q = vec2(cs * q.x - sn * q.y, sn * q.x + cs * q.y) / uPose.w;
            c = at(q + ctr);
          } else if (uMode == 3) {
            // light leak: patches of light screened over the picture, a warm wash at the peak
            vec3 light = uWash + uLC0 * leakPatch(uL0, px) + uLC1 * leakPatch(uL1, px) + uLC2 * leakPatch(uL2, px)
                       + uLC3 * leakPatch(uL3, px) + uLC4 * leakPatch(uL4, px) + uLC5 * leakPatch(uL5, px);
            light = min(light, vec3(1.0));
            c = 1.0 - (1.0 - c) * (1.0 - light);
          } else if (uMode == 4) {
            // glitch: rows jump sideways, then big blocks, red and blue apart, white at the switch
            vec2 g = px;
            g.x += rowShift(uR0, g.y) + rowShift(uR1, g.y) + rowShift(uR2, g.y) + rowShift(uR3, g.y) + rowShift(uR4, g.y) + rowShift(uR5, g.y);
            if (uBlock > 1.0) g = (floor(g / uBlock) + 0.5) * uBlock;
            c = at(g);
            if (uSplit > 0.5) { c.r = max(c.r, at(g - vec2(uSplit, 0.0)).r); c.b = max(c.b, at(g + vec2(uSplit, 0.0)).b); }
            c = mix(c, vec3(1.0), uWhite);
          } else if (uMode == 5) {
            // flash mask: the still silhouette (rows from the top) scaled from the middle, its glow added, over the
            // picture made darker; after the cut the silhouette fades off the new clip and it flashes
            vec2 mu = (vUv - 0.5) / uFm.y + 0.5;
            float inside = (mu.x >= 0.0 && mu.x <= 1.0 && mu.y >= 0.0 && mu.y <= 1.0 && uHasMask > 0.5) ? 1.0 : 0.0;
            vec4 t = texture2D(uMask, vec2(mu.x, 1.0 - mu.y));
            float m = t.r * inside, gb = t.a * inside;
            vec3 base = c * uFm.z;
            vec3 lit = mix(base + uColor * gb * uGlowK, uColor, m);
            c = mix(base, min(lit, vec3(1.0)), uFm.x);
            if (uFm.w > 0.001) { c = min(c * pow(2.0, uFm.w * 2.0), vec3(1.0)); c = mix(c, uColor, min(1.0, uFm.w * 0.9)); }
          } else if (uMode == 6) {
            // inverted frame: the negative, with some of the tint multiplied in
            vec3 neg = 1.0 - c;
            neg = mix(neg, neg * uColor, uGlow);
            c = mix(c, neg, uAmount);
          } else if (uMode == 7) {
            // motion blur of a move: samples along the move and the zoom over one exposure (uv, y up)
            vec3 sum = vec3(0.0);
            for (int k = 0; k < 16; k++) {
              float f = float(k) / 15.0 - 0.5;
              vec2 uv = (vUv - 0.5) * exp(-uPose.z * f) + 0.5 - uPose.xy * f;
              sum += texture2D(uTex, clamp(uv, 0.0, 1.0)).rgb;
            }
            c = sum / 16.0;
          }
          gl_FragColor = vec4(c, 1.0);
        }"""
}
