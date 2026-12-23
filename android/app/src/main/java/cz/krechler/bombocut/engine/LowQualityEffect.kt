// Low Quality (iOS 1.5 17, LowQualityRenderer): the picture as a cheap toy digital camera makes it, all of it at the
// low resolution, in the order the light goes through such a camera: shrink (averaged), sharpness loss, color loss
// (colors bleed past the edges, washed out, milky blacks, banding), over-sharpening, sensor noise, back up as blocks.
// On a clip it works on the clip's own picture (Android-obdoba of iOS's finished picture, like Dadcam); `short` is the
// canvas's short side in this picture's pixels (null: the picture is the canvas). A layer's see-through parts stay so.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.LowQualityFX
import cz.krechler.bombocut.model.LowQualityLook
import kotlin.math.roundToInt

class LowQualityEffect(private val q: LowQualityFX, private val start: Double = 0.0, private val short: ((Long) -> Double)? = null,
                       private val layer: Boolean = false) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, this)

    private class Program(useHdr: Boolean, val e: LowQualityEffect) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private var w = 0; private var h = 0

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = inputWidth; h = inputHeight
            return Size(w, h)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val q = e.q
            val out = gl.bound()
            val canvasShort = maxOf(1.0, e.short?.invoke(presentationTimeUs) ?: minOf(w, h).toDouble())
            val s = LowQualityLook.workScale(q.pixelation, canvasShort)
            val lw = maxOf(1, (w * s).roundToInt()); val lh = maxOf(1, (h * s).roundToInt())
            val sy = lh.toDouble() / h
            val lowShort = canvasShort * sy
            // 1. shrink
            val a = if (s < 0.999) gl.lanczos(inputTexId, w, h, lw, lh, "lq.low") else gl.shrink(inputTexId, w, h, lw, lh, "lq.low")
            // 2. sharpness loss
            val b = gl.blur(a.tex, lw, lh, (LowQualityLook.blurRadius(q.blur, canvasShort) * sy).toFloat(), "lq.soft")
            // 3. color loss: the color smeared a little past the edges, then washed out, milky blacks, banding
            val c = LowQualityLook.unit(q.colorLoss)
            val smear = gl.blur(b.tex, lw, lh, if (c > 0.01) maxOf(0.6, c * 5 * lowShort / 1080).toFloat() else 0f, "lq.smear")
            val colored = gl.target("lq.color", lw, lh)
            gl.pass(COLOR, b.tex, colored) { g ->
                g.setSamplerTexIdUniform("uSmear", smear.tex, 1)
                g.setFloatsUniform("uLoss", floatArrayOf(c.toFloat(), LowQualityLook.saturation(c).toFloat(),
                    LowQualityLook.contrast(c).toFloat(), LowQualityLook.lift(c).toFloat()))
                g.setFloatUniform("uLevels", LowQualityLook.levels(c).toFloat())
            }
            // 4. over-sharpening (its blur), 5. noise and 6. the blocks in the last pass
            val sharp = LowQualityLook.unit(q.sharpen)
            val unsharp = gl.blur(colored.tex, lw, lh, if (sharp > 0.01) maxOf(1.0, 2.5 * lowShort / 1080).toFloat() else 0f, "lq.unsharp")
            gl.focus(out, w, h)
            val t = presentationTimeUs / 1e6 - e.start
            gl.pass(FINAL, colored.tex, null) { g ->
                g.setSamplerTexIdUniform("uBlur", unsharp.tex, 1)
                g.setSamplerTexIdUniform("uShape", b.tex, 2)
                g.setFloatsUniform("uLow", floatArrayOf(lw.toFloat(), lh.toFloat()))
                g.setFloatUniform("uSharp", (2.5 * sharp).toFloat())
                g.setFloatUniform("uNoise", LowQualityLook.unit(q.noise).toFloat())
                g.setFloatUniform("uFrame", kotlin.math.floor(maxOf(0.0, t) * 30).toFloat())
                g.setFloatUniform("uLayer", if (e.layer) 1f else 0f)
            }
            GLES20.glActiveTexture(GLES20.GL_TEXTURE2); GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)
            GlTidy.secondTexture()
        }

        override fun release() { super.release(); gl.release() }
    }

    companion object {
        /** CIColorBlendMode (the smeared color with the sharp picture's brightness), CIColorControls, the lift and
         *  CIColorPosterize, on straight colors. */
        private const val COLOR = """
            precision highp float;
            uniform sampler2D uTex, uSmear;
            uniform vec4 uLoss;
            uniform float uLevels;
            varying vec2 vUv;
            float lum(vec3 c) { return dot(c, vec3(0.3, 0.59, 0.11)); }
            vec3 clipColor(vec3 c) {
              float l = lum(c); float n = min(min(c.r, c.g), c.b); float x = max(max(c.r, c.g), c.b);
              if (n < 0.0) c = l + (c - l) * l / (l - n);
              if (x > 1.0) c = l + (c - l) * (1.0 - l) / (x - l);
              return c;
            }
            void main() {
              vec4 p = texture2D(uTex, vUv);
              if (uLoss.x <= 0.01) { gl_FragColor = p; return; }
              vec4 s = texture2D(uSmear, vUv);
              vec3 c = p.a > 0.0001 ? p.rgb / p.a : vec3(0.0);
              vec3 sc = s.a > 0.0001 ? s.rgb / s.a : vec3(0.0);
              c = clipColor(sc + (lum(c) - lum(sc)));
              float l = dot(c, vec3(0.2125, 0.7154, 0.0721));
              c = mix(vec3(l), c, uLoss.y);
              c = (c - 0.5) * uLoss.z + 0.5;
              c = c * (1.0 - uLoss.w) + uLoss.w;
              // (measured: CIColorPosterize rounds to the nearest of its whole number of steps)
              float n = max(floor(uLevels), 2.0) - 1.0;
              c = floor(clamp(c, 0.0, 1.0) * n + 0.5) / n;
              gl_FragColor = vec4(c * p.a, p.a);
            }"""

        /** The over-sharpening, the noise (soft light) and the blocks (each low pixel read at its middle). */
        private const val FINAL = """
            precision highp float;
            uniform sampler2D uTex, uBlur, uShape;
            uniform vec2 uLow;
            uniform float uSharp, uNoise, uFrame, uLayer;
            varying vec2 vUv;
            float hash(vec2 p, float k) { return fract(sin(dot(p + k, vec2(127.1, 311.7))) * 43758.5453); }
            float soft(float b, float s) {
              if (s <= 0.5) return b - (1.0 - 2.0 * s) * b * (1.0 - b);
              float d = b <= 0.25 ? ((16.0 * b - 12.0) * b + 4.0) * b : sqrt(b);
              return b + (2.0 * s - 1.0) * (d - b);
            }
            void main() {
              vec2 px = floor(vUv * uLow);
              vec2 uv = (px + 0.5) / uLow;
              vec4 p = texture2D(uTex, uv);
              vec3 c = p.a > 0.0001 ? p.rgb / p.a : vec3(0.0);
              if (uSharp > 0.01) {
                vec4 q = texture2D(uBlur, uv);
                vec3 bc = q.a > 0.0001 ? q.rgb / q.a : vec3(0.0);
                c = clamp(c + (c - bc) * uSharp, 0.0, 1.0);
              }
              if (uNoise > 0.01) {
                vec2 sh = vec2(mod(uFrame * 7919.0, 997.0), mod(uFrame * 104729.0, 991.0));
                float a = 0.35 * uNoise; float ch = 0.4 * a; float bias = 0.5 - (a + ch) / 2.0;
                float r = hash(px + sh, 0.0), g = hash(px + sh, 17.0), b = hash(px + sh, 41.0);
                vec3 grain = vec3((a + ch) * r, a * r + ch * g, a * r + ch * b) + bias;
                c = vec3(soft(c.r, grain.r), soft(c.g, grain.g), soft(c.b, grain.b));
              }
              float alpha = uLayer > 0.5 ? texture2D(uShape, uv).a : p.a;
              gl_FragColor = vec4(clamp(c, 0.0, 1.0) * alpha, alpha);
            }"""
    }
}
