// A clip's crop on its own picture (iOS FrameCompositor.cropped + CropShapeMask), before it is placed on the canvas:
// what the crop leaves out becomes see-through (the background shows there). Rectangle with rounded corners and a
// soft edge that grows inwards, or an ellipse with its soft band, either one inverted; the mirror flips the picture
// as it is placed. A drawn curve is filled into a mask texture once (CropCurve, up to 1024 px) and blurred for its soft edge.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.steps
import cz.krechler.bombocut.model.shake
import cz.krechler.bombocut.model.first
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

/** `at`: the crop at a frame's timeline time (microseconds), a fixed one or the keyframes'. `ghost`: how bright what is
 *  left out stays (the Crop panel keeps the whole picture faintly visible, iOS cropEditing); 0 = see-through. */
class CropMask(private val ghost: Float = 0f, private val at: (Long) -> CropRect) : GlEffect {
    constructor(c: CropRect) : this(0f, { c })

    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, ghost, at)

    companion object {
        /** The effect for a clip's crop, null when it keeps the whole picture unmirrored. */
        fun effect(c: CropRect?): CropMask? {
            if (c == null || c.isEmpty) return null
            return CropMask(c)
        }

        /** A clip's crop, its keyframes followed; `start`: where the clip starts on the timeline. */
        fun clip(c: cz.krechler.bombocut.model.Clip, start: Double, ghost: Float = 0f): CropMask? {
            if (!c.cropMoves) return c.crop?.takeIf { !it.isEmpty }?.let { r -> CropMask(ghost) { r } }
            val rt = c.retime; val length = c.duration; val held = c.fxs.steps
            return CropMask(ghost) { us ->
                val local = (us / 1_000_000.0 - start).coerceIn(0.0, length).let { held?.held(it) ?: it }
                c.cropAt(rt.source(local)) ?: CropRect()
            }
        }

        /** A Stack's crop on its clips' picture, in Stack time. */
        fun stack(s: cz.krechler.bombocut.model.ClipStack, stackStart: Double, ghost: Float = 0f): CropMask? {
            if (!s.crops) return null
            return CropMask(ghost) { us -> s.cropAt(maxOf(0.0, us / 1_000_000.0 - stackStart)) ?: CropRect() }
        }

        /** A video layer's crop on its own picture. */
        fun layer(o: cz.krechler.bombocut.model.Overlay, ghost: Float = 0f): CropMask? {
            if (!o.cropMoves) return o.crop?.takeIf { !it.isEmpty }?.let { r -> CropMask(ghost) { r } }
            return CropMask(ghost) { us -> o.cropAt(us / 1_000_000.0) ?: CropRect() }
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
            uniform sampler2D uMask;
            uniform float uGhost;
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
              } else if (uKind == 2) {
                keep = texture2D(uMask, p).r;   // the drawn curve, inverted and softened already
              } else {
                vec2 e = (p - uEll.xy) / max(uEll.zw, vec2(0.0001));
                float t = length(e);
                keep = 1.0 - smoothstep(1.0 - uBand, 1.0, t);
                if (uInvert > 0.5) keep = 1.0 - keep;
              }
              // editing: the part left out stays, faint
              gl_FragColor = uGhost > 0.0 ? vec4(col.rgb * mix(uGhost, 1.0, keep), col.a) : col * keep;
            }"""
    }

    private class Program(useHdr: Boolean, private val ghost: Float, private val at: (Long) -> CropRect) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        private var w = 1f; private var h = 1f
        private var shown: CropRect? = null
        private var changes = 0

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = inputWidth.toFloat(); h = inputHeight.toFloat()
            shown = null
            gl.setFloatUniform("uGhost", ghost)
            return Size(inputWidth, inputHeight)
        }

        private fun show(c: CropRect) {
            shown = c
            changes++
            val keepAll = c.keepsAll
            val curve = c.kind == CropKind.curve && !keepAll
            gl.setIntUniform("uKind", if (curve) 2 else if (c.kind == CropKind.ellipse && !keepAll) 1 else 0)
            if (curve) {
                if (maskTex >= 0) { GLES20.glDeleteTextures(1, intArrayOf(maskTex), 0); maskTex = -1 }
                // a curve that moves is drawn smaller, a new one for each frame
                val k = minOf(1.0, (if (changes > 2) 384.0 else 1024.0) / maxOf(w, h))
                maskW = maxOf(2, (w * k).toInt()); maskH = maxOf(2, (h * k).toInt())
                val m = cz.krechler.bombocut.model.CropCurve.mask(c.points, c.feather, c.invert, maskW, maskH, c.choppy)
                maskBytes = java.nio.ByteBuffer.allocateDirect(m.size).also { b -> for (v in m) b.put((v.coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte()); b.position(0) }
            }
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
        }

        private var maskW = 0; private var maskH = 0
        private var maskBytes: java.nio.ByteBuffer? = null
        private var maskTex = -1

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val c = at(presentationTimeUs)
            if (c != shown) show(c)
            maskBytes?.let { bytes ->
                if (maskTex < 0) {
                    val ids = IntArray(1); GLES20.glGenTextures(1, ids, 0); maskTex = ids[0]
                    GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTex)
                    for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_LINEAR)
                    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
                    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
                    GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
                    GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_LUMINANCE, maskW, maskH, 0, GLES20.GL_LUMINANCE, GLES20.GL_UNSIGNED_BYTE, bytes)
                }
            }
            gl.use()
            gl.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            // every sampler needs a texture (a rectangle or ellipse crop has no drawn mask: the picture stands in)
            gl.setSamplerTexIdUniform("uMask", if (maskTex >= 0) maskTex else inputTexId, 1)
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
        }

        override fun release() { super.release(); if (maskTex >= 0) GLES20.glDeleteTextures(1, intArrayOf(maskTex), 0); gl.delete() }
    }
}
