// The clip's subject mask on its own picture (iOS FrameCompositor: refine the mask, treat the background with
// SubjectMasker.background, blend the subject over it). The stored mask of the frame's source time is refined on the
// CPU (it is small) and handed to the shader as a texture; the background is blurred, drained and darkened there.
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
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.MaskMath
import cz.krechler.bombocut.model.SubjectMask

/**
 * `track`: the stored masks; `source`: source seconds at an output time (microseconds); `cutout`: the background
 * becomes see-through instead (layers: only the subject stays).
 */
class SubjectMaskEffect(private val track: MaskTrack, private val m: SubjectMask, private val source: (Long) -> Double,
                        private val cutout: Boolean = false, private val matte: Boolean = false) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, this)

    companion object {
        /** The effect for a clip with a mask that is ready (none while it is still being worked out). */
        fun effect(c: Clip, start: Double, out: MaskOut = MaskOut.none): SubjectMaskEffect? {
            val m = c.mask ?: return null
            val t = SubjectMasks.track(c) ?: return null
            val rt = c.retime
            return SubjectMaskEffect(t, m, { us -> rt.source((us / 1_000_000.0 - start).coerceIn(0.0, c.duration)) },
                                     cutout = out == MaskOut.cutout, matte = out == MaskOut.matte)
        }

        /** A Stack's mask on one of its clips: the clip's own picture found with the Stack's settings. */
        fun stack(c: Clip, st: cz.krechler.bombocut.model.ClipStack, start: Double): SubjectMaskEffect? {
            val m = st.mask ?: return null
            val t = SubjectMasks.track(c.maskSource(m)) ?: return null
            val rt = c.retime
            return SubjectMaskEffect(t, m, { us -> rt.source((us / 1_000_000.0 - start).coerceIn(0.0, c.duration)) })
        }

        /** A video layer's Cut-out: only the subject stays, the rest of the layer is see-through. */
        fun layer(o: cz.krechler.bombocut.model.Overlay): SubjectMaskEffect? {
            val m = o.mask ?: return null
            val t = SubjectMasks.track(o.maskSource) ?: return null
            return SubjectMaskEffect(t, m, { us -> o.sourceTime(us / 1_000_000.0) }, cutout = true)
        }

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
            uniform sampler2D uMask;
            uniform vec2 uSize;
            uniform float uBlur;
            uniform float uSat;
            uniform float uDim;
            uniform float uCut;
            uniform float uMatte;
            varying vec2 vUv;
            void main() {
              vec4 col = texture2D(uTexSampler, vUv);
              float keep = texture2D(uMask, vec2(vUv.x, 1.0 - vUv.y)).r;
              vec4 bg = col;
              if (uBlur > 0.5) {
                // a Gaussian of sigma uBlur pixels, sampled on a sunflower spiral (48 taps, weighted)
                vec4 acc = vec4(0.0);
                float wsum = 0.0;
                for (int i = 0; i < 48; i++) {
                  float fi = float(i) + 0.5;
                  float r = sqrt(fi / 48.0) * 2.5 * uBlur;
                  float a = fi * 2.39996;
                  vec2 o = vec2(cos(a), sin(a)) * r / uSize;
                  float wgt = exp(-0.5 * (r * r) / (uBlur * uBlur));
                  acc += texture2D(uTexSampler, clamp(vUv + o, 0.0, 1.0)) * wgt;
                  wsum += wgt;
                }
                bg = acc / wsum;
              }
              // black & white (iOS CIColorControls saturation)
              float l = dot(bg.rgb, vec3(0.2125, 0.7154, 0.0721));
              bg.rgb = mix(vec3(l), bg.rgb, uSat);
              // darken: brightness -0.6 d, contrast 1 - 0.3 d; almost all the way is black
              if (uDim > 0.001) {
                bg.rgb = clamp((bg.rgb - 0.6 * uDim - 0.5) * (1.0 - 0.3 * uDim) + 0.5, 0.0, 1.0);
                if (uDim > 0.95) bg.rgb = vec3(0.0);
              }
              // Cut-out: the layer's own picture, see-through where it isn't the subject (the compositor takes
              // premultiplied colors: a straight alpha alone left the background showing)
              if (uMatte > 0.5) { gl_FragColor = vec4(vec3(keep), 1.0); return; }
              gl_FragColor = uCut > 0.5 ? vec4(col.rgb * keep, col.a * keep) : mix(bg, col, keep);
            }"""
    }

    private class Program(useHdr: Boolean, private val e: SubjectMaskEffect) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        private var maskTex = -1
        private var shownAt = Double.NaN
        private val bytes = java.nio.ByteBuffer.allocateDirect(e.track.w * e.track.h)

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            val m = e.m
            val short = minOf(inputWidth, inputHeight).toDouble()
            gl.setFloatsUniform("uSize", floatArrayOf(inputWidth.toFloat(), inputHeight.toFloat()))
            gl.setFloatUniform("uBlur", (m.blur * short * 0.03).toFloat())
            gl.setFloatUniform("uSat", (1 - m.desaturate).toFloat())
            gl.setFloatUniform("uDim", m.dim.toFloat())
            gl.setFloatUniform("uCut", if (e.cutout) 1f else 0f)
            gl.setFloatUniform("uMatte", if (e.matte) 1f else 0f)
            return Size(inputWidth, inputHeight)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val t = e.source(presentationTimeUs)
            if (maskTex < 0) {
                val ids = IntArray(1); GLES20.glGenTextures(1, ids, 0); maskTex = ids[0]
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTex)
                for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_LINEAR)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            }
            if (t != shownAt) {
                shownAt = t
                val w = e.track.w; val h = e.track.h
                val mask = MaskMath.refine(e.track.at(t), w, h, e.m)
                bytes.position(0)
                for (v in mask) bytes.put((v.coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte())
                bytes.position(0)
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, maskTex)
                GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
                GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_LUMINANCE, w, h, 0, GLES20.GL_LUMINANCE, GLES20.GL_UNSIGNED_BYTE, bytes)
            }
            gl.use()
            gl.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            gl.setSamplerTexIdUniform("uMask", maskTex, 1)
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
        }

        override fun release() { super.release(); if (maskTex >= 0) GLES20.glDeleteTextures(1, intArrayOf(maskTex), 0); gl.delete() }
    }
}

/** A clip's mask as a file of its own (iOS MaskExporter.Mode): the subject only, or the matte (white on black). */
enum class MaskOut { none, cutout, matte }
