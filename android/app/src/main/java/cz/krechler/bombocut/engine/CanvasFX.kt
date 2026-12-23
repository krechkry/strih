// Ported from Bombocut/Engine/EffectsRenderer.swift canvas (iOS 1.4): the lens and film effects of Adjust and of
// the filters, on the clip's picture placed on the canvas. Texture and clarity (sharpen / soften at two radii),
// chroma (red and green pushed outwards), vignette, halation (the brightest parts glow red-orange), bloom (a soft
// glow, only around parts brighter than its threshold) and film grain (gray noise in Overlay mode, new every frame).
// Sizes follow the picture's short side like iOS, so the preview and a 4K export look alike. Core Image's own
// filters are matched with the same blur sizes and blends, in one shader (blurs sampled on a sunflower spiral).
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
import cz.krechler.bombocut.model.Effects

/** `now`: the settings read again for every frame (keyframes, a slider being dragged). */
class CanvasFX(private val e: Effects, private val now: (() -> Effects)? = null) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, e, now)

    companion object {
        /** The effect, or null when there is nothing to draw. */
        fun effect(e: Effects?): CanvasFX? = e?.takeIf { it.hasCanvasFX }?.let { CanvasFX(it) }

        /** The effects in the iPhone's order, one picture after another: one that looks around a pixel (a blur, a glow, a
         *  shifted color) starts from the finished picture of those before it, so a glow under a vignette is dark too. */
        fun parts(e: Effects): List<Effects> {
            val none = e.copy(texture = 0.0, clarity = 0.0, aberration = 0.0, vignette = 0.0, halation = 0.0, bloom = 0.0, grain = 0.0)
            val out = ArrayList<Effects>()
            var now = none
            fun step(on: Boolean, around: Boolean, add: (Effects) -> Effects) {
                if (!on) return
                if (around && now != none) { out.add(now); now = none }
                now = add(now)
            }
            step(e.texture != 0.0, true) { it.copy(texture = e.texture) }
            step(e.clarity != 0.0, true) { it.copy(clarity = e.clarity) }
            step(e.aberration > 0, true) { it.copy(aberration = e.aberration) }
            step(e.vignette > 0, false) { it.copy(vignette = e.vignette) }
            step(e.halation > 0, true) { it.copy(halation = e.halation) }
            step(e.bloom > 0, true) { it.copy(bloom = e.bloom) }
            step(e.grain > 0, false) { it.copy(grain = e.grain) }
            if (now != none || out.isEmpty()) out.add(now)
            return out
        }

        /** Where the halation tone curve bends (iOS halationKnee). */
        fun halationKnee(threshold: Double): DoubleArray {
            val start = 0.15 + 0.8 * threshold.coerceIn(0.0, 1.0)
            val span = 1 - start
            return doubleArrayOf(start, start + span * 0.2 / 0.45, start + span * 0.35 / 0.45)
        }

        /** Pixel sizes on a picture whose short side is `short` (iOS EffectsRenderer). */
        fun grainCell(size: Double, short: Double) = maxOf(0.5, short * (0.0007 + 0.0053 * size.coerceIn(0.0, 1.0)))
        fun bloomRadius(size: Double, short: Double) = short * (0.005 + 0.0625 * size.coerceIn(0.0, 1.0))
        fun halationBlur(size: Double, short: Double) = short * (0.002 + 0.03 * size.coerceIn(0.0, 1.0))

        private const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vUv;
            void main() {
              gl_Position = aFramePosition;
              vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
            }"""
        private const val FRAGMENT = """
            precision highp float;
            uniform sampler2D uTexSampler;
            uniform vec2 uSize;
            uniform float uFrame;
            uniform float uTexture;
            uniform float uClarity;
            uniform float uAberration;
            uniform float uVignette;
            uniform float uHalation;
            uniform float uHalBlur;
            uniform vec3 uKnee;
            uniform float uBloom;
            uniform float uBloomRadius;
            uniform float uBloomThreshold;
            uniform float uGrain;
            uniform float uGrainCell;
            varying vec2 vUv;

            float luma(vec3 c) { return dot(c, vec3(0.2126, 0.7152, 0.0722)); }
            // a Gaussian of sigma s pixels (32 taps on a sunflower spiral)
            vec4 blur(vec2 uv, float s) {
              vec4 acc = vec4(0.0); float wsum = 0.0;
              for (int i = 0; i < 32; i++) {
                float fi = float(i) + 0.5;
                float r = sqrt(fi / 32.0) * 2.5 * s;
                float a = fi * 2.39996;
                float w = exp(-0.5 * (r * r) / (s * s));
                acc += texture2D(uTexSampler, clamp(uv + vec2(cos(a), sin(a)) * r / uSize, 0.0, 1.0)) * w;
                wsum += w;
              }
              return acc / wsum;
            }
            // the halation curve (CIToneCurve through 5 points, here straight between them)
            float knee(float x) {
              if (x <= uKnee.x) return 0.0;
              if (x <= uKnee.y) return 0.08 * (x - uKnee.x) / max(uKnee.y - uKnee.x, 1e-4);
              if (x <= uKnee.z) return 0.08 + 0.42 * (x - uKnee.y) / max(uKnee.z - uKnee.y, 1e-4);
              return min(0.5 + 0.5 * (x - uKnee.z) / max(1.0 - uKnee.z, 1e-4), 1.0);
            }
            float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233))) * 43758.5453); }
            vec3 screen(vec3 a, vec3 b) { return 1.0 - (1.0 - min(a, 1.0)) * (1.0 - min(b, 1.0)); }

            void main() {
              vec4 src = texture2D(uTexSampler, vUv);
              vec3 c = src.rgb;
              float sh = min(uSize.x, uSize.y);
              // texture (fine detail) and clarity (midtone punch): unsharp masking up, towards a blur down
              if (uTexture > 0.0) c += (c - blur(vUv, sh * 0.0025).rgb) * uTexture * 1.4;
              if (uTexture < 0.0) c = mix(c, blur(vUv, sh * 0.0022).rgb, min(1.0, -uTexture * 0.85));
              if (uClarity > 0.0) c += (c - blur(vUv, sh * 0.03).rgb) * uClarity * 0.55;
              if (uClarity < 0.0) c = mix(c, blur(vUv, sh * 0.012).rgb, -uClarity * 0.5);
              c = max(c, 0.0);
              // chroma: red and green scaled outwards from the middle (red twice as far)
              if (uAberration > 0.0) {
                float k = uAberration * 0.01;
                c.r = texture2D(uTexSampler, 0.5 + (vUv - 0.5) / (1.0 + 2.0 * k)).r;
                c.g = texture2D(uTexSampler, 0.5 + (vUv - 0.5) / (1.0 + k)).g;
              }
              // vignette (CIVignetteEffect, falloff 0.6, measured to 1/255): its falloff and the intensity are mixed as
              // sRGB values, the light that stays is multiplied in
              if (uVignette > 0.0) {
                float d = min(length((vUv - 0.5) * uSize) / (length(uSize) * 0.5 * (1.05 - 0.45 * uVignette)), 2.05) - 1.0;
                float m = 0.5009 + d * (-0.84857 + d * (-0.01313 + d * (0.43991 + d * (0.0116 - 0.08971 * d))));
                m = 1.0 - uVignette * (1.0 - clamp(m, 0.0, 1.0));
                c *= m <= 0.04045 ? m / 12.92 : pow((m + 0.055) / 1.055, 2.4);
              }
              // halation: the bright parts, blurred, tinted red-orange, screened on
              if (uHalation > 0.0) {
                float g = 0.0; float wsum = 0.0; float s = uHalBlur;
                for (int i = 0; i < 32; i++) {
                  float fi = float(i) + 0.5;
                  float r = sqrt(fi / 32.0) * 2.5 * s;
                  float a = fi * 2.39996;
                  float w = exp(-0.5 * (r * r) / (s * s));
                  g += knee(luma(texture2D(uTexSampler, clamp(vUv + vec2(cos(a), sin(a)) * r / uSize, 0.0, 1.0)).rgb)) * w;
                  wsum += w;
                }
                g /= wsum;
                c = screen(c, vec3(1.0, 0.3, 0.12) * uHalation * g);
              }
              // bloom (CIBloom as measured: what the blurred picture adds over the picture itself, so flat parts stay as
              // they are), only where the spread brightness reaches the threshold
              if (uBloom > 0.0) {
                vec3 b = blur(vUv, uBloomRadius).rgb;
                vec3 bloomed = c + max(b - c, 0.0) * uBloom * 1.1;
                float m = 1.0;
                if (uBloomThreshold > 0.001) m = clamp(luma(blur(vUv, uBloomRadius * 0.5).rgb) / 0.2 + 1.0 - uBloomThreshold / 0.2, 0.0, 1.0);
                c = mix(c, bloomed, m);
              }
              // grain: gray noise cells (new every frame) in Overlay mode. Core Image's noise is see-through at random
              // too: its gray and its cover are two random numbers, both softened between the cells
              if (uGrain > 0.0) {
                vec2 q = vUv * uSize / uGrainCell - 0.5;
                vec2 base = floor(q); vec2 f = q - base;
                vec2 off = vec2(mod(uFrame * 97.0, 997.0), mod(uFrame * 61.0, 991.0));
                vec2 n = vec2(0.0); float ws = 0.0;
                for (int j = -1; j < 3; j++) for (int i = -1; i < 3; i++) {
                  vec2 k = vec2(float(i), float(j)); vec2 d = abs(k - f);
                  // cells about a pixel: blended with the next one; bigger: rounded
                  float w = uGrainCell > 1.2 ? exp(-dot(d, d) * 1.73) : max(0.0, 1.0 - d.x) * max(0.0, 1.0 - d.y);
                  vec2 cell = mod(base + k + off, 4096.0);
                  n += vec2(hash(cell), hash(cell + 0.37)) * w; ws += w;
                }
                n /= ws;
                float cover = max(n.y, 0.004);
                float g = 0.7 * n.x / cover + 0.15;
                vec3 w = min(c, 1.0);
                vec3 o = min(mix(2.0 * w * g, 1.0 - 2.0 * (1.0 - w) * (1.0 - g), step(0.5, w)), 1.0);
                c = mix(c, mix(c, o, cover), min(1.0, uGrain * 0.7));
              }
              // on a see-through picture the colors stay inside their alpha
              gl_FragColor = vec4(max(src.a < 0.999 ? min(c, vec3(src.a)) : c, 0.0), src.a);
            }"""
    }

    private class Program(useHdr: Boolean, private val first: Effects, private val now: (() -> Effects)?) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        private fun set(name: String, v: Float) { runCatching { gl.setFloatUniform(name, v) } }

        private val passes = GlPasses(useHdr)
        private var short = 1.0
        private var w = 0; private var h = 0
        private var shown: Effects? = null
        private var parts = emptyList<Effects>()

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            short = minOf(inputWidth, inputHeight).toDouble(); w = inputWidth; h = inputHeight
            runCatching { gl.setFloatsUniform("uSize", floatArrayOf(inputWidth.toFloat(), inputHeight.toFloat())) }
            take(now?.invoke() ?: first)
            return Size(inputWidth, inputHeight)
        }

        private fun take(e: Effects) { shown = e; parts = parts(e); put(parts[0]) }

        private fun put(e: Effects) {
            set("uTexture", e.texture.toFloat()); set("uClarity", e.clarity.toFloat())
            set("uAberration", e.aberration.toFloat()); set("uVignette", e.vignette.toFloat())
            set("uHalation", e.halation.toFloat()); set("uHalBlur", halationBlur(e.halationSize, short).toFloat())
            val k = halationKnee(e.halationThreshold)
            runCatching { gl.setFloatsUniform("uKnee", floatArrayOf(k[0].toFloat(), k[1].toFloat(), k[2].toFloat())) }
            set("uBloom", e.bloom.toFloat()); set("uBloomRadius", bloomRadius(e.bloomSize, short).toFloat())
            set("uBloomThreshold", e.bloomThreshold.toFloat())
            set("uGrain", e.grain.toFloat()); set("uGrainCell", grainCell(e.grainSize, short).toFloat())
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            now?.invoke()?.let { if (it != shown) take(it) }
            val out = if (parts.size > 1) passes.bound() else 0
            var src = inputTexId
            for ((i, e) in parts.withIndex()) {
                if (parts.size > 1) {
                    put(e)
                    if (i < parts.size - 1) passes.target("fx${i % 2}", w, h).let { passes.focus(it.fbo, w, h) } else passes.focus(out, w, h)
                }
                gl.use()
                gl.setSamplerTexIdUniform("uTexSampler", src, 0)
                set("uFrame", Math.round(presentationTimeUs / 1_000_000.0 * 30).toFloat())
                gl.bindAttributesAndUniforms()
                GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
                if (i < parts.size - 1) src = passes.target("fx${i % 2}", w, h).tex
            }
        }

        override fun release() { super.release(); passes.release(); gl.delete() }
    }
}
