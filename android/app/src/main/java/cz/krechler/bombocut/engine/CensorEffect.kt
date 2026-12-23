// Censor Blur and Censor Bar (iOS 1.5 09 and 11, FrameCompositor.censorUpright, FXRenderer.censor / eyeBars) on the
// upright picture of a clip or video layer, before it is placed: squares or a blur over the whole picture, or only over
// its areas (the drawn box, followed or not, every face, the eyes, whole people) with a soft edge, and the solid bar
// over each pair of eyes on top. The areas are worked out for the frame's source time on the CPU (CensorFX, the same
// numbers as iOS, also the analyses an iPhone made), the shader draws them.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.CensorFX
import cz.krechler.bombocut.model.CensorStyle
import cz.krechler.bombocut.model.SubjectMask
import kotlin.math.roundToInt

/** `source`: source seconds at an output time (microseconds); `file`: the footage the analyses belong to; `people`:
 *  the person masks of that footage when Cenzurovat lidi is on and they are ready. */
class CensorEffect(private val c: CensorFX, private val file: String?, private val source: (Long) -> Double,
                   private val people: MaskTrack? = null,
                   /** On an adjustment layer: what was found in this very frame. */
                   private val now: (() -> Now)? = null) : GlEffect {
    /** `people`: their mask as a texture, its top row first. */
    class Now(val regions: List<cz.krechler.bombocut.model.CensorRegion>, val bars: List<cz.krechler.bombocut.model.EyeBar>, val people: Int?)

    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, this)

    companion object {
        const val MAX = 8

        /** Blur sigma in pixels on a picture whose short side is `side` (iOS: 1 % to 8 % of it, at least 2). */
        fun blurSigma(side: Double, blockSize: Double): Double = maxOf(2.0, side * (0.01 + 0.07 * blockSize.coerceIn(0.0, 1.0)))

        private const val FRAGMENT = """
            precision highp float;
            uniform sampler2D uTex, uCover, uPeople;
            uniform vec2 uSize;
            uniform float uBlock, uStyle, uWhole, uSoft, uUsePeople;
            uniform vec4 uRect[8];
            uniform float uEll[8];
            uniform float uRects;
            uniform vec4 uBar[8];
            uniform float uBarAngle[8];
            uniform float uBars;
            uniform vec3 uBarColor;
            varying vec2 vUv;
            float region(vec2 p, vec4 r, float ell) {
              vec2 c = r.xy + r.zw * 0.5;
              vec2 h = max(r.zw * 0.5, vec2(0.5));
              float sd;
              if (ell > 0.5) {
                vec2 q = (p - c) / h;
                sd = (length(q) - 1.0) * min(h.x, h.y);
              } else {
                vec2 d = abs(p - c) - h;
                sd = length(max(d, 0.0)) + min(max(d.x, d.y), 0.0);
              }
              return clamp(0.5 - sd / max(uSoft, 1.0), 0.0, 1.0);
            }
            void main() {
              vec4 col = texture2D(uTex, vUv);
              // pixels with the top-left origin the areas use
              vec2 p = vec2(vUv.x, 1.0 - vUv.y) * uSize;
              float m = uWhole;
              for (int i = 0; i < 8; i++) {
                if (float(i) >= uRects) break;
                m = max(m, region(p, uRect[i], uEll[i]));
              }
              if (uUsePeople > 0.5) m = max(m, texture2D(uPeople, vec2(vUv.x, 1.0 - vUv.y)).r);
              if (m > 0.001) {
                vec4 cover;
                if (uStyle < 0.5) {
                  vec2 px = vUv * uSize - uSize * 0.5;
                  vec2 cell = (floor(px / uBlock) + 0.5) * uBlock + uSize * 0.5;
                  cover = texture2D(uTex, clamp(cell / uSize, 0.0, 1.0));
                } else {
                  cover = texture2D(uCover, vUv);
                }
                col = mix(col, cover, m);
              }
              for (int i = 0; i < 8; i++) {
                if (float(i) >= uBars) break;
                vec4 b = uBar[i];
                float a = uBarAngle[i];
                vec2 d = p - b.xy;
                vec2 q = vec2(d.x * cos(a) + d.y * sin(a), -d.x * sin(a) + d.y * cos(a));
                vec2 e = abs(q) - vec2(b.z, b.w) * 0.5;
                float inside = clamp(0.5 - max(e.x, e.y), 0.0, 1.0);
                col = mix(col, vec4(uBarColor * col.a, col.a), inside);
              }
              gl_FragColor = col;
            }"""
    }

    private class Program(useHdr: Boolean, val e: CensorEffect) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private val masks = MaskTexture()
        private var w = 0; private var h = 0

        override fun configure(inputWidth: Int, inputHeight: Int): Size { w = inputWidth; h = inputHeight; return Size(w, h) }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val c = e.c
            val out = gl.bound()
            val s = e.source(presentationTimeUs)
            val W = w.toDouble(); val H = h.toDouble()
            val side = minOf(W, H)
            val live = e.now?.invoke()
            val regions = if (c.coversWhole) emptyList() else (live?.regions ?: c.regions(s, e.file, W, H)).take(MAX)
            val bars = (live?.bars ?: c.eyeBars(s, e.file, W, H)).take(MAX)
            val people = if (live != null) live.people else if (c.people && !c.coversWhole) e.people?.let { masks.at(it, s, SubjectMask(feather = 0.15 + 0.5 * c.feather)) } else null
            val anything = c.coversWhole || regions.isNotEmpty() || people != null
            // the blur: on a smaller copy, so a big one costs about the same as a small one
            var cover = inputTexId
            if (anything && c.style == CensorStyle.blur) {
                val sigma = blurSigma(side, c.blockSize)
                val k = minOf(1.0, 6.0 / sigma)
                val lw = maxOf(4, (w * k).roundToInt()); val lh = maxOf(4, (h * k).roundToInt())
                val small = gl.shrink(inputTexId, w, h, lw, lh, "cz.low")
                cover = gl.blur(small.tex, lw, lh, (sigma * k).toFloat(), "cz.blur").tex
                gl.focus(out, w, h)
            }
            gl.pass(FRAGMENT, inputTexId, null, late = { g ->
                val rects = FloatArray(4 * MAX); val ell = FloatArray(MAX)
                regions.forEachIndexed { i, r -> rects[4 * i] = (r.rect.x * W).toFloat(); rects[4 * i + 1] = (r.rect.y * H).toFloat()
                    rects[4 * i + 2] = (r.rect.w * W).toFloat(); rects[4 * i + 3] = (r.rect.h * H).toFloat(); ell[i] = if (r.ellipse) 1f else 0f }
                GLES20.glUniform4fv(g.getUniformLocation("uRect[0]"), MAX, rects, 0)
                GLES20.glUniform1fv(g.getUniformLocation("uEll[0]"), MAX, ell, 0)
                                val bv = FloatArray(4 * MAX); val ba = FloatArray(MAX)
                bars.forEachIndexed { i, b -> bv[4 * i] = b.cx.toFloat(); bv[4 * i + 1] = b.cy.toFloat(); bv[4 * i + 2] = b.length.toFloat(); bv[4 * i + 3] = b.thickness.toFloat(); ba[i] = b.angle.toFloat() }
                GLES20.glUniform4fv(g.getUniformLocation("uBar[0]"), MAX, bv, 0)
                GLES20.glUniform1fv(g.getUniformLocation("uBarAngle[0]"), MAX, ba, 0)
            }) { g ->
                g.setFloatUniform("uRects", regions.size.toFloat())
                g.setFloatUniform("uBars", bars.size.toFloat())
                g.setSamplerTexIdUniform("uCover", cover, 1)
                g.setSamplerTexIdUniform("uPeople", people ?: inputTexId, 2)
                g.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
                g.setFloatUniform("uBlock", cz.krechler.bombocut.engine.MosaicEffect.block(w, c.blockSize))
                g.setFloatUniform("uStyle", if (c.style == CensorStyle.pixels) 0f else 1f)
                g.setFloatUniform("uWhole", if (c.coversWhole) 1f else 0f)
                g.setFloatUniform("uSoft", (side * 0.06 * c.feather.coerceIn(0.0, 1.0)).toFloat())
                g.setFloatUniform("uUsePeople", if (people != null) 1f else 0f)
                g.setFloatsUniform("uBarColor", floatArrayOf(c.barColor.r.toFloat(), c.barColor.g.toFloat(), c.barColor.b.toFloat()))
            }
            GLES20.glActiveTexture(GLES20.GL_TEXTURE2); GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, 0)
            GlTidy.secondTexture()
        }

        override fun release() { super.release(); gl.release(); masks.release() }
    }
}
