// A clip's crop on its own picture (iOS FrameCompositor.cropped + CropShapeMask), before it is placed on the canvas:
// what the crop leaves out becomes see-through (the background shows there). Rectangle with rounded corners and a
// soft edge that grows inwards, or an ellipse with its soft band, either one inverted; the mirror flips the picture
// as it is placed. Drawn curves are not on Android yet.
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
import cz.krechler.bombocut.model.CropKind
import cz.krechler.bombocut.model.CropRect

class CropMask(private val c: CropRect) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, c)

    companion object {
        /** The effect for a clip's crop, null when it keeps the whole picture unmirrored (or is a drawn curve). */
        fun effect(c: CropRect?): CropMask? {
            if (c == null || c.isEmpty || c.kind == CropKind.curve) return null
            return CropMask(c)
        }

        private const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vUv;
            void main() {
              gl_Position = aFramePosition;
              vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
            }"""
        // uKind 0 = rect, 1 = ellipse; uRect = left, top, right, bottom edges (0..1 from the top-left);
        // uEll = cx, cy, rx, ry; uSize in pixels
        private const val FRAGMENT = """
            precision highp float;
            uniform sampler2D uTexSampler;
            uniform int uKind;
            uniform vec4 uRect;
            uniform vec4 uEll;
            uniform vec2 uSize;
            uniform float uRadius;
            uniform float uSoft;
            uniform float uBand;
            uniform float uInvert;
            uniform vec2 uFlip;
            varying vec2 vUv;
            void main() {
              // the mirror: this output pixel shows the picture's flipped point
              vec2 uv = vec2(uFlip.x < 0.0 ? 1.0 - vUv.x : vUv.x, uFlip.y < 0.0 ? 1.0 - vUv.y : vUv.y);
              vec4 col = texture2D(uTexSampler, uv);
              vec2 p = vec2(uv.x, 1.0 - uv.y);   // from the top-left, like the crop
              float keep;
              if (uKind == 0) {
                vec2 lo = uRect.xy * uSize;
                vec2 hi = (1.0 - uRect.zw) * uSize;
                vec2 c = (lo + hi) * 0.5;
                vec2 hb = max((hi - lo) * 0.5, vec2(0.5));
                float r = min(uRadius, min(hb.x, hb.y));
                vec2 q = abs(p * uSize - c) - (hb - r);
                float d = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;   // < 0 inside
                // the soft edge grows inwards: the outer line stays where the crop is
                keep = uSoft > 0.5 ? clamp(-d / uSoft, 0.0, 1.0) : (d <= 0.0 ? 1.0 : 0.0);
              } else {
                vec2 e = (p - uEll.xy) / max(uEll.zw, vec2(0.0001));
                float t = length(e);
                keep = 1.0 - smoothstep(1.0 - uBand, 1.0, t);
                if (uInvert > 0.5) keep = 1.0 - keep;
              }
              gl_FragColor = col * keep;
            }"""
    }

    private class Program(useHdr: Boolean, private val c: CropRect) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            val w = inputWidth.toFloat(); val h = inputHeight.toFloat()
            val keepAll = c.keepsAll
            gl.setIntUniform("uKind", if (c.kind == CropKind.ellipse && !keepAll) 1 else 0)
            gl.setFloatsUniform("uRect", if (keepAll) floatArrayOf(0f, 0f, 0f, 0f)
                                         else floatArrayOf(c.left.toFloat(), c.top.toFloat(), c.right.toFloat(), c.bottom.toFloat()))
            val e = c.ellipse(w.toDouble() / h)
            gl.setFloatsUniform("uEll", floatArrayOf(e.cx.toFloat(), e.cy.toFloat(), e.rx.toFloat(), e.ry.toFloat()))
            gl.setFloatsUniform("uSize", floatArrayOf(w, h))
            val keepW = maxOf(0.01, 1 - c.left - c.right) * w; val keepH = maxOf(0.01, 1 - c.top - c.bottom) * h
            gl.setFloatUniform("uRadius", if (keepAll) 0f else (c.radius * minOf(keepW, keepH) / 2).toFloat())
            // iOS: a Gaussian of sigma = softness x 4 % of the short side, after shrinking by 1.6 sigma
            gl.setFloatUniform("uSoft", if (keepAll) 0f else (c.softness * minOf(w, h) * 0.04 * 3.2).toFloat())
            gl.setFloatUniform("uBand", maxOf(0.006, minOf(c.feather, 1.0) * 0.7).toFloat())
            gl.setFloatUniform("uInvert", if (c.invert) 1f else 0f)
            gl.setFloatsUniform("uFlip", floatArrayOf(if (c.flipX) -1f else 1f, if (c.flipY) -1f else 1f))
            return Size(inputWidth, inputHeight)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            gl.use()
            gl.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        }

        override fun release() { super.release(); gl.delete() }
    }
}
