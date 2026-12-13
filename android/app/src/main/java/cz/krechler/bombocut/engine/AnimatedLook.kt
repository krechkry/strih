// Keyframed colors (iOS: a clip's or a Stack's look follows its keyframes, Adjust included): the same LUT as LookLut,
// worked out again whenever the look at the frame's time changes (17 steps a side, sampled trilinearly), so exposure,
// color and the rest move between keyframes like on the iPhone. A look that never changes keeps the static LookLut.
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
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.LookFilter

/** `look`: the clip's and its Stack's effects at a frame's presentation time (microseconds). */
class AnimatedLook(private val look: (Long) -> Pair<Effects, Effects?>, private val filter: LookFilter?,
                   private val outerFilter: LookFilter?) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, this)

    companion object {
        const val N = 17

        /** The keyframes change the look's colors (not only its placement). */
        fun colorsMove(keys: List<cz.krechler.bombocut.model.Keyframe>): Boolean =
            keys.size >= 2 && keys.map { it.look.effects }.distinct().size > 1

        /** The effect for a clip (in a Stack: with the Stack's look on top), null when its colors stay the same. */
        fun effect(c: Clip, start: Double, stack: ClipStack?, stackStart: Double): AnimatedLook? {
            val own = colorsMove(c.keyframes)
            val outer = stack != null && colorsMove(stack.keyframes)
            if (!own && !outer) return null
            val rt = c.retime
            val first = c.look(c.inPoint).effects
            val stackFirst = stack?.look(0.0)?.effects
            return AnimatedLook({ us ->
                val now = us / 1_000_000.0
                val e = if (own) c.look(rt.source((now - start).coerceIn(0.0, c.duration))).effects else first
                val o = if (outer) stack!!.look(maxOf(0.0, now - stackStart)).effects else stackFirst
                e to o
            }, c.filter, stack?.filter)
        }

        /**
         * A video layer of a Stack whose keyframes change its colors: the layer's own look, the Stack's look at the
         * frame's time on top (`stackStart`: where the Stack starts on the timeline). Null when the Stack's colors stay.
         */
        fun layer(o: cz.krechler.bombocut.model.Overlay, stack: ClipStack?, stackStart: Double): AnimatedLook? {
            if (stack == null || !colorsMove(stack.keyframes)) return null
            return AnimatedLook({ us -> o.effects to stack.look(maxOf(0.0, us / 1_000_000.0 - stackStart)).effects }, o.filter, stack.filter)
        }

        /** A cube as RGBA bytes, red changing fastest within a blue slice: (r + N b, g). */
        fun pack(cube: Array<Array<IntArray>>): ByteArray {
            val n = cube.size
            val out = ByteArray(n * n * n * 4)
            for (g in 0 until n) for (b in 0 until n) for (r in 0 until n) {
                val p = cube[r][g][b]
                val i = (g * n * n + b * n + r) * 4
                out[i] = (p shr 16 and 0xFF).toByte(); out[i + 1] = (p shr 8 and 0xFF).toByte(); out[i + 2] = (p and 0xFF).toByte(); out[i + 3] = 0xFF.toByte()
            }
            return out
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
            uniform sampler2D uLut;
            uniform float uN;
            varying vec2 vUv;
            vec3 slice(float b, vec3 c) {
              vec2 uv = vec2((b * uN + c.r * (uN - 1.0) + 0.5) / (uN * uN), (c.g * (uN - 1.0) + 0.5) / uN);
              return texture2D(uLut, uv).rgb;
            }
            void main() {
              vec4 src = texture2D(uTexSampler, vUv);
              // the LUT works on straight colors: premultiplied ones are divided out and back
              vec3 c = src.a > 0.0001 ? clamp(src.rgb / src.a, 0.0, 1.0) : vec3(0.0);
              float bz = c.b * (uN - 1.0);
              float b0 = floor(bz);
              float b1 = min(b0 + 1.0, uN - 1.0);
              vec3 o = mix(slice(b0, c), slice(b1, c), bz - b0);
              gl_FragColor = vec4(o * src.a, src.a);
            }"""
    }

    private class Program(useHdr: Boolean, private val e: AnimatedLook) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
            setFloatUniform("uN", N.toFloat())
        }
        private var tex = -1
        private var shown: Pair<Effects, Effects?>? = null
        private val buf = java.nio.ByteBuffer.allocateDirect(N * N * N * 4)

        override fun configure(inputWidth: Int, inputHeight: Int) = Size(inputWidth, inputHeight)

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            if (tex < 0) {
                val ids = IntArray(1); GLES20.glGenTextures(1, ids, 0); tex = ids[0]
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
                for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_LINEAR)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            }
            val now = e.look(presentationTimeUs)
            if (now != shown) {
                shown = now
                val f = e.filter?.takeIf { it.strength > 0.001 && LookLut.usable(it) }
                val of = e.outerFilter?.takeIf { it.strength > 0.001 && LookLut.usable(it) }
                val cube = LookLut.cube(now.first, N, f, now.second?.takeIf { it.hasColor || of != null } ?: of?.let { Effects() }, of)
                buf.position(0); buf.put(pack(cube)); buf.position(0)
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
                GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
                GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_RGBA, N * N, N, 0, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buf)
            }
            gl.use()
            gl.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            gl.setSamplerTexIdUniform("uLut", tex, 1)
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
        }

        override fun release() { super.release(); if (tex >= 0) GLES20.glDeleteTextures(1, intArrayOf(tex), 0); gl.delete() }
    }
}
