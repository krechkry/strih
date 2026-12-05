// The iOS 1.4 effects EFF-05..08 on Android (iOS FrameCompositor, FXRenderer, DadcamRenderer):
// - FrameHold: Stop Motion and Slow Shutter hold the clip's picture for 1 / fps (iOS holds the frame in the
//   composition; Android-obdoba: a GL pass keeps the first frame of each step and shows it until the next). Slow
//   Shutter averages the frames that come while its shutter is open (iOS: Apple's motion blur from the frames at the
//   start and end of the shutter plus 8 / 32 samples of the clip's own moves). The keyframes step too (ClipPlacement).
// - DropShadowEffect: a shadow from the placed picture's alpha (so it follows the crop), under the picture.
// - DadcamEffect: the camcorder look in one pass on the clip's finished picture (iOS: many Core Image steps at the
//   camcorder's own resolution; Android-obdoba with the same order and numbers where one pass allows).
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
import cz.krechler.bombocut.model.DadcamColor
import cz.krechler.bombocut.model.DadcamFX
import cz.krechler.bombocut.model.DadcamLook
import cz.krechler.bombocut.model.DropShadowFX
import cz.krechler.bombocut.model.FrameSteps

private const val VERTEX = """
    attribute vec4 aFramePosition;
    varying vec2 vUv;
    void main() { gl_Position = aFramePosition; vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5); }"""

/** What FrameHold does with a frame `local` seconds into the clip: how much of the stored picture to show (0: the new frame). */
object HoldMath {
    /** A frame of step `k` after `n` frames of that step already went in: the weight of what is stored. */
    fun mix(steps: FrameSteps, local: Double, sameStep: Boolean, n: Int): Double {
        if (!sameStep || n == 0) return 0.0
        val inOpen = local - steps.start(steps.index(local)) <= steps.open + 1e-6
        return if (steps.open > 0.0001 && inOpen) n / (n + 1.0) else 1.0
    }
}

class FrameHold(private val steps: FrameSteps, private val start: Double) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, steps, start)

    private class Program(useHdr: Boolean, val steps: FrameSteps, val start: Double) : BaseGlShaderProgram(useHdr, 1) {
        private var w = 0; private var h = 0
        private var store = -1
        private var lastStep = Int.MIN_VALUE
        private var n = 0
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            if (inputWidth != w || inputHeight != h) {
                w = inputWidth; h = inputHeight
                if (store >= 0) GLES20.glDeleteTextures(1, intArrayOf(store), 0)
                store = GlUtil.createTexture(w, h, false)
                lastStep = Int.MIN_VALUE; n = 0
            }
            return Size(inputWidth, inputHeight)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val local = presentationTimeUs / 1e6 - start
            val k = steps.index(local)
            val same = k == lastStep
            val mix = HoldMath.mix(steps, local, same, n)
            n = if (same) n + 1 else 1
            lastStep = k
            gl.use()
            gl.setSamplerTexIdUniform("uTex", inputTexId, 0)
            gl.setSamplerTexIdUniform("uPrev", store, 1)
            gl.setFloatUniform("uMix", mix.toFloat())
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            // what was shown is kept for the rest of the step
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, store)
            GLES20.glCopyTexSubImage2D(GLES20.GL_TEXTURE_2D, 0, 0, 0, 0, 0, w, h)
        }

        override fun release() {
            super.release(); gl.delete()
            if (store >= 0) GLES20.glDeleteTextures(1, intArrayOf(store), 0)
        }
    }

    companion object {
        private const val FRAGMENT = """
            precision mediump float;
            uniform sampler2D uTex;
            uniform sampler2D uPrev;
            uniform float uMix;
            varying vec2 vUv;
            void main() { gl_FragColor = mix(texture2D(uTex, vUv), texture2D(uPrev, vUv), uMix); }"""
    }
}

/** EFF-06: the shadow behind the placed picture (premultiplied colors, see-through where the clip leaves the canvas free). */
class DropShadowEffect(private val s: DropShadowFX, private val scale: Double) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, s, scale)

    private class Program(useHdr: Boolean, val s: DropShadowFX, val scale: Double) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            val (dx, dy, r) = s.geometry(inputWidth.toDouble(), inputHeight.toDouble(), scale)
            // uv, y up: the shadow at p shows the picture's alpha at p - offset
            gl.setFloatsUniform("uOff", floatArrayOf((dx / inputWidth).toFloat(), (-dy / inputHeight).toFloat()))
            gl.setFloatsUniform("uRad", floatArrayOf((r / inputWidth).toFloat(), (r / inputHeight).toFloat()))
            gl.setFloatsUniform("uColor", floatArrayOf(s.color.r.toFloat(), s.color.g.toFloat(), s.color.b.toFloat(), s.opacity.coerceIn(0.0, 1.0).toFloat()))
            return Size(inputWidth, inputHeight)
        }
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            gl.use()
            gl.setSamplerTexIdUniform("uTex", inputTexId, 0)
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        }
        override fun release() { super.release(); gl.delete() }
    }

    companion object {
        private const val FRAGMENT = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uOff, uRad;
            uniform vec4 uColor;
            varying vec2 vUv;
            float a(vec2 uv) { return (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) ? 0.0 : texture2D(uTex, uv).a; }
            void main() {
              vec4 c = texture2D(uTex, vUv);
              vec2 p = vUv - uOff;
              // a soft disc of samples (center, two rings) ~ the Gaussian blur of iOS
              float sum = a(p) * 2.0, wsum = 2.0;
              for (int i = 0; i < 12; i++) {
                float ang = float(i) * 0.5236;
                vec2 d = vec2(cos(ang), sin(ang));
                sum += a(p + d * uRad * 0.45) * 1.5; wsum += 1.5;
                sum += a(p + d * uRad * 0.9 + vec2(-d.y, d.x) * uRad * 0.12); wsum += 1.0;
              }
              float sh = sum / wsum * uColor.a;
              gl_FragColor = vec4(c.rgb + uColor.rgb * sh * (1.0 - c.a), c.a + sh * (1.0 - c.a));
            }"""
    }
}

/** EFF-05 Dadcam on the clip's finished picture. */
class DadcamEffect(private val d: DadcamFX) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, d)

    private class Program(useHdr: Boolean, val d: DadcamFX) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            val w = inputWidth.toDouble(); val h = inputHeight.toDouble()
            val s = DadcamLook.workScale(w, h, d.resolution)
            val k = d.strength.coerceIn(0.0, 1.0)
            val (black, white) = DadcamLook.clip(k)
            gl.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
            // one camcorder pixel in uv; sizes are set for 480 lines like iOS (px)
            gl.setFloatsUniform("uLow", floatArrayOf((1 / (w * s)).toFloat(), (1 / (h * s)).toFloat()))
            gl.setFloatsUniform("uCut", floatArrayOf(black.toFloat(), white.toFloat(), k.toFloat(), if (d.color == DadcamColor.warm) 1f else 0f))
            gl.setFloatsUniform("uAmt", floatArrayOf((d.glow.coerceIn(0.0, 1.0) * k).toFloat(), (d.stars.coerceIn(0.0, 1.0) * k).toFloat(),
                                                     (d.dirt.coerceIn(0.0, 1.0) * k).toFloat(), (d.sharpen.coerceIn(0.0, 1.0) * k).toFloat()))
            gl.setFloatUniform("uPx", (minOf(w, h) * s / 480).toFloat())
            return Size(inputWidth, inputHeight)
        }
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            gl.use()
            gl.setSamplerTexIdUniform("uTex", inputTexId, 0)
            gl.setFloatUniform("uFrame", ((presentationTimeUs / 1e6) * 30).toInt().toFloat())
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        }
        override fun release() { super.release(); gl.delete() }
    }

    companion object {
        private const val FRAGMENT = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uSize, uLow;
            uniform vec4 uCut, uAmt;
            uniform float uPx, uFrame;
            varying vec2 vUv;
            vec3 at(vec2 uv) { return texture2D(uTex, clamp(uv, 0.0, 1.0)).rgb; }
            // 1. the camcorder's few lines: the average over one of its pixels (a box, like shrinking it)
            vec3 low(vec2 uv) {
              vec2 q = uLow * 0.25;
              return (at(uv + vec2(-q.x, -q.y)) + at(uv + vec2(q.x, -q.y)) + at(uv + vec2(-q.x, q.y)) + at(uv + vec2(q.x, q.y))) * 0.25;
            }
            // 2. a bit more saturation, warm or neutral, the hard histogram cut
            vec3 grade(vec3 c) {
              float l = dot(c, vec3(0.2126, 0.7152, 0.0722));
              c = mix(vec3(l), c, 1.0 + 0.12 * uCut.z);
              float g = 1.0 / (uCut.y - uCut.x);
              vec3 m = uCut.w > 0.5 ? vec3(1.0 + 0.03 * uCut.z, 1.0 + 0.005 * uCut.z, 1.0 - 0.08 * uCut.z) : vec3(1.0);
              return clamp((c - uCut.x) * g * m, 0.0, 1.0);
            }
            vec3 hi(vec3 c, float from) { return clamp((c - from) / (1.0 - from), 0.0, 1.0); }
            float hash(vec2 p) { return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453); }
            float vnoise(vec2 p) {
              vec2 i = floor(p), f = fract(p); f = f * f * (3.0 - 2.0 * f);
              return mix(mix(hash(i), hash(i + vec2(1.0, 0.0)), f.x), mix(hash(i + vec2(0.0, 1.0)), hash(i + vec2(1.0, 1.0)), f.x), f.y);
            }
            void main() {
              vec2 uv = vUv;
              vec3 c = grade(low(uv));
              // 5. soft square blur, then the camera's hard sharpening (unsharp mask)
              vec2 b = uLow * max(1.0, 2.0 * uPx * uCut.z);
              vec3 soft = (grade(low(uv + vec2(b.x, 0.0))) + grade(low(uv - vec2(b.x, 0.0))) + grade(low(uv + vec2(0.0, b.y))) + grade(low(uv - vec2(0.0, b.y)))) * 0.25;
              c = mix(c, soft, 0.5);
              c = clamp(c + (c - soft) * 2.2 * uAmt.w, 0.0, 1.0);
              // 3. glow around the blown out parts (a wide ring of samples), star streaks from small bright points
              if (uAmt.x > 0.001) {
                vec3 gsum = vec3(0.0);
                for (int i = 0; i < 12; i++) {
                  float ang = float(i) * 0.5236;
                  vec2 d = vec2(cos(ang), sin(ang)) * uLow * 26.0 * uPx;
                  gsum += hi(grade(at(uv + d * 0.5)), 0.78) + hi(grade(at(uv + d)), 0.82) * 0.6;
                }
                c += gsum / 12.0 * uAmt.x * 0.55;
              }
              if (uAmt.y > 0.001) {
                vec3 s = vec3(0.0);
                for (int i = 1; i <= 10; i++) {
                  float f = float(i) / 10.0;
                  vec2 dx = vec2(uLow.x * 23.0 * uPx * f, 0.0), dy = vec2(0.0, uLow.y * 35.0 * uPx * f);
                  float fall = 1.0 - f;
                  s += (hi(grade(at(uv + dx)), 0.97) + hi(grade(at(uv - dx)), 0.97)) * fall * 0.6;
                  s += (hi(grade(at(uv + dy)), 0.97) + hi(grade(at(uv - dy)), 0.97)) * fall * 0.8;
                }
                c += s * 0.08 * uAmt.y;
              }
              // 4. the dirty lens: soft smudges lit by the light around them
              if (uAmt.z > 0.001) {
                vec3 lit = (at(vec2(0.25, 0.25)) + at(vec2(0.75, 0.25)) + at(vec2(0.25, 0.75)) + at(vec2(0.75, 0.75)) + at(uv) * 2.0) / 6.0;
                float overall = clamp((dot(lit, vec3(0.333)) - 0.5) * 2.0, 0.0, 1.0);
                vec2 a = uv * vec2(uSize.x / uSize.y, 1.0);
                float smudge = smoothstep(0.55, 0.9, vnoise(a * 3.0) * 0.7 + vnoise(a * 9.0) * 0.3);
                c += lit * (smudge * 0.8 + 0.18) * overall * uAmt.z * 0.6;
              }
              // 6. colors a pixel off toward the edges, fine noise
              vec2 e = (uv - 0.5) * uLow * 1.5 * uCut.z;
              c.r = mix(c.r, grade(low(uv + e)).r, 0.6);
              c.b = mix(c.b, grade(low(uv - e)).b, 0.6);
              c += (hash(floor(uv / uLow) + uFrame) - 0.5) * 0.04 * uCut.z;
              float a0 = texture2D(uTex, uv).a;
              gl_FragColor = vec4(clamp(c, 0.0, 1.0) * a0, a0);
            }"""
    }
}
