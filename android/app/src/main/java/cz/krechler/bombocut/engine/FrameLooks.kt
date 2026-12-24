// The plain picture effects of iOS 1.5.2 as GL passes: Gaussian Blur (FXRenderer.gaussian), Invert Color
// (FXRenderer.invert) and Wiggle (WiggleRenderer, the same noise as model/WiggleNoise). On a whole frame their edges are
// held; on a layer with see-through parts LayerLooks runs them (the edge blurs and wobbles too).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.FrameSteps
import cz.krechler.bombocut.model.GaussianBlurFX
import cz.krechler.bombocut.model.InvertColorFX
import cz.krechler.bombocut.model.WiggleFX
import kotlin.math.roundToInt

/** A blur of the whole picture, its edges held (the frame doesn't go dark at its sides). `sigma`: in this picture's
 *  pixels from its short side (null: the effect's own part of it). */
class GaussianBlurEffect(private val g: GaussianBlurFX, private val sigma: Double? = null) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = object : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private var w = 0; private var h = 0; private var s = 0.0
        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = inputWidth; h = inputHeight
            s = minOf(sigma ?: g.sigma(minOf(w, h).toDouble()), 300.0)
            return Size(w, h)
        }
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val out = gl.bound()
            val soft = gl.wideBlur(inputTexId, w, h, s, "gauss")
            gl.focus(out, w, h)
            gl.pass(GlPasses.COPY, soft ?: inputTexId, null)
        }
        override fun release() { super.release(); gl.release() }
    }
}

/** The chosen channels turned to their negative; only the colors, a see-through part stays see-through. */
class InvertColorEffect(private val v: InvertColorFX) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = object : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        override fun configure(inputWidth: Int, inputHeight: Int): Size = Size(inputWidth, inputHeight)
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            gl.pass(INVERT, inputTexId, null) { it.setFloatsUniform("uOn", floatArrayOf(if (v.red) 1f else 0f, if (v.green) 1f else 0f, if (v.blue) 1f else 0f)) }
        }
        override fun release() { super.release(); gl.release() }
    }

    private companion object {
        // colors multiplied by their alpha: the negative of c in that form is a - c
        const val INVERT = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec3 uOn;
            varying vec2 vUv;
            void main() {
              vec4 c = texture2D(uTex, vUv);
              gl_FragColor = vec4(mix(c.rgb, vec3(c.a) - c.rgb, uOn), c.a);
            }"""
    }
}

/** Every pixel taken from a spot a little beside it, its colors and its alpha together. `start`: when the clip or layer
 *  starts; `key`: its name (WiggleFX.key), so each wiggles its own way; `short`: the canvas's short side in this picture's
 *  pixels at an output time (null: the picture is the canvas); `free`: outside the picture is see-through (a layer), else
 *  the frame's edge pixels are carried out; `steps`, `lead`: Stop Motion on the same clip or layer, so both jump
 *  together (HoldFrames.index). */
class WiggleEffect(private val v: WiggleFX, private val start: Double, private val key: String,
                   private val free: Boolean = false, private val short: ((Long) -> Double)? = null,
                   private val steps: FrameSteps? = null, private val lead: Double = 0.0) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = object : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private var w = 0; private var h = 0
        override fun configure(inputWidth: Int, inputHeight: Int): Size { w = inputWidth; h = inputHeight; return Size(w, h) }
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val s = short?.invoke(presentationTimeUs) ?: minOf(w, h).toDouble()
            val reach = v.reach(s)
            if (reach <= 0.05) { gl.pass(GlPasses.COPY, inputTexId, null); return }
            // (half a microsecond: the time came in whole ones, a held picture must not fall into the one before)
            val z = v.phase(presentationTimeUs / 1e6 + 5e-7 - start, steps, lead)
            gl.pass(WIGGLE, inputTexId, null) { g ->
                g.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
                g.setFloatsUniform("uG", floatArrayOf((1 / v.wavelength(s)).toFloat(), reach.toFloat(), z, WiggleFX.seed(key).toFloat()))
                g.setFloatUniform("uFree", if (free) 1f else 0f)
            }
        }
        override fun release() { super.release(); gl.release() }
    }

    private companion object {
        const val WIGGLE = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uSize;
            uniform vec4 uG;
            uniform float uFree;
            varying vec2 vUv;
            float wgh(vec3 p, float s) {
              p = vec3(p.x + s * 13.0, p.y + s * 7.0, p.z - 1024.0 * floor(p.z / 1024.0));
              p = fract(p * 0.1031);
              p += dot(p, p.zyx + 31.32);
              return fract((p.x + p.y) * p.z);
            }
            float wgv(vec3 p, float s) {
              vec3 i = floor(p);
              vec3 f = p - i;
              vec3 u = f * f * f * (f * (f * 6.0 - 15.0) + 10.0);
              float a0 = mix(mix(wgh(i, s), wgh(i + vec3(1.0, 0.0, 0.0), s), u.x),
                             mix(wgh(i + vec3(0.0, 1.0, 0.0), s), wgh(i + vec3(1.0, 1.0, 0.0), s), u.x), u.y);
              float a1 = mix(mix(wgh(i + vec3(0.0, 0.0, 1.0), s), wgh(i + vec3(1.0, 0.0, 1.0), s), u.x),
                             mix(wgh(i + vec3(0.0, 1.0, 1.0), s), wgh(i + vec3(1.0, 1.0, 1.0), s), u.x), u.y);
              return mix(a0, a1, u.z);
            }
            float wgtwo(vec2 q, float z, float s) {
              float a = wgv(vec3(q, z), s) * 2.0 - 1.0;
              float b = wgv(vec3(q * 2.03 + vec2(5.2, 1.3), z * 2.0), s) * 2.0 - 1.0;
              return (a + 0.5 * b) / 1.5;
            }
            void main() {
              vec2 dc = vUv * uSize;
              vec2 q = dc * uG.x;
              vec2 p = (dc + uG.y * vec2(wgtwo(q, uG.z, uG.w), wgtwo(q, uG.z + 337.0, uG.w))) / uSize;
              if (uFree > 0.5 && (p.x < 0.0 || p.y < 0.0 || p.x > 1.0 || p.y > 1.0)) gl_FragColor = vec4(0.0);
              else gl_FragColor = texture2D(uTex, clamp(p, 0.5 / uSize, 1.0 - 0.5 / uSize));
            }"""
    }
}

/** A blur of any width: a big sigma works on a smaller copy (17 taps would leave gaps between them). Null: no blur. */
fun GlPasses.wideBlur(src: Int, w: Int, h: Int, sigma: Double, name: String): Int? {
    if (sigma <= 0.3) return null
    val f = maxOf(1.0, sigma / 4)
    val lw = maxOf(4, (w / f).roundToInt()); val lh = maxOf(4, (h / f).roundToInt())
    val low = if (f > 1) shrink(src, w, h, lw, lh, "$name.low").tex else src
    return blur(low, lw, lh, (sigma * lh / h).toFloat(), name).tex
}
