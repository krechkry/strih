// A clip's subject mask on its finished picture (iOS FrameCompositor.clipImage: the mask is found on the canvas
// picture, SubjectMasker.refine / background): each frame is shrunk to the model's size on the GPU, read back, the
// model (SubjectMasker) finds the subject, the mask goes back as a small texture, and one shader draws the subject
// over its background with the background blurred, darkened or drained of color; the edge grows or shrinks and
// softens (Softness, Shrink / grow), Invert swaps them. While the Mask panel is open the preview outlines the subject
// in lime (iOS SubjectMasker.outline). Not yet: overlays and captions "behind the subject" (they are drawn above
// the whole picture on Android), the Custom kind (painted picks), the cut-out export.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.SubjectMask
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID

object SubjectMaskEffect {
    /** The clip whose subject the preview outlines (the Mask panel is open for it); never set while exporting. */
    @Volatile var outlineClip: UUID? = null

    /** The effect for a clip with a mask (People or Main subject), or null. */
    fun effect(clipID: UUID, mask: SubjectMask?): GlEffect? {
        val m = mask ?: return null
        if (m.kind == SubjectMask.Kind.custom) return null
        return GlEffect { context, useHdr -> Program(context, useHdr, clipID, m) }
    }

    private const val VERTEX = """
attribute vec4 aFramePosition;
varying vec2 vTex;
void main() {
  gl_Position = aFramePosition;
  vTex = (aFramePosition.xy + 1.0) * 0.5;
}
"""

    /** Copies the frame into the small target (for reading it back). */
    private const val COPY = """
precision mediump float;
uniform sampler2D uTexSampler;
varying vec2 vTex;
void main() { gl_FragColor = texture2D(uTexSampler, vTex); }
"""

    private const val FRAGMENT = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTexSampler;
uniform sampler2D uMask;
// frame width, height in pixels; blur radius px; darken 0...1
uniform vec4 uFrame;
// black & white 0...1; grow -1...1; softness 0...1; invert (1)
uniform vec4 uLook;
// outline (1 = draw the subject's edge in lime)
uniform float uOutline;
varying vec2 vTex;

float subject(vec2 uv) {
  // the mask is stored top row first: its v runs down the picture
  float m = texture2D(uMask, vec2(uv.x, 1.0 - uv.y)).r;
  // grow moves the edge out (lower threshold), shrink in; softness widens the soft band
  float edge = 0.5 - 0.35 * uLook.y;
  float band = 0.04 + 0.45 * uLook.z;
  return smoothstep(edge - band, edge + band, m);
}

void main() {
  vec4 color = texture2D(uTexSampler, vTex);
  vec3 back = color.rgb;
  if (uFrame.z > 0.5) {
    // a soft blur: the middle and two rings of samples around it
    vec2 px = 1.0 / uFrame.xy;
    vec3 sum = color.rgb * 0.16;
    float w = 0.16;
    for (int k = 0; k < 8; k++) {
      float a = float(k) * 0.785398;
      vec2 d = vec2(cos(a), sin(a));
      sum += texture2D(uTexSampler, vTex + d * uFrame.z * 0.5 * px).rgb * 0.07;
      sum += texture2D(uTexSampler, vTex + (d * 0.92 + vec2(-d.y, d.x) * 0.38) * uFrame.z * px).rgb * 0.035;
      w += 0.105;
    }
    back = sum / w;
  }
  if (uLook.x > 0.001) {
    float l = dot(back, vec3(0.2126, 0.7152, 0.0722));
    back = mix(back, vec3(l), uLook.x);
  }
  if (uFrame.w > 0.001) {
    // iOS: brightness -0.6 x darken, contrast 1 - 0.3 x darken; black past 0.95
    back = (back - 0.5) * (1.0 - 0.3 * uFrame.w) + 0.5 - 0.6 * uFrame.w;
    back = clamp(back, 0.0, 1.0);
    if (uFrame.w > 0.95) back = vec3(0.0);
  }
  float s = subject(vTex);
  if (uLook.w > 0.5) s = 1.0 - s;
  vec3 rgb = mix(back, color.rgb, s);
  if (uOutline > 0.5) {
    // the subject's edge: where the mask changes within a couple of pixels
    vec2 px = 2.0 / uFrame.xy;
    float e = abs(subject(vTex + vec2(px.x, 0.0)) - subject(vTex - vec2(px.x, 0.0)))
            + abs(subject(vTex + vec2(0.0, px.y)) - subject(vTex - vec2(0.0, px.y)));
    rgb = mix(rgb, vec3(0.894, 1.0, 0.353), clamp(e * 1.5, 0.0, 1.0));
  }
  gl_FragColor = vec4(rgb, color.a);
}
"""

    private class Program(private val context: Context, useHdr: Boolean, private val clipID: UUID,
                          private val m: SubjectMask) : BaseGlShaderProgram(useHdr, 1) {
        private val program: GlProgram
        private val copy: GlProgram
        private val side = SubjectMasker.side(m.kind)
        private var w = 1
        private var h = 1
        private var smallTex = 0
        private var smallFbo = 0
        private var maskTex = 0
        private val readBack: ByteBuffer = ByteBuffer.allocateDirect(side * side * 4).order(ByteOrder.nativeOrder())
        private val topFirst: ByteBuffer = ByteBuffer.allocateDirect(side * side * 4).order(ByteOrder.nativeOrder())
        private val maskBytes: ByteBuffer = ByteBuffer.allocateDirect(side * side).order(ByteOrder.nativeOrder())

        init {
            try {
                program = GlProgram(VERTEX, FRAGMENT)
                copy = GlProgram(VERTEX, COPY)
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e)
            }
            val quad = GlUtil.getNormalizedCoordinateBounds()
            program.setBufferAttribute("aFramePosition", quad, GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
            copy.setBufferAttribute("aFramePosition", quad, GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = maxOf(1, inputWidth); h = maxOf(1, inputHeight)
            return Size(w, h)
        }

        private fun texture(width: Int, height: Int, format: Int): Int {
            val ids = IntArray(1)
            GLES20.glGenTextures(1, ids, 0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, ids[0])
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, format, width, height, 0, format, GLES20.GL_UNSIGNED_BYTE, null)
            return ids[0]
        }

        /** The frame shrunk to the model's size, read back top row first. */
        private fun small(inputTexId: Int): ByteBuffer {
            if (smallTex == 0) {
                smallTex = texture(side, side, GLES20.GL_RGBA)
                val f = IntArray(1)
                GLES20.glGenFramebuffers(1, f, 0)
                smallFbo = f[0]
                GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, smallFbo)
                GLES20.glFramebufferTexture2D(GLES20.GL_FRAMEBUFFER, GLES20.GL_COLOR_ATTACHMENT0, GLES20.GL_TEXTURE_2D, smallTex, 0)
            }
            // remember the output the base program bound, draw small, read, go back
            val prevFbo = IntArray(1); GLES20.glGetIntegerv(GLES20.GL_FRAMEBUFFER_BINDING, prevFbo, 0)
            val prevView = IntArray(4); GLES20.glGetIntegerv(GLES20.GL_VIEWPORT, prevView, 0)
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, smallFbo)
            GLES20.glViewport(0, 0, side, side)
            copy.use()
            copy.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            copy.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            readBack.rewind()
            GLES20.glReadPixels(0, 0, side, side, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, readBack)
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, prevFbo[0])
            GLES20.glViewport(prevView[0], prevView[1], prevView[2], prevView[3])
            // GL rows come bottom first: the model wants the top row first
            val row = side * 4
            for (y in 0 until side) {
                readBack.limit((side - 1 - y) * row + row).position((side - 1 - y) * row)
                topFirst.position(y * row)
                topFirst.put(readBack)
            }
            readBack.clear()
            topFirst.rewind()
            return topFirst
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            try {
                val rgba = small(inputTexId)
                val mask = try { SubjectMasker.mask(context, m.kind, rgba) } catch (e: Exception) {
                    android.util.Log.w("Bombocut", "subject mask failed", e); null
                }
                maskBytes.rewind()
                if (mask != null) for (v in mask) maskBytes.put((v * 255f + 0.5f).toInt().coerceIn(0, 255).toByte())
                else for (i in 0 until side * side) maskBytes.put(255.toByte())
                maskBytes.rewind()
                if (maskTex == 0) maskTex = texture(side, side, GLES20.GL_LUMINANCE)
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTex)
                GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
                GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_LUMINANCE, side, side, 0, GLES20.GL_LUMINANCE, GLES20.GL_UNSIGNED_BYTE, maskBytes)
                val short = minOf(w, h).toFloat()
                // iOS: blur sigma = blur x short side x 0.03
                val radius = (m.blur * short * 0.03 * 2).toFloat()
                program.use()
                program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
                program.setSamplerTexIdUniform("uMask", maskTex, 1)
                program.setFloatsUniform("uFrame", floatArrayOf(w.toFloat(), h.toFloat(), radius, m.dim.toFloat()))
                program.setFloatsUniform("uLook", floatArrayOf(m.desaturate.toFloat(), m.grow.toFloat(), m.feather.toFloat(),
                                                               if (m.invert) 1f else 0f))
                program.setFloatUniform("uOutline", if (outlineClip == clipID) 1f else 0f)
                program.bindAttributesAndUniforms()
                GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e, presentationTimeUs)
            }
        }

        override fun release() {
            super.release()
            try {
                program.delete(); copy.delete()
                if (smallFbo != 0) GLES20.glDeleteFramebuffers(1, intArrayOf(smallFbo), 0)
                val t = intArrayOf(smallTex, maskTex).filter { it != 0 }.toIntArray()
                if (t.isNotEmpty()) GLES20.glDeleteTextures(t.size, t, 0)
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e)
            }
        }
    }
}
