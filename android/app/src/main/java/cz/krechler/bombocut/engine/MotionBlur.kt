// Motion blur (iOS MotionBlurSheet + FrameCompositor: Apple's frame engine, or the average of the frames around it):
// smears whatever moves, like a slow camera shutter. Android-obdoba: one GL pass mixes each frame with what was shown
// just before (a trail that fades out), so only what changes from frame to frame gets smeared and a still shot stays
// sharp. The strength follows Amount. Only frames before are known while playing, so Forward and Both ways smear
// like Backward (where frames come out of order, a frame just after counts too). A jump in time (a seek, the next clip) starts the trail over.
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

class MotionBlur(private val amount: Double) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, amount)

    private class Program(useHdr: Boolean, val amount: Double) : BaseGlShaderProgram(useHdr, 1) {
        private var w = 0; private var h = 0
        private var history = -1
        private var lastUs = Long.MIN_VALUE
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            if (inputWidth != w || inputHeight != h) {
                w = inputWidth; h = inputHeight
                if (history >= 0) GLES20.glDeleteTextures(1, intArrayOf(history), 0)
                history = GlUtil.createTexture(w, h, false)
                lastUs = Long.MIN_VALUE
            }
            return Size(inputWidth, inputHeight)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            // the trail only carries on from a neighbouring frame (a jump starts it over). Some decoders hand frames
            // over in decoding order (the emulator does), so a neighbour may also be a frame or two later.
            val gap = presentationTimeUs - lastUs
            val carry = lastUs != Long.MIN_VALUE && kotlin.math.abs(gap) in 1..100_000
            lastUs = presentationTimeUs
            gl.use()
            gl.setSamplerTexIdUniform("uTex", inputTexId, 0)
            gl.setSamplerTexIdUniform("uPrev", history, 1)
            gl.setFloatUniform("uMix", if (carry) weight(amount).toFloat() else 0f)
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
            // what was just drawn becomes the trail for the next frame
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, history)
            GLES20.glCopyTexSubImage2D(GLES20.GL_TEXTURE_2D, 0, 0, 0, 0, 0, w, h)
        }

        override fun release() {
            super.release(); gl.delete()
            if (history >= 0) GLES20.glDeleteTextures(1, intArrayOf(history), 0)
        }
    }

    companion object {
        /** How much of the frame before stays (Amount 1: a little over half, a long but fading trail). */
        fun weight(amount: Double): Double = 0.62 * amount.coerceIn(0.0, 1.0)

        private const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vUv;
            void main() { gl_Position = aFramePosition; vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5); }"""
        private const val FRAGMENT = """
            precision mediump float;
            uniform sampler2D uTex;
            uniform sampler2D uPrev;
            uniform float uMix;
            varying vec2 vUv;
            void main() {
              vec4 c = texture2D(uTex, vUv);
              vec4 p = texture2D(uPrev, vUv);
              gl_FragColor = mix(c, p, uMix);
            }"""
    }
}
