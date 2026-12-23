// Lens Blur and Helios (iOS 1.5 16, BokehRenderer): a gather bokeh. Each pixel averages the picture over a disc shaped
// like the lens's aperture (round or 5 to 9 blades), the bright parts lifted first so a light opens up into a bright
// disc. Rim, onion rings, color fringes, cat eye toward the edges. Helios: round discs that turn into cat's eyes along
// the circles around the center, a sharp middle. The kernel is iOS's Core Image kernel in GLSL, worked out on a smaller
// copy (a disc only needs so many samples across); the sharp parts (the subject, Helios's middle) come from the full
// size picture. On a clip it works on the clip's own picture (Android-obdoba, like Dadcam), the subject mask too.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.BokehParams
import kotlin.math.hypot
import kotlin.math.roundToInt

/** `mask`: the subject's stored masks and the source time at an output time (null: nothing stays sharp but Helios's middle). */
class BokehEffect(private val p: BokehParams, private val preview: Boolean,
                  private val mask: Pair<MaskTrack, (Long) -> Double>? = null,
                  /** The part of this picture the mask covers, around its middle (a layer with room around it). */
                  private val maskFit: Pair<Double, Double> = 1.0 to 1.0,
                  /** A layer's see-through edge (iOS renderWithShape): plain discs, half the rings. */
                  private val shape: Boolean = false,
                  /** The mask already where the subject is in this picture, as a texture (its top row first). */
                  private val found: (() -> Int)? = null) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, this)

    companion object {
        /** Sample rings across the disc: 6 in the editor, 10 in the export. */
        fun rings(preview: Boolean): Int = if (preview) 6 else 10

        /** How much the picture is shrunk to work on: the disc's radius at most ~1.8 pixels per ring. */
        fun workScale(radiusPx: Double, rings: Int): Double = if (radiusPx <= 0) 1.0 else minOf(1.0, maxOf(rings, 1) * 1.8 / radiusPx)

        private const val KERNEL = """
            precision highp float;
            uniform sampler2D uTex, uMask;
            uniform vec2 uLow;
            uniform vec4 uGeo, uShape, uLook, uHelios, uExtra;
            varying vec2 vUv;
            vec4 src(vec2 p) { return texture2D(uTex, clamp(p / uLow, 0.0, 1.0)); }
            uniform vec2 uFit;
            float msk(vec2 p) {
              vec2 q = (p / uLow - 0.5) / uFit + 0.5;
              if (uFit.x < 0.9999 && (q.x < 0.0 || q.y < 0.0 || q.x > 1.0 || q.y > 1.0)) return 0.0;
              q = clamp(q, 0.0, 1.0);
              return texture2D(uMask, vec2(q.x, 1.0 - q.y)).r;
            }
            void main() {
              vec2 dc = vUv * uLow;
              vec2 rel = (dc - uGeo.xy) / uGeo.z;
              float d = length(rel);
              vec2 u = d > 0.0001 ? rel / d : vec2(1.0, 0.0);
              vec2 tg = vec2(-u.y, u.x);
              bool hel = uHelios.w > 0.5;
              float dd = min(d, 1.0);
              float R = uGeo.w * (hel ? mix(uHelios.z, 1.0, smoothstep(0.0, 1.0, dd)) : 1.0);
              float cv = hel ? uHelios.x * pow(clamp((d - 0.08) / 0.92, 0.0, 1.0), 1.15) : 0.0;
              float hw = 1.0 - cv * 0.5;
              float hl = sqrt(max(1.0 - cv * cv * 0.25, 0.0));
              float st = 1.0 + uHelios.y * dd * dd;
              vec4 orig = src(dc);
              if (R < 0.6) { gl_FragColor = orig; return; }
              float useMask = uShape.w;
              float n = uShape.x;
              float seg = n > 2.5 ? 6.2831853 / n : 1.0;
              float cosHalf = n > 2.5 ? cos(3.14159265 / n) : 1.0;
              float a = uLook.x;
              float fr = uLook.w;
              float outer = 1.0 + fr;
              float rings = uShape.z;
              vec2 cat = rel * uExtra.x * 1.1;
              float spin = fract(sin(dot(dc, vec2(12.9898, 78.233))) * 43758.5453) * 6.2831853;
              float top = 1.0 / (1.0001 - a);
              vec3 acc = vec3(0.0);
              vec3 wsum = vec3(0.0);
              for (float i = 0.0; i <= 12.0; i += 1.0) {
                if (i > rings) { break; }
                float rho = rings > 0.0 ? i / rings * outer : 0.0;
                float cnt = max(1.0, i * 6.0);
                for (float j = 0.0; j < 72.0; j += 1.0) {
                  if (j >= cnt) { break; }
                  float ang = (j + 0.5 * mod(i, 2.0)) / cnt * 6.2831853 + spin;
                  float pr = 1.0;
                  if (n > 2.5) {
                    float q = mod(ang - uShape.y, seg) - seg * 0.5;
                    pr = cosHalf / cos(q);
                  }
                  vec2 dir = vec2(cos(ang), sin(ang));
                  vec2 o = dir * rho * pr;
                  float rr = rho;
                  vec2 oo = o;
                  if (hel) {
                    float ra = dot(o, u) * hw;
                    float ta = dot(o, tg) * hl;
                    rr = length(vec2(abs(ra) + cv * 0.5, ta));
                    if (rr > outer) { continue; }
                    oo = u * ra + tg * ta * st;
                  } else if (length(o + cat) > outer) { continue; }
                  vec2 p = dc + oo * R;
                  vec4 c = src(p);
                  float mw = useMask > 0.5 ? 1.0 - msk(p) : 1.0;
                  vec3 cc = clamp(c.rgb, 0.0, 1.0);
                  vec3 hdr = cc / (vec3(1.0001) - cc * a) + (c.rgb - cc);
                  float edge = rr / outer;
                  float w = mw * max(0.05, 1.0 + uLook.y * 2.5 * smoothstep(0.62, 0.98, edge)
                            + uLook.z * 0.6 * sin(edge * 28.0)
                            + uExtra.y * 0.8 * dot(dir, vec2(0.6, 0.8)) * edge) + 0.00001;
                  vec3 inside = vec3(smoothstep(outer + 0.06, outer - 0.06, rr),
                                     smoothstep(1.06, 0.94, rr),
                                     smoothstep(1.0 - fr + 0.06, 1.0 - fr - 0.06, rr));
                  vec3 ww = w * inside;
                  acc += hdr * ww;
                  wsum += ww;
                }
              }
              vec3 hdr = acc / max(wsum, vec3(0.00001));
              vec3 hc = min(hdr, vec3(top));
              vec3 col = hc / (vec3(1.0) + hc * a) + max(hdr - vec3(top), vec3(0.0));
              gl_FragColor = vec4(col, orig.a);
            }"""

        /** The blur over the full size picture, the sharp middle and the subject kept from it. */
        private const val FINAL = """
            precision highp float;
            uniform sampler2D uTex, uBlur, uMask;
            uniform vec2 uSize, uFit;
            uniform vec3 uSharp;
            uniform float uUseMask;
            varying vec2 vUv;
            void main() {
              vec4 base = texture2D(uTex, vUv);
              vec4 bl = texture2D(uBlur, vUv);
              float keep = 0.0;
              if (uSharp.z > 0.5) {
                float d = length(vUv * uSize - uSize * 0.5);
                keep = clamp((uSharp.y - d) / max(uSharp.y - uSharp.x, 0.001), 0.0, 1.0);
              }
              vec2 q = (vUv - 0.5) / uFit + 0.5;
              bool inside = q.x >= 0.0 && q.y >= 0.0 && q.x <= 1.0 && q.y <= 1.0;
              if (uUseMask > 0.5 && inside) keep = max(keep, texture2D(uMask, vec2(q.x, 1.0 - q.y)).r);
              gl_FragColor = mix(bl, base, keep);
            }"""
    }

    private class Program(useHdr: Boolean, val e: BokehEffect) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private val masks = MaskTexture()
        private var w = 0; private var h = 0

        override fun configure(inputWidth: Int, inputHeight: Int): Size { w = inputWidth; h = inputHeight; return Size(w, h) }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            // on a shape no lifted highlights, rims, rings, fringes or uneven sides: they change brightness, not the shape
            val p = if (e.shape) e.p.copy(highlight = 0.0, rim = 0.0, onion = 0.0, fringe = 0.0, uneven = 0.0) else e.p
            val out = gl.bound()
            // the editor's preview: lighter while playing (HeavyFX, iOS 1.5 25); the export always full
            val full = if (e.preview) HeavyFX.previewRings(rings(true)) else rings(false)
            val rings = if (e.shape) maxOf(3, full / 2) else full
            val R = p.radius * minOf(w, h)
            val s = workScale(R, rings)
            val lw = maxOf(8, (w * s).roundToInt()); val lh = maxOf(8, (h * s).roundToInt())
            val rWork = R * s
            val m = e.found?.invoke() ?: e.mask?.let { (track, at) -> masks.at(track, at(presentationTimeUs)) }
            // (playing: made by halving, the export: Lanczos, like iOS fastShrink)
            val low = if (e.preview || s >= 0.999) gl.shrink(inputTexId, w, h, lw, lh, "bk.low") else gl.lanczos(inputTexId, w, h, lw, lh, "bk.low")
            // a hair of softening fills the gaps between the samples of the outer rings
            val spacing = rWork / maxOf(rings, 1)
            val work = if (spacing > 0.8) gl.blur(low.tex, lw, lh, (spacing * 0.45).toFloat(), "bk.soft") else low
            val blurred = gl.target("bk.blur", lw, lh)
            gl.pass(KERNEL, work.tex, blurred) { g ->
                g.setSamplerTexIdUniform("uMask", m ?: work.tex, 1)
                g.setFloatsUniform("uLow", floatArrayOf(lw.toFloat(), lh.toFloat()))
                g.setFloatsUniform("uFit", floatArrayOf(e.maskFit.first.toFloat(), e.maskFit.second.toFloat()))
                g.setFloatsUniform("uGeo", floatArrayOf(lw / 2f, lh / 2f, (hypot(lw.toDouble(), lh.toDouble()) / 2).toFloat(), rWork.toFloat()))
                g.setFloatsUniform("uShape", floatArrayOf(p.blades.toFloat(), p.rotation.toFloat(), rings.toFloat(), if (m == null) 0f else 1f))
                g.setFloatsUniform("uLook", floatArrayOf(p.highlight.coerceIn(0.0, 0.97).toFloat(), p.rim.toFloat(), p.onion.toFloat(), p.fringe.toFloat()))
                g.setFloatsUniform("uHelios", if (p.helios) floatArrayOf(p.vesica.toFloat(), p.stretch.toFloat(), p.center.toFloat(), 1f) else floatArrayOf(0f, 0f, 1f, 0f))
                g.setFloatsUniform("uExtra", floatArrayOf(p.catEye.toFloat(), p.uneven.toFloat(), 0f, 0f))
            }
            gl.focus(out, w, h)
            val hd = hypot(w.toDouble(), h.toDouble()) / 2
            gl.pass(FINAL, inputTexId, null) { g ->
                g.setSamplerTexIdUniform("uBlur", blurred.tex, 1)
                g.setSamplerTexIdUniform("uMask", m ?: blurred.tex, 2)
                g.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
                g.setFloatsUniform("uSharp", floatArrayOf((maxOf(0.0, p.sharp) * hd).toFloat(), ((p.sharp + maxOf(p.falloff, 0.01)) * hd).toFloat(), if (p.sharp > 0) 1f else 0f))
                g.setFloatsUniform("uFit", floatArrayOf(e.maskFit.first.toFloat(), e.maskFit.second.toFloat()))
                g.setFloatUniform("uUseMask", if (m == null) 0f else 1f)
            }
            GLES20.glActiveTexture(GLES20.GL_TEXTURE2); GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)
            GlTidy.secondTexture()
        }

        override fun release() { super.release(); gl.release(); masks.release() }
    }
}
