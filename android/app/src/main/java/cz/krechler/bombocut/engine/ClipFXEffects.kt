// The iOS 1.4 effects EFF-05..08 on Android (iOS FrameCompositor, FXRenderer, DadcamRenderer):
// - FrameHold: Stop Motion and Slow Shutter hold the clip's picture for 1 / fps (iOS holds the frame in the
//   composition; Android-obdoba: a GL pass keeps the first frame of each step and shows it until the next). Slow
//   Shutter averages the frames that come while its shutter is open (iOS: Apple's motion blur from the frames at the
//   start and end of the shutter plus 8 / 32 samples of the clip's own moves). The keyframes step too (ClipPlacement).
// - DropShadowEffect: a shadow from the placed picture's alpha (so it follows the crop), under the picture.
// - DadcamEffect: the camcorder look in one pass on the clip's finished picture (iOS: many Core Image steps at the
//   camcorder's own resolution; Android-obdoba with the same order and numbers where one pass allows).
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
import cz.krechler.bombocut.model.DadcamColor
import cz.krechler.bombocut.model.DadcamFX
import cz.krechler.bombocut.model.DadcamLook
import cz.krechler.bombocut.model.DropShadowFX
import cz.krechler.bombocut.model.FrameSteps

private const val VERTEX = """
    attribute vec4 aFramePosition;
    varying vec2 vUv;
    void main() { gl_Position = aFramePosition; vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5); }"""

/** What FrameHold does with a frame `local` seconds into the clip: how much of the stored picture to show (0: the new frame). */
object HoldMath {
    /** A frame of step `k` after `n` frames of that step already went in: the weight of what is stored. */
    fun mix(steps: FrameSteps, local: Double, sameStep: Boolean, n: Int): Double {
        if (!sameStep || n == 0) return 0.0
        val inOpen = local - steps.start(steps.index(local)) <= steps.open + 1e-6
        return if (steps.open > 0.0001 && inOpen) n / (n + 1.0) else 1.0
    }
}

class FrameHold(private val steps: FrameSteps, private val start: Double) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, steps, start)

    private class Program(useHdr: Boolean, val steps: FrameSteps, val start: Double) : BaseGlShaderProgram(useHdr, 1) {
        private var w = 0; private var h = 0
        private var store = -1
        private var lastStep = Int.MIN_VALUE
        private var n = 0
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            if (inputWidth != w || inputHeight != h) {
                w = inputWidth; h = inputHeight
                if (store >= 0) GLES20.glDeleteTextures(1, intArrayOf(store), 0)
                store = GlUtil.createTexture(w, h, false)
                lastStep = Int.MIN_VALUE; n = 0
            }
            return Size(inputWidth, inputHeight)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val local = presentationTimeUs / 1e6 - start
            val k = steps.index(local)
            val same = k == lastStep
            val mix = HoldMath.mix(steps, local, same, n)
            n = if (same) n + 1 else 1
            lastStep = k
            gl.use()
            gl.setSamplerTexIdUniform("uTex", inputTexId, 0)
            gl.setSamplerTexIdUniform("uPrev", store, 1)
            gl.setFloatUniform("uMix", mix.toFloat())
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
            // what was shown is kept for the rest of the step
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, store)
            GLES20.glCopyTexSubImage2D(GLES20.GL_TEXTURE_2D, 0, 0, 0, 0, 0, w, h)
        }

        override fun release() {
            super.release(); gl.delete()
            if (store >= 0) GLES20.glDeleteTextures(1, intArrayOf(store), 0)
        }
    }

    companion object {
        private const val FRAGMENT = """
            precision mediump float;
            uniform sampler2D uTex;
            uniform sampler2D uPrev;
            uniform float uMix;
            varying vec2 vUv;
            void main() { gl_FragColor = mix(texture2D(uTex, vUv), texture2D(uPrev, vUv), uMix); }"""
    }
}
