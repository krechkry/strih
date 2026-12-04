// A clip's opacity (Adjust > Opacity, keyframed), its own way in / out from black (iOS FrameCompositor: anim
// opacity) and its Stack's: the premultiplied picture times the alpha at the frame's time, before the project's
// background goes under it (BackgroundFill), so a see-through clip shows the background like on the iPhone.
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
import cz.krechler.bombocut.model.ClipStack

class ClipAlpha(private val alpha: (Long) -> Float) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, alpha)

    companion object {
        /** The clip's alpha at timeline second `now` (its look's opacity and way in / out, then its Stack's). */
        fun at(c: Clip, start: Double, now: Double, stack: ClipStack?, stackStart: Double, stackLength: Double): Double {
            val local = (now - start).coerceIn(0.0, c.duration)
            var a = c.look(c.retime.source(local)).opacity
            if (!c.anim.isNone) a *= c.anim.pose(local, c.duration).opacity
            if (stack != null) {
                val sl = (now - stackStart).coerceIn(0.0, maxOf(stackLength, 0.0))
                a *= stack.look(sl).opacity
                if (!stack.anim.isNone) a *= stack.anim.pose(sl, maxOf(stackLength, 0.01)).opacity
            }
            return a.coerceIn(0.0, 1.0)
        }

        /** Null while the clip (and its Stack) always shows fully. */
        fun effect(c: Clip, start: Double, stack: ClipStack?, stackStart: Double, stackLength: Double): ClipAlpha? {
            val own = c.opacity < 0.999 || c.keyframes.any { it.look.opacity < 0.999 } || !c.anim.isNone
            val outer = stack != null && (stack.opacity < 0.999 || stack.keyframes.any { it.look.opacity < 0.999 } || !stack.anim.isNone)
            if (!own && !outer) return null
            return ClipAlpha { us -> at(c, start, us / 1_000_000.0, stack, stackStart, stackLength).toFloat() }
        }

        private const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vUv;
            void main() {
              gl_Position = aFramePosition;
              vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
            }"""
        private const val FRAGMENT = """
            precision mediump float;
            uniform sampler2D uTexSampler;
            uniform float uAlpha;
            varying vec2 vUv;
            void main() { gl_FragColor = texture2D(uTexSampler, vUv) * uAlpha; }"""
    }

    private class Program(useHdr: Boolean, private val alpha: (Long) -> Float) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        override fun configure(inputWidth: Int, inputHeight: Int) = Size(inputWidth, inputHeight)
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            gl.use()
            gl.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            gl.setFloatUniform("uAlpha", alpha(presentationTimeUs))
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        }
        override fun release() { super.release(); gl.delete() }
    }
}
