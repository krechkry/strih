// The transition looks of iOS 1.4 (CutStyleRenderer: Flash, Camera Shake, Film Light Leak, Glitch) as one GL pass
// over the whole picture before the texts, during each styled transition. iOS draws them from the two clips' own
// pictures; Android's compositor only gives the crossfaded frame, so the look goes over the crossfade (Android-obdoba).
// Timing curves, random numbers and the shake's motion are the same as iOS (CutStyleCurve).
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
    data class Window(val start: Double, val length: Double, val style: CutStyle)

    fun windows(p: Project): List<Window> {
        val starts = p.clipStarts
        return p.clips.indices.drop(1).mapNotNull { k ->
            val c = p.clips[k].cut ?: return@mapNotNull null
            val s = c.style ?: return@mapNotNull null
            Window(starts[k], maxOf(c.duration, 0.05), s)
        }
    }

    fun effect(p: Project): GlEffect? {
        val ws = windows(p)
        if (ws.isEmpty()) return null
        return GlEffect { _, useHdr -> Program(useHdr, ws) }
    }

    private class Program(useHdr: Boolean, val windows: List<Window>) : BaseGlShaderProgram(useHdr, 1) {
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
                }
            }
            gl.setIntUniform("uMode", mode)
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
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

        override fun release() { super.release(); gl.delete() }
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
          }
          gl_FragColor = vec4(c, 1.0);
        }"""
}
