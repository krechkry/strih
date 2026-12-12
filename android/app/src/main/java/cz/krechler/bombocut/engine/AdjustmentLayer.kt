// An adjustment layer (iOS OverlayKind.adjustment in FrameCompositor): no picture of its own, it changes the picture
// under it while it plays, with its Adjust values and filter, faded by its opacity (keyframes) and in / out
// animation. One GL pass per layer over the clips and video layers, under the texts and pictures (Android obdoba:
// iOS also changes layers below it in the stack). The look is the same 33-point LUT a clip uses (LookLut).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.opengl.GLES20
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import java.nio.ByteBuffer
import java.nio.ByteOrder

object AdjustmentLayer {
    /** The adjustment layers that change anything, bottom first. */
    fun layers(p: Project): List<Overlay> = p.overlays.filter {
        it.kind is OverlayKind.Adjustment && !it.isOff && (it.effects.hasColor || it.filter?.let { f -> f.strength > 0.001 && LookLut.usable(f) } == true)
    }

    fun effects(p: Project): List<GlEffect> = layers(p).map { o ->
        val cube = LookLut.cube(o.effects, filter = o.filter?.takeIf { it.strength > 0.001 && LookLut.usable(it) })
        GlEffect { _, useHdr -> Program(useHdr, o, cube) }
    }

    /** How much of the look shows at timeline time t (0 outside the layer). */
    fun amount(o: Overlay, t: Double): Double {
        if (t < o.start - 1e-4 || t >= o.end) return 0.0
        val (_, opacity) = o.pose(t)
        return (opacity * o.anim.pose(t - o.start, o.duration).opacity).coerceIn(0.0, 1.0)
    }

    /** The cube laid out as a 2D texture: N slices of blue side by side, each N x N (red across, green down). */
    fun texture(cube: Array<Array<IntArray>>): ByteBuffer {
        val n = cube.size
        val buf = ByteBuffer.allocateDirect(n * n * n * 4).order(ByteOrder.nativeOrder())
        for (g in 0 until n) for (b in 0 until n) for (r in 0 until n) {
            val c = cube[r][g][b]
            buf.put((c shr 16 and 0xFF).toByte()); buf.put((c shr 8 and 0xFF).toByte()); buf.put((c and 0xFF).toByte()); buf.put(0xFF.toByte())
        }
        buf.position(0)
        return buf
    }

    private class Program(useHdr: Boolean, val o: Overlay, val cube: Array<Array<IntArray>>) : BaseGlShaderProgram(useHdr, 1) {
        private val n = cube.size
        private var tex = -1
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        override fun configure(inputWidth: Int, inputHeight: Int): Size = Size(inputWidth, inputHeight)

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            if (tex < 0) {
                val ids = IntArray(1)
                GLES20.glGenTextures(1, ids, 0)
                tex = ids[0]
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
                GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, n * n, n, 0, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, texture(cube))
            }
            gl.use()
            gl.setSamplerTexIdUniform("uTex", inputTexId, 0)
            gl.setSamplerTexIdUniform("uLut", tex, 1)
            gl.setFloatUniform("uN", n.toFloat())
            gl.setFloatUniform("uAmount", amount(o, presentationTimeUs / 1e6).toFloat())
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
        }

        override fun release() {
            super.release()
            if (tex >= 0) GLES20.glDeleteTextures(1, intArrayOf(tex), 0)
            gl.delete()
        }
    }

    private const val VERTEX = """
        attribute vec4 aFramePosition;
        varying vec2 vUv;
        void main() { gl_Position = aFramePosition; vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5); }"""

    private const val FRAGMENT = """
        precision highp float;
        uniform sampler2D uTex;
        uniform sampler2D uLut;
        uniform float uN;
        uniform float uAmount;
        varying vec2 vUv;
        vec3 slice(vec3 c, float b) {
            // red across and green down inside blue slice b, sampled at texel centers
            float x = (b * uN + c.r * (uN - 1.0) + 0.5) / (uN * uN);
            float y = (c.g * (uN - 1.0) + 0.5) / uN;
            return texture2D(uLut, vec2(x, y)).rgb;
        }
        void main() {
            vec4 src = texture2D(uTex, vUv);
            if (uAmount <= 0.001) { gl_FragColor = src; return; }
            vec3 c = clamp(src.rgb, 0.0, 1.0);
            float bz = c.b * (uN - 1.0);
            float b0 = floor(bz);
            float b1 = min(b0 + 1.0, uN - 1.0);
            vec3 look = mix(slice(c, b0), slice(c, b1), bz - b0);
            gl_FragColor = vec4(mix(src.rgb, look, uAmount), src.a);
        }"""
}
