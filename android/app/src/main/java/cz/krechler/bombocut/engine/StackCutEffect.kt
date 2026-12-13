// A Stack's crop on one of its video layers (iOS FrameCompositor.stackLayer crops the Stack's picture with its layers
// drawn on it). A video layer plays as its own compositor input and is placed by the compositor, so its frame (the
// canvas size, the video fitted in it) is cut here, after it is fitted: each pixel is carried through the layer's
// placement at that moment to its spot on the canvas, where the Stack's crop (StackLayers.cutMask, carried through the
// Stack's placement) says how much of it stays.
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
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.StackLayers

/** `at(t)`: the Stack's crop and placement and the layer's own placement at timeline time t; null: nothing cut. */
class StackCutEffect(private val at: (Double) -> Cut?) : GlEffect {
    data class Cut(val crop: CropRect, val stack: ClipTransform, val layer: CompositionBuilder.RollPose)

    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, at)

    companion object {
        /**
         * Where the point (u, v) of the layer's frame (0..1 from the top-left) lands on the canvas, 0..1 from the
         * top-left: scaled about the middle, turned clockwise, moved (CompositionBuilder.Layout places it the same way).
         * The shader does the same sum.
         */
        fun toCanvas(u: Double, v: Double, p: CompositionBuilder.RollPose, w: Int, h: Int): Pair<Double, Double> {
            val x = (u - 0.5) * w * p.scale * (if (p.flipX) -1 else 1); val y = (v - 0.5) * h * p.scale * (if (p.flipY) -1 else 1)
            val c = kotlin.math.cos(p.rotation); val s = kotlin.math.sin(p.rotation)
            return (0.5 + p.dx + (c * x - s * y) / w) to (0.5 + p.dy + (s * x + c * y) / h)
        }

        /** How much of the layer's point (u, v) stays: the mask (canvas sized, `mw` x `mh`) at its canvas spot. */
        fun keep(u: Double, v: Double, cut: Cut, mask: FloatArray, mw: Int, mh: Int, w: Int, h: Int): Float {
            val (cx, cy) = toCanvas(u, v, cut.layer, w, h)
            val x = (cx * mw).toInt(); val y = (cy * mh).toInt()
            return if (x in 0 until mw && y in 0 until mh) mask[y * mw + x] else 0f
        }

        private const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vUv;
            void main() {
              gl_Position = aFramePosition;
              vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
            }"""
        // uPose = dx, dy, scale, rotation (clockwise); uSize in pixels; uOn 0: keep everything
        private const val FRAGMENT = """
            precision highp float;
            uniform sampler2D uTexSampler;
            uniform sampler2D uMask;
            uniform vec4 uPose;
            uniform vec2 uSize;
            uniform float uOn;
            uniform vec2 uFlip;
            varying vec2 vUv;
            void main() {
              vec4 col = texture2D(uTexSampler, vUv);
              if (uOn < 0.5) { gl_FragColor = col; return; }
              vec2 p = vec2(vUv.x, 1.0 - vUv.y);   // from the top-left
              vec2 q = (p - 0.5) * uSize * uPose.z * uFlip;
              float c = cos(uPose.w); float s = sin(uPose.w);
              vec2 at = vec2(0.5, 0.5) + uPose.xy + vec2(c * q.x - s * q.y, s * q.x + c * q.y) / uSize;
              float keep = (at.x < 0.0 || at.y < 0.0 || at.x > 1.0 || at.y > 1.0) ? 0.0 : texture2D(uMask, at).r;
              gl_FragColor = col * keep;
            }"""
    }

    private class Program(useHdr: Boolean, private val at: (Double) -> Cut?) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        private var w = 1; private var h = 1
        private var maskTex = -1
        private var maskKey: Pair<CropRect, ClipTransform>? = null

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = inputWidth; h = inputHeight
            gl.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
            return Size(inputWidth, inputHeight)
        }

        /** The crop as it sits on the canvas, a quarter of its size, made again only when the Stack moves. */
        private fun upload(c: CropRect, s: ClipTransform) {
            if (maskKey == c to s && maskTex >= 0) return
            maskKey = c to s
            val mw = maxOf(2, w / 4); val mh = maxOf(2, h / 4)
            val m = StackLayers.cutMask(c, s, mw, mh)
            val bytes = java.nio.ByteBuffer.allocateDirect(m.size).also { b -> for (v in m) b.put((v.coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte()); b.position(0) }
            if (maskTex < 0) {
                val ids = IntArray(1); GLES20.glGenTextures(1, ids, 0); maskTex = ids[0]
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTex)
                for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_LINEAR)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            }
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTex)
            GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_LUMINANCE, mw, mh, 0, GLES20.GL_LUMINANCE, GLES20.GL_UNSIGNED_BYTE, bytes)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val cut = at(presentationTimeUs / 1_000_000.0)
            val p0 = cut?.layer
            if (cut != null) upload(cut.crop, cut.stack)
            gl.use()
            gl.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            gl.setSamplerTexIdUniform("uMask", if (maskTex >= 0) maskTex else inputTexId, 1)
            gl.setFloatUniform("uOn", if (cut != null) 1f else 0f)
            gl.setFloatsUniform("uFlip", floatArrayOf(if (p0?.flipX == true) -1f else 1f, if (p0?.flipY == true) -1f else 1f))
            val p = cut?.layer
            gl.setFloatsUniform("uPose", if (p == null) floatArrayOf(0f, 0f, 1f, 0f) else floatArrayOf(p.dx.toFloat(), p.dy.toFloat(), p.scale.toFloat(), p.rotation.toFloat()))
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
        }

        override fun release() { super.release(); if (maskTex >= 0) GLES20.glDeleteTextures(1, intArrayOf(maskTex), 0); gl.delete() }
    }
}
