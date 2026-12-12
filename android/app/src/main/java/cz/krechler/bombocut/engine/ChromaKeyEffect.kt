// Ported from Bombocut/Engine/KeyRenderer.swift (iOS 1.4): a chroma key on a picture. The matte (1 keeps, 0 goes)
// and the color with the spill taken off come from `ChromaKey.key` (the same math, in the shader), then the matte is
// cleaned up (fill holes = grow then shrink, shrink / grow, feather) and the color is cut out with it. Runs on the
// untouched source picture, before Adjust and filters, so grading never changes the key. Preview and export alike.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.opengl.GLES20
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.ChromaKey
import java.util.UUID
import kotlin.math.abs
import kotlin.math.max

/** What the preview shows of the keys (iOS LookStore bypassKey / keyMatte). Never in the export. */
object KeyView {
    /** The eyedropper is picking: every key is off so the screen itself shows. */
    var bypass by mutableStateOf(false)
    /** The clip, Stack or layer whose matte is shown in black and white (Show matte). */
    var matte by mutableStateOf<UUID?>(null)
    /** The clip or Stack whose AutoZoom is being framed: shown without it (iOS LookStore.framingClip). */
    var framing by mutableStateOf<UUID?>(null)

    /** The clip, Stack or layer whose Crop panel is open: what its crop leaves out stays faintly visible (iOS cropEditClip). */
    var cropping by mutableStateOf<UUID?>(null)
    fun ghost(id: UUID, live: Boolean): Float = if (live && cropping == id) ghost else 0f
    const val ghost = 0.3f

    /** The key to draw for `id` in the preview (`live`) or the export. */
    fun key(k: ChromaKey?, live: Boolean): ChromaKey? = if (live && bypass) null else k
    fun showMatte(id: UUID, live: Boolean) = live && matte == id
}

class ChromaKeyEffect(private val k: ChromaKey, private val showMatte: Boolean = false) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, this)

    /** The shader's numbers for a key (kept apart so tests can check them against `ChromaKey.key`). */
    data class Params(val channel: Int, val keyColor: FloatArray, val own: Float, val threshold: Float, val fade: Float, val spill: Float)

    /** Pixel sizes of the cleanup on a picture whose short side is `short` (iOS KeyRenderer.cleaned). */
    data class Cleanup(val fill: Float, val edge: Float, val grow: Boolean, val feather: Float)

    companion object {
        fun effect(k: ChromaKey?, showMatte: Boolean = false): ChromaKeyEffect? = k?.let { ChromaKeyEffect(it, showMatte) }

        fun params(k: ChromaKey): Params {
            val ch = k.channel
            val c = listOf(k.color.r, k.color.g, k.color.b)
            val own = max(c[ch] - c.indices.filter { it != ch }.maxOf { c[it] }, 0.05)
            return Params(ch, floatArrayOf(c[0].toFloat(), c[1].toFloat(), c[2].toFloat()), own.toFloat(),
                          k.threshold.toFloat(), k.fade.toFloat(), if (k.spill <= 0.005) 0f else k.spill.toFloat())
        }

        fun cleanup(k: ChromaKey, short: Double): Cleanup = Cleanup(
            fill = if (k.fillHoles > 0.005) max(1.0, k.fillHoles * short * 0.012).toFloat() else 0f,
            edge = if (abs(k.edge) > 0.005) max(1.0, abs(k.edge) * short * 0.008).toFloat() else 0f,
            grow = k.edge > 0,
            feather = if (k.feather > 0.005) (k.feather * short * 0.01).toFloat() else 0f,
        )

        /** The same keyer as `ChromaKey.key`, written once and used by both shaders. */
        private const val KEYER = """
            uniform int uCh;
            uniform float uOwn;
            uniform float uThreshold;
            uniform float uFade;
            uniform float uSpill;
            float chan(vec3 v) { return uCh == 0 ? v.r : (uCh == 1 ? v.g : v.b); }
            float others(vec3 v) { return uCh == 0 ? max(v.g, v.b) : (uCh == 1 ? max(v.r, v.b) : max(v.r, v.g)); }
            float matteOf(vec3 v) { return clamp((uThreshold - (chan(v) - others(v)) / uOwn) / uFade, 0.0, 1.0); }
            vec3 despill(vec3 v) {
              if (uSpill <= 0.0) return v;
              float d = uSpill * max(0.0, chan(v) - others(v));
              if (uCh == 0) v.r -= d; else if (uCh == 1) v.g -= d; else v.b -= d;
              return v;
            }"""
        private const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vUv;
            void main() {
              gl_Position = aFramePosition;
              vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
            }"""
        /** Pass 1: the raw matte in red. */
        private const val MATTE = """
            precision highp float;
            uniform sampler2D uTexSampler;
            varying vec2 vUv;
            $KEYER
            void main() { gl_FragColor = vec4(vec3(matteOf(texture2D(uTexSampler, vUv).rgb)), 1.0); }"""
        /** Grow (max) or shrink (min) along one direction: two passes make a square. */
        private const val MORPH = """
            precision highp float;
            uniform sampler2D uTexSampler;
            uniform vec2 uStep;
            uniform float uRadius;
            uniform float uGrow;
            varying vec2 vUv;
            void main() {
              float m = texture2D(uTexSampler, vUv).r;
              float n = ceil(uRadius);
              float stride = max(1.0, n / 16.0);
              for (int i = 1; i <= 16; i++) {
                float d = min(float(i) * stride, uRadius);
                float a = texture2D(uTexSampler, clamp(vUv + uStep * d, 0.0, 1.0)).r;
                float b = texture2D(uTexSampler, clamp(vUv - uStep * d, 0.0, 1.0)).r;
                m = uGrow > 0.5 ? max(m, max(a, b)) : min(m, min(a, b));
              }
              gl_FragColor = vec4(vec3(m), 1.0);
            }"""
        /** Last pass: the despilled color cut out with the (feathered) matte, premultiplied, or the matte itself. */
        private const val FINAL = """
            precision highp float;
            uniform sampler2D uTexSampler;
            uniform sampler2D uMatte;
            uniform float uCleaned;
            uniform float uFeather;
            uniform vec2 uSize;
            uniform float uShow;
            varying vec2 vUv;
            $KEYER
            void main() {
              vec4 col = texture2D(uTexSampler, vUv);
              float m;
              if (uCleaned < 0.5 && uFeather < 0.5) m = matteOf(col.rgb);
              else if (uFeather < 0.5) m = texture2D(uMatte, vUv).r;
              else {
                // a Gaussian of sigma uFeather pixels on a sunflower spiral (32 taps)
                float acc = 0.0; float wsum = 0.0;
                for (int i = 0; i < 32; i++) {
                  float fi = float(i) + 0.5;
                  float r = sqrt(fi / 32.0) * 2.5 * uFeather;
                  float a = fi * 2.39996;
                  vec2 o = vec2(cos(a), sin(a)) * r / uSize;
                  float wgt = exp(-0.5 * (r * r) / (uFeather * uFeather));
                  vec2 p = clamp(vUv + o, 0.0, 1.0);
                  acc += (uCleaned > 0.5 ? texture2D(uMatte, p).r : matteOf(texture2D(uTexSampler, p).rgb)) * wgt;
                  wsum += wgt;
                }
                m = acc / wsum;
              }
              m *= col.a;
              if (uShow > 0.5) { gl_FragColor = vec4(vec3(m), 1.0); return; }
              vec3 c = clamp(despill(col.rgb), 0.0, 1.0);
              // the compositor and the crop take premultiplied colors
              gl_FragColor = vec4(c * m, m);
            }"""
    }

    private class Program(private val useHdr: Boolean, private val e: ChromaKeyEffect) : BaseGlShaderProgram(useHdr, 1) {
        private val p = params(e.k)
        private fun prog(frag: String) = GlProgram(VERTEX, frag).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        /** The keyer's uniforms (a shader that doesn't read one has it compiled away: GlProgram then has no slot for it). */
        private fun keyer(g: GlProgram) {
            runCatching { g.setIntUniform("uCh", p.channel) }
            runCatching { g.setFloatUniform("uOwn", p.own) }
            runCatching { g.setFloatUniform("uThreshold", p.threshold) }
            runCatching { g.setFloatUniform("uFade", p.fade) }
            runCatching { g.setFloatUniform("uSpill", p.spill) }
        }
        private val final = prog(FINAL).also { keyer(it) }
        private var matte: GlProgram? = null
        private var morph: GlProgram? = null
        private var clean = Cleanup(0f, 0f, false, 0f)
        private var w = 0; private var h = 0
        private val tex = IntArray(2) { -1 }
        private val fbo = IntArray(2) { -1 }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = inputWidth; h = inputHeight
            clean = cleanup(e.k, minOf(w, h).toDouble())
            if (clean.fill > 0 || clean.edge > 0) {
                if (matte == null) matte = prog(MATTE).also { keyer(it) }
                if (morph == null) morph = prog(MORPH)
                for (i in 0..1) {
                    if (tex[i] >= 0) { GlUtil.deleteFbo(fbo[i]); GlUtil.deleteTexture(tex[i]) }
                    tex[i] = GlUtil.createTexture(w, h, useHdr)
                    fbo[i] = GlUtil.createFboForTexture(tex[i])
                }
            }
            final.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
            final.setFloatUniform("uFeather", clean.feather)
            final.setFloatUniform("uShow", if (e.showMatte) 1f else 0f)
            return Size(w, h)
        }

        /** One pass from `src` into our texture `to`. */
        private fun pass(g: GlProgram, src: Int, to: Int, setup: (GlProgram) -> Unit = {}) {
            GlUtil.focusFramebufferUsingCurrentContext(fbo[to], w, h)
            g.use()
            g.setSamplerTexIdUniform("uTexSampler", src, 0)
            setup(g)
            g.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        }

        /** Grow or shrink the matte in texture `at` by `r` pixels (a square), back into `at`. */
        private fun morph(at: Int, r: Float, grow: Boolean) {
            val g = morph ?: return
            val other = 1 - at
            pass(g, tex[at], other) { it.setFloatsUniform("uStep", floatArrayOf(1f / w, 0f)); it.setFloatUniform("uRadius", r); it.setFloatUniform("uGrow", if (grow) 1f else 0f) }
            pass(g, tex[other], at) { it.setFloatsUniform("uStep", floatArrayOf(0f, 1f / h)); it.setFloatUniform("uRadius", r); it.setFloatUniform("uGrow", if (grow) 1f else 0f) }
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val cleaned = clean.fill > 0 || clean.edge > 0
            if (cleaned) {
                // the output's framebuffer is bound by the caller: put it back after our own passes
                val out = IntArray(1); GLES20.glGetIntegerv(GLES20.GL_FRAMEBUFFER_BINDING, out, 0)
                pass(matte!!, inputTexId, 0)
                if (clean.fill > 0) { morph(0, clean.fill, true); morph(0, clean.fill, false) }
                if (clean.edge > 0) morph(0, clean.edge, clean.grow)
                GlUtil.focusFramebufferUsingCurrentContext(out[0], w, h)
            }
            final.use()
            final.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
            final.setSamplerTexIdUniform("uMatte", if (cleaned) tex[0] else inputTexId, 1)
            final.setFloatUniform("uCleaned", if (cleaned) 1f else 0f)
            final.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlTidy.secondTexture()
        }

        override fun release() {
            super.release()
            for (i in 0..1) if (tex[i] >= 0) { GlUtil.deleteFbo(fbo[i]); GlUtil.deleteTexture(tex[i]) }
            final.delete(); matte?.delete(); morph?.delete()
        }
    }
}
