// Composite > blend mode of a text or picture layer (iOS Overlay.blend, Core Image blend filters over what is below):
// the layer is drawn alone (TextLayer with `only`) and mixed onto the picture by one GL pass with the same formulas
// (W3C compositing, which Core Image's blend modes follow). Android-obdoba of the order: layers with a blend mode
// sit over the clips and video layers, under the plain texts and captions. Video layers keep Normal for now.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.opengl.GLES20
import android.opengl.GLUtils
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project

class BlendLayer(private val project: Project, private val id: java.util.UUID, private val mode: BlendMode,
                 private val w: Int, private val h: Int, private val live: Boolean) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr)

    private inner class Program(useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private val layer = TextLayer(project, w, h, live, only = id)
        private var tex = -1
        private var uploaded = -1
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        override fun configure(inputWidth: Int, inputHeight: Int): Size = Size(inputWidth, inputHeight)
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val bmp = layer.getBitmap(presentationTimeUs)
            if (tex < 0) {
                val ids = IntArray(1)
                GLES20.glGenTextures(1, ids, 0)
                tex = ids[0]
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_LINEAR)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_MAG_FILTER, GLES20.GL_LINEAR)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
                GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            }
            if (uploaded != layer.version) {
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
                GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, bmp, 0)
                uploaded = layer.version
            }
            gl.use()
            gl.setSamplerTexIdUniform("uTex", inputTexId, 0)
            gl.setSamplerTexIdUniform("uLayer", tex, 1)
            gl.setIntUniform("uMode", mode.ordinal)
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
        }
        override fun release() {
            super.release(); gl.delete()
            if (tex >= 0) GLES20.glDeleteTextures(1, intArrayOf(tex), 0)
        }
    }

    companion object {
        /** One pass per text or picture layer with a blend mode (in the timeline's order). */
        fun effects(project: Project, w: Int, h: Int, live: Boolean): List<BlendLayer> =
            project.overlays.filter { !it.isOff && it.blend != BlendMode.normal && (it.kind is OverlayKind.Text || it.kind is OverlayKind.Image) }
                .map { BlendLayer(project, it.id, it.blend, w, h, live) }

        /** The blend formula on one channel (b: below, s: the layer), as the shader does it (tested on the JVM). */
        fun mix(mode: BlendMode, b: Double, s: Double): Double = when (mode) {
            BlendMode.normal -> s
            BlendMode.screen -> 1 - (1 - b) * (1 - s)
            BlendMode.multiply -> b * s
            BlendMode.overlay -> if (b < 0.5) 2 * b * s else 1 - 2 * (1 - b) * (1 - s)
            BlendMode.softLight -> if (s <= 0.5) b - (1 - 2 * s) * b * (1 - b)
                                   else b + (2 * s - 1) * ((if (b <= 0.25) ((16 * b - 12) * b + 4) * b else Math.sqrt(b)) - b)
            BlendMode.add -> minOf(1.0, b + s)
            BlendMode.lighten -> maxOf(b, s)
            BlendMode.darken -> minOf(b, s)
            BlendMode.difference -> kotlin.math.abs(b - s)
        }

        private const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vUv;
            void main() { gl_Position = aFramePosition; vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5); }"""

        // modes in BlendMode's order: normal, screen, multiply, overlay, softLight, add, lighten, darken, difference
        private const val FRAGMENT = """
            precision highp float;
            uniform sampler2D uTex;
            uniform sampler2D uLayer;
            uniform int uMode;
            varying vec2 vUv;
            vec3 soft(vec3 b, vec3 s) {
              vec3 d = mix(sqrt(b), ((16.0 * b - 12.0) * b + 4.0) * b, step(b, vec3(0.25)));
              return mix(b + (2.0 * s - 1.0) * (d - b), b - (1.0 - 2.0 * s) * b * (1.0 - b), step(s, vec3(0.5)));
            }
            void main() {
              vec4 base = texture2D(uTex, vUv);
              vec4 top = texture2D(uLayer, vec2(vUv.x, 1.0 - vUv.y));   // the bitmap's first row is the top
              if (top.a < 0.002) { gl_FragColor = base; return; }
              vec3 s = top.rgb / top.a;                                  // Android bitmaps are premultiplied
              vec3 b = base.rgb;
              vec3 c = s;
              if (uMode == 1) c = 1.0 - (1.0 - b) * (1.0 - s);
              else if (uMode == 2) c = b * s;
              else if (uMode == 3) c = mix(1.0 - 2.0 * (1.0 - b) * (1.0 - s), 2.0 * b * s, step(b, vec3(0.4999)));
              else if (uMode == 4) c = soft(b, s);
              else if (uMode == 5) c = min(vec3(1.0), b + s);
              else if (uMode == 6) c = max(b, s);
              else if (uMode == 7) c = min(b, s);
              else if (uMode == 8) c = abs(b - s);
              gl_FragColor = vec4(mix(b, c, top.a), base.a);
            }"""
    }
}
