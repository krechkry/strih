// Small helpers for effects that work in several passes on textures of their own (iOS does these steps as a chain of
// Core Image filters): offscreen textures, a shrink that averages, the iPhone's Lanczos shrink, a Gaussian blur,
// and a subject mask as a texture. The caller's framebuffer is put back after the passes (ChromaKeyEffect's pattern).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.opengl.GLES20
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import cz.krechler.bombocut.model.MaskMath
import cz.krechler.bombocut.model.SubjectMask

class GlPasses(private val useHdr: Boolean) {
    class Target(val tex: Int, val fbo: Int, val w: Int, val h: Int)

    private val targets = HashMap<String, Target>()
    private val programs = HashMap<String, GlProgram>()

    /** An offscreen texture of this size, kept under `name` (made again when the size changes). */
    fun target(name: String, w: Int, h: Int, hdr: Boolean = useHdr): Target {
        targets[name]?.let { if (it.w == w && it.h == h) return it; drop(it) }
        return make(w, h, hdr).also { targets[name] = it }
    }

    fun program(fragment: String): GlProgram = programs.getOrPut(fragment) {
        GlProgram(VERTEX, fragment).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
    }

    /** The framebuffer the caller drew into (to put it back). */
    fun bound(): Int { val out = IntArray(1); GLES20.glGetIntegerv(GLES20.GL_FRAMEBUFFER_BINDING, out, 0); return out[0] }

    fun focus(fbo: Int, w: Int, h: Int) = GlUtil.focusFramebufferUsingCurrentContext(fbo, w, h)

    /** Draws `fragment` into `to` (null: whatever is bound), `src` as uTex (null: it reads no picture), `setup` sets the rest. */
    fun pass(fragment: String, src: Int?, to: Target?, late: (GlProgram) -> Unit = {}, setup: (GlProgram) -> Unit = {}) {
        if (to != null) focus(to.fbo, to.w, to.h)
        val g = program(fragment)
        g.use()
        if (src != null) g.setSamplerTexIdUniform("uTex", src, 0)
        setup(g)
        g.bindAttributesAndUniforms()
        // uniform arrays after the program's own uniforms (it would put its first element back)
        late(g)
        GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
    }

    /** `src` (sw x sh) shrunk to w x h averaging what each new pixel covers: halved again and again, then the rest. */
    fun shrink(src: Int, sw: Int, sh: Int, w: Int, h: Int, name: String): Target {
        var cur = src; var cw = sw; var ch = sh; var step = 0
        while (cw >= w * 2 && ch >= h * 2 && cw > 2 && ch > 2) {
            val nw = maxOf(w, cw / 2); val nh = maxOf(h, ch / 2)
            val t = target("$name.half$step", nw, nh)
            val from = cur; val fw = cw; val fh = ch
            // exactly half: one sample between four pixels is their average
            if (nw * 2 == cw && nh * 2 == ch) pass(COPY, from, t) else pass(BOX, from, t) { it.setFloatsUniform("uFoot", floatArrayOf(1f / nw, 1f / nh)); it.setFloatsUniform("uSrc", floatArrayOf(fw.toFloat(), fh.toFloat())) }
            cur = t.tex; cw = nw; ch = nh; step++
            if (cw == w && ch == h) return t
        }
        val out = target(name, w, h)
        if (cw == w && ch == h) { pass(COPY, cur, out); return out }
        val from = cur; val fw = cw; val fh = ch
        pass(BOX, from, out) { it.setFloatsUniform("uFoot", floatArrayOf(1f / w, 1f / h)); it.setFloatsUniform("uSrc", floatArrayOf(fw.toFloat(), fh.toFloat())) }
        return out
    }

    /** `src` (sw x sh) shrunk to w x h like CILanczosScaleTransform (measured: Lanczos of 3): thin bright lines stay bright,
     *  edges keep a small overshoot. Four times and more is halved first. The result is a half float picture when the
     *  graphics chip can do it: the overshoot goes under black and over white. */
    fun lanczos(src: Int, sw: Int, sh: Int, w: Int, h: Int, name: String): Target {
        var cur = src; var cw = sw; var ch = sh; var step = 0
        while (cw > w * LANCZOS_MOST && ch > h * LANCZOS_MOST) {
            val t = target("$name.half$step", cw / 2, ch / 2)
            val from = cur; val fw = cw; val fh = ch
            pass(BOX, from, t) { it.setFloatsUniform("uFoot", floatArrayOf(1f / t.w, 1f / t.h)); it.setFloatsUniform("uSrc", floatArrayOf(fw.toFloat(), fh.toFloat())) }
            cur = t.tex; cw = t.w; ch = t.h; step++
        }
        if (deep == null) { val b = bound(); deep = useHdr || canBeDeep(); GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, b) }
        val across = target("$name.across", w, ch, deep!!)
        val out = target(name, w, h, deep!!)
        val fw = cw; val fh = ch
        pass(LANCZOS, cur, across) { it.setFloatsUniform("uDir", floatArrayOf(1f, 0f)); it.setFloatsUniform("uSize", floatArrayOf(fw.toFloat(), w.toFloat())) }
        pass(LANCZOS, across.tex, out) { it.setFloatsUniform("uDir", floatArrayOf(0f, 1f)); it.setFloatsUniform("uSize", floatArrayOf(fh.toFloat(), h.toFloat())) }
        return out
    }
    private var deep: Boolean? = null

    /** A Gaussian blur of `src` (w x h) with sigma in pixels, into `name` (a copy when sigma is tiny). */
    fun blur(src: Int, w: Int, h: Int, sigma: Float, name: String): Target {
        val tmp = target("$name.tmp", w, h)
        val out = target(name, w, h)
        pass(BLUR, src, tmp) { it.setFloatsUniform("uStep", floatArrayOf(1f / w, 0f)); it.setFloatUniform("uSigma", sigma) }
        pass(BLUR, tmp.tex, out) { it.setFloatsUniform("uStep", floatArrayOf(0f, 1f / h)); it.setFloatUniform("uSigma", sigma) }
        return out
    }

    fun release() {
        for (t in targets.values) drop(t)
        targets.clear()
        for (p in programs.values) p.delete()
        programs.clear()
    }

    companion object {
        /** A new offscreen texture, smooth, its edges held. */
        fun make(w: Int, h: Int, hdr: Boolean): Target {
            val tex = GlUtil.createTexture(maxOf(1, w), maxOf(1, h), hdr)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
            for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
            return Target(tex, GlUtil.createFboForTexture(tex), w, h)
        }

        /** This graphics chip can draw into half float textures (nearly all of them can). */
        fun canBeDeep(): Boolean = runCatching {
            val t = make(4, 4, true)
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, t.fbo)
            val ok = GLES20.glCheckFramebufferStatus(GLES20.GL_FRAMEBUFFER) == GLES20.GL_FRAMEBUFFER_COMPLETE
            GLES20.glBindFramebuffer(GLES20.GL_FRAMEBUFFER, 0)
            drop(t)
            while (GLES20.glGetError() != GLES20.GL_NO_ERROR) { /* taken care of */ }
            ok
        }.getOrDefault(false)

        fun drop(t: Target) { GlUtil.deleteFbo(t.fbo); GlUtil.deleteTexture(t.tex) }

        const val VERTEX = """
            attribute vec4 aFramePosition;
            varying vec2 vUv;
            void main() { gl_Position = aFramePosition; vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5); }"""

        const val COPY = """
            precision highp float;
            uniform sampler2D uTex;
            varying vec2 vUv;
            void main() { gl_FragColor = texture2D(uTex, vUv); }"""

        /** The average over the new pixel's footprint (4 x 4 bilinear taps, each the mean of up to 2 x 2). */
        const val BOX = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uFoot, uSrc;
            varying vec2 vUv;
            void main() {
              vec4 acc = vec4(0.0);
              for (int i = 0; i < 4; i++) for (int j = 0; j < 4; j++) {
                vec2 o = (vec2(float(i), float(j)) + 0.5) / 4.0 - 0.5;
                acc += texture2D(uTex, clamp(vUv + o * uFoot, 0.5 / uSrc, 1.0 - 0.5 / uSrc));
              }
              gl_FragColor = acc / 16.0;
            }"""

        /** The most one pass of LANCZOS shrinks (its loop reaches 3 new pixels to each side). */
        const val LANCZOS_MOST = 5

        /** One direction of a Lanczos shrink, edges held. uSize: pixels before and after. */
        const val LANCZOS = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uDir, uSize;
            varying vec2 vUv;
            void main() {
              float r = max(uSize.x / uSize.y, 1.0);
              float c = dot(vUv, uDir) * uSize.x;
              float first = floor(c - 3.0 * r) + 0.5;
              vec4 acc = vec4(0.0);
              float ws = 0.0;
              for (int i = 0; i < 32; i++) {
                float p = first + float(i);
                float d = abs(p - c) / r;
                if (d >= 3.0) continue;
                float x = 3.14159265 * d;
                float k = d < 0.0005 ? 1.0 : 3.0 * sin(x) * sin(x / 3.0) / (x * x);
                acc += texture2D(uTex, mix(vUv, vec2(clamp(p, 0.5, uSize.x - 0.5) / uSize.x), uDir)) * k;
                ws += k;
              }
              gl_FragColor = acc / ws;
            }"""

        /** One direction of a Gaussian (17 taps over 3 sigma), edges held. */
        const val BLUR = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uStep;
            uniform float uSigma;
            varying vec2 vUv;
            void main() {
              if (uSigma < 0.3) { gl_FragColor = texture2D(uTex, vUv); return; }
              vec4 acc = vec4(0.0);
              float ws = 0.0;
              for (int i = -8; i <= 8; i++) {
                float x = float(i) * uSigma * 3.0 / 8.0;
                float w = exp(-0.5 * x * x / (uSigma * uSigma));
                acc += texture2D(uTex, clamp(vUv + uStep * x, 0.0, 1.0)) * w;
                ws += w;
              }
              gl_FragColor = acc / ws;
            }"""
    }
}

/** A stored subject mask as a texture (row 0 at the top: sample it at 1 - v), refined like the Mask panel's. */
class MaskTexture {
    private var tex = -1
    private var shownAt = Double.NaN
    private var bytes: java.nio.ByteBuffer? = null

    fun at(track: MaskTrack, t: Double, m: SubjectMask = SubjectMask(feather = 0.15)): Int {
        if (tex < 0) {
            val ids = IntArray(1); GLES20.glGenTextures(1, ids, 0); tex = ids[0]
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
            for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_LINEAR)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
            GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
        }
        if (t != shownAt) {
            shownAt = t
            val w = track.w; val h = track.h
            val b = bytes?.takeIf { it.capacity() == w * h } ?: java.nio.ByteBuffer.allocateDirect(w * h).also { bytes = it }
            val mask = MaskMath.refine(track.at(t), w, h, m)
            b.position(0)
            for (v in mask) b.put((v.coerceIn(0f, 1f) * 255 + 0.5f).toInt().toByte())
            b.position(0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
            GLES20.glPixelStorei(GLES20.GL_UNPACK_ALIGNMENT, 1)
            GLES20.glTexImage2D(GLES20.GL_TEXTURE_2D, 0, GLES20.GL_LUMINANCE, w, h, 0, GLES20.GL_LUMINANCE, GLES20.GL_UNSIGNED_BYTE, b)
        }
        return tex
    }

    fun release() { if (tex >= 0) GLES20.glDeleteTextures(1, intArrayOf(tex), 0); tex = -1 }
}
