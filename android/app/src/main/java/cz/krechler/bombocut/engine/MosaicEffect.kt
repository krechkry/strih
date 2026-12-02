// EFF-04 Mosaic Blur (iOS FXRenderer.mosaic, Core Image CIPixellate): the clip's picture in big squares, a block
// width of 0.6 % to 8 % of the picture, centered on the middle like CIPixellate.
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
import cz.krechler.bombocut.model.MosaicFX

class MosaicEffect(private val m: MosaicFX) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, m)

    companion object {
        /** Block width in pixels on a picture `width` wide (iOS: 0.006 + 0.074 x blockSize of the width). */
        fun block(width: Int, m: MosaicFX): Float = maxOf(2f, (width * (0.006 + 0.074 * m.blockSize.coerceIn(0.0, 1.0))).toFloat())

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
            uniform vec2 uSize;
            uniform float uBlock;
            varying vec2 vUv;
            void main() {
              vec2 px = vUv * uSize - uSize * 0.5;
              vec2 cell = (floor(px / uBlock) + 0.5) * uBlock + uSize * 0.5;
              gl_FragColor = texture2D(uTexSampler, clamp(cell / uSize, 0.0, 1.0));
            }"""
    }

    private class Program(useHdr: Boolean, private val m: MosaicFX) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            gl.setFloatsUniform("uSize", floatArrayOf(inputWidth.toFloat(), inputHeight.toFloat()))
            gl.setFloatUniform("uBlock", block(inputWidth, m))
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
