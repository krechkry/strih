// The project's background color (iOS project.background) in the empty space around a clip that doesn't fill
// the canvas: Media3 leaves that space transparent after Presentation, this effect lays the color under it.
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

/** `whole`: only the color (a disabled clip). */
class BackgroundFill(private val rgb: List<Double>, private val whole: Boolean = false) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, rgb, whole)

    private class Program(useHdr: Boolean, rgb: List<Double>, whole: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
            setFloatsUniform("uBg", floatArrayOf(rgb[0].toFloat(), rgb[1].toFloat(), rgb[2].toFloat()))
            setFloatUniform("uWhole", if (whole) 1f else 0f)
        }

        override fun configure(inputWidth: Int, inputHeight: Int) = Size(inputWidth, inputHeight)

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            gl.use()
            gl.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        }

        override fun release() { super.release(); gl.delete() }
    }

    companion object {
        private const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vTexSamplingCoord;
            void main() {
              gl_Position = aFramePosition;
              vTexSamplingCoord = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
            }"""
        private const val FRAGMENT = """
            precision mediump float;
            uniform sampler2D uTexSampler;
            uniform vec3 uBg;
            uniform float uWhole;
            varying vec2 vTexSamplingCoord;
            void main() {
              vec4 c = texture2D(uTexSampler, vTexSamplingCoord) * (1.0 - uWhole);
              // the clip's colors come premultiplied (key, crop, cut-out): over the background as they are
              gl_FragColor = vec4(c.rgb + uBg * (1.0 - c.a), 1.0);
            }"""
    }
}
