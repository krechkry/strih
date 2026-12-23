// EFF-03 VHS Overlay (iOS 1.5.2 VHSRenderer): the picture goes through the whole chain of a tape played on a VCR, worked
// out on a small picture the size of a tape's (about 480 lines), then scaled back up:
// 1. down to tape size
// 2. the tape: every line jitters sideways and the whole picture drifts and now and then jumps; soft detail with the
//    light halo of a VCR's sharpness circuit; color much softer than brightness and running right; blotchy color noise
//    and streaky gray noise; dropouts; the tracking band; the torn strip at the bottom; ragged black sides
// 3. the VCR's screen text (VhsFont, a pixel font drawn in code)
// 4. the TV: a little soft, red a hair to the right and blue to the left
// 5. back up to the frame's size, faint scanlines
// The two kernels are iOS's own in GLSL. Every random thing comes from the frame number (30 a second), so a frame looks
// the same in the preview and the export. `shapeOnly` (a layer's see-through edge, LayerLookEffect): only what moves and
// blurs the picture. `whole`: a whole frame (a clip, a Stack, an adjustment layer): dark sides and the torn bottom.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.opengl.GLES20
import android.opengl.GLUtils
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.VHSFX
import cz.krechler.bombocut.model.VHSText
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow
import kotlin.math.roundToInt
import kotlin.math.sin
import kotlin.math.sqrt

/** `clock`: the tape's date and time (ms) in the frame at an output time: when the footage was shot plus how far into it
 *  the frame is (RecordedDate); null: the moment the app started plus the effect's own time. */
class VhsEffect(private val v: VHSFX, private val start: Double, private val shapeOnly: Boolean = false,
                private val whole: Boolean = true, private val clock: ((Long) -> Long)? = null) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, this)

    private class Program(useHdr: Boolean, val e: VhsEffect) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private var w = 0; private var h = 0; private var tw = 8; private var th = 8
        private val text by lazy { Bitmap.createBitmap(tw, th, Bitmap.Config.ARGB_8888) }
        private var textTex = -1
        private var drawn: String? = null

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = inputWidth; h = inputHeight
            val (a, b) = Vhs.tapeSize(w, h); tw = a; th = b
            return Size(w, h)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val t = max(0.0, presentationTimeUs / 1e6 - e.start)
            val v = e.v
            val n = Vhs.numbers(v, t, tw, th, e.whole)
            val out = gl.bound()
            // 1. into the signal's curve, down to tape size
            val full = if (e.shapeOnly) inputTexId else gl.target("vhs.full", w, h).also { gl.pass(ENCODE, inputTexId, it) }.tex
            val signal = if (tw < w && th < h) gl.lanczos(full, w, h, tw, th, "vhs.low") else gl.shrink(full, w, h, tw, th, "vhs.low")
            // 2. the tape
            val tape = gl.target("vhs.tape", tw, th)
            gl.pass(TAPE, signal.tex, tape) { g ->
                g.setFloatsUniform("g", floatArrayOf(tw.toFloat(), th.toFloat(), n.seed, n.u))
                g.setFloatsUniform("bl", n.bl); g.setFloatsUniform("jt", n.jt); g.setFloatsUniform("tk", n.tk); g.setFloatsUniform("hs", n.hs)
                g.setFloatsUniform("tn", n.tn.copyOf().also { it[3] = if (e.shapeOnly) 1f else 0f })
            }
            var pic = tape
            if (!e.shapeOnly) {
                // 3. the VCR's screen text
                val lit = screenText(v, t, presentationTimeUs, n.u)
                if (lit) {
                    val with = gl.target("vhs.text", tw, th)
                    gl.pass(TEXT, pic.tex, with) { it.setSamplerTexIdUniform("uText", textTex, 1) }
                    GlTidy.secondTexture()
                    pic = with
                }
                // 4. the TV
                val tv = gl.target("vhs.tv", tw, th)
                gl.pass(TV, pic.tex, tv) { g ->
                    g.setFloatsUniform("g", floatArrayOf(tw.toFloat(), th.toFloat(), n.seed, n.u))
                    g.setFloatsUniform("d", n.tv)
                }
                pic = tv
            }
            // 5. back up, out of the signal's curve, faint scanlines (one dark line per tape line pair)
            gl.focus(out, w, h)
            val lines = v.scanlines.coerceIn(0.0, 1.0) * v.intensity.coerceIn(0.0, 1.0)
            gl.pass(UP, pic.tex, null) { g ->
                g.setFloatsUniform("uLow", floatArrayOf(tw.toFloat(), th.toFloat()))
                g.setFloatUniform("uDecode", if (e.shapeOnly) 0f else 1f)
                g.setFloatUniform("uHigh", h.toFloat())
                g.setFloatUniform("uPair", max(2.0, h.toDouble() / th * 2).toFloat())
                g.setFloatUniform("uLine", if (e.shapeOnly) 0f else (1 - Ink.light(1 - 0.3 * lines)).toFloat())
            }
        }

        /** The screen text for this frame in its texture (drawn again only when it changes); false: there is none. */
        private fun screenText(v: VHSFX, t: Double, us: Long, u: Float): Boolean {
            val parts = Vhs.osd(v, t, e.clock?.invoke(us), tw, th, u)
            if (parts.isEmpty()) return false
            val key = parts.joinToString("|")
            if (key != drawn) {
                drawn = key
                val c = Canvas(text)
                c.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
                for (p in parts) VhsFont.draw(c, p)
                if (textTex < 0) {
                    val ids = IntArray(1); GLES20.glGenTextures(1, ids, 0); textTex = ids[0]
                    GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, textTex)
                    for (pn in intArrayOf(GLES20.GL_TEXTURE_MIN_FILTER, GLES20.GL_TEXTURE_MAG_FILTER)) GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, pn, GLES20.GL_NEAREST)
                    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_S, GLES20.GL_CLAMP_TO_EDGE)
                    GLES20.glTexParameteri(GLES20.GL_TEXTURE_2D, GLES20.GL_TEXTURE_WRAP_T, GLES20.GL_CLAMP_TO_EDGE)
                }
                GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, textTex)
                GLUtils.texImage2D(GLES20.GL_TEXTURE_2D, 0, text, 0)
            }
            return true
        }

        override fun release() { super.release(); gl.release(); if (textTex >= 0) GLES20.glDeleteTextures(1, intArrayOf(textTex), 0) }
    }

    companion object {
        private const val ENCODE = """
            precision highp float;
            uniform sampler2D uTex;
            varying vec2 vUv;
            void main() {
              vec4 p = texture2D(uTex, vUv);
              vec3 c = clamp(p.rgb, 0.0, 1.0);
              gl_FragColor = vec4(mix(1.055 * pow(max(c, vec3(0.0031308)), vec3(1.0 / 2.4)) - 0.055, 12.92 * c, step(c, vec3(0.0031308))), 1.0);
            }"""

        private const val HASH = """
            float vh13(vec3 p3) { p3 = fract(p3 * 0.1031); p3 += dot(p3, p3.zyx + 31.32); return fract((p3.x + p3.y) * p3.z); }"""

        // g: tape size W, H, frame seed, one tape pixel
        // bl: brightness blur radius, color blur radius, color shift right, sharpness halo
        // jt: line jitter, whole picture sideways, whole picture up, noise
        // tk: tracking band bottom, height, strength; dropout chance
        // hs: bottom strip height, its shift; left and right edge where the black starts
        // tn: black lift, color saturation, color noise, shape only (1)
        private const val TAPE = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec4 g, bl, jt, tk, hs, tn;
            varying vec2 vUv;
            $HASH
            vec3 vtap(vec2 p) {
              vec3 c = texture2D(uTex, p / g.xy).rgb;
              float keep = smoothstep(hs.z - 0.75, hs.z + 0.75, p.x) * (1.0 - smoothstep(hs.w - 0.75, hs.w + 0.75, p.x));
              keep *= 1.0 - step(g.y + 0.5, p.y);
              return c * keep;
            }
            float vluma(vec3 c) { return dot(c, vec3(0.299, 0.587, 0.114)); }
            void main() {
              vec2 dc = vUv * g.xy;
              float u = g.w;
              float seed = g.z;
              float row = floor(dc.y);
              float r1 = vh13(vec3(row, seed, 1.7));
              float r2 = vh13(vec3(floor(row / 4.0), seed, 5.3));
              float dx = (r1 - 0.5) * jt.x + (r2 - 0.5) * jt.x * 0.9 + jt.y
                       + sin(row * 0.023 + seed * 0.37) * jt.x * 0.45;
              float bt = (dc.y - tk.x) / max(tk.y, 0.001);
              float band = (bt > 0.0 && bt < 1.0) ? sin(bt * 3.14159) * tk.z : 0.0;
              dx += band * (vh13(vec3(floor(row / 2.0), seed, 9.1)) - 0.3) * 16.0 * u;
              float hsT = hs.x > 0.0 ? clamp(1.0 - dc.y / hs.x, 0.0, 1.0) : 0.0;
              dx += hsT * hsT * hs.y * (0.75 + 0.5 * vh13(vec3(row, seed, 3.3)));
              vec2 p = vec2(dc.x - dx, dc.y + jt.z);

              float R = max(bl.x, 0.01);
              vec3 c0 = vtap(p);
              vec3 a1 = vtap(p + vec2(-R, 0.0));
              vec3 a2 = vtap(p + vec2(-0.5 * R, 0.0));
              vec3 a3 = vtap(p + vec2(0.5 * R, 0.0));
              vec3 a4 = vtap(p + vec2(R, 0.0));
              float Y = vluma(a1 + 4.0 * a2 + 6.0 * c0 + 4.0 * a3 + a4) / 16.0;
              Y = 0.7 * Y + 0.15 * (vluma(vtap(p + vec2(0.0, 1.0))) + vluma(vtap(p + vec2(0.0, -1.0))));

              vec3 cs = vec3(0.0);
              vec2 iq = vec2(0.0);
              for (int k = -3; k <= 3; k++) {
                float i = float(k);
                vec2 q = vec2(p.x - bl.z + i * bl.y / 3.0, p.y);
                vec3 m = 0.5 * (vtap(q) + vtap(q + vec2(0.0, 1.0)));
                float w = 4.0 - abs(i);
                cs += w * m;
                iq += w * vec2(dot(m, vec3(0.596, -0.274, -0.322)), dot(m, vec3(0.211, -0.523, 0.312)));
              }
              iq /= 16.0;
              if (tn.w > 0.5) {
                float sh = max(Y, vluma(cs / 16.0));
                gl_FragColor = vec4(sh, sh, sh, 1.0);
                return;
              }

              float far = 2.2 * R + u;
              float Yf = 0.5 * (vluma(vtap(p + vec2(-far, 0.0))) + vluma(vtap(p + vec2(far, 0.0))));
              Y += bl.w * (Y - Yf);

              float loud = 1.0 + 4.0 * band + 4.0 * hsT;
              float gx = floor(dc.x / max(1.6 * u, 1.0));
              Y += (vh13(vec3(gx, row, seed + 31.0)) - 0.5) * jt.w * 0.32 * loud;
              float cx = dc.x / (9.0 * u);
              float cf = fract(cx);
              float cc = floor(cx);
              float n1 = mix(vh13(vec3(cc, row, seed + 11.0)), vh13(vec3(cc + 1.0, row, seed + 11.0)), cf) - 0.5;
              float n2 = mix(vh13(vec3(cc, row, seed + 23.0)), vh13(vec3(cc + 1.0, row, seed + 23.0)), cf) - 0.5;
              iq += vec2(n1, n2) * tn.z * (1.0 + 3.0 * hsT + 2.0 * band);
              iq *= tn.y;

              float cw = 28.0 * u;
              float cell = floor(dc.x / cw);
              float chance = tk.w * (1.0 + 30.0 * band + 20.0 * hsT) + 0.5 * band + 0.3 * hsT * hsT;
              float drop = 0.0;
              if (vh13(vec3(cell, row, seed + 41.0)) < chance) {
                float st = vh13(vec3(cell, row, seed + 43.0)) * cw;
                float len = (0.12 + 0.9 * vh13(vec3(cell, row, seed + 47.0))) * cw * 1.5;
                float x0 = dc.x - cell * cw - st;
                if (x0 > 0.0 && x0 < len) { drop = pow(1.0 - x0 / len, 0.7); }
              }
              if (vh13(vec3(row, seed, 53.0)) < tk.w * 0.5) {
                float dash = vh13(vec3(floor(dc.x / (3.0 * u)), row, seed + 59.0));
                drop = max(drop, step(0.5, dash) * 0.75);
              }

              Y = Y * (1.0 - tn.x) + tn.x + band * 0.05;
              Y = mix(Y, 0.97, drop);
              iq *= 1.0 - 0.7 * drop;
              iq += vec2(0.012, 0.01) * tn.x * 20.0;
              Y = min(Y, 1.0 - tn.x * 0.6);
              vec3 rgb = vec3(Y + 0.956 * iq.x + 0.621 * iq.y, Y - 0.272 * iq.x - 0.647 * iq.y, Y - 1.106 * iq.x + 1.703 * iq.y);
              gl_FragColor = vec4(clamp(rgb, 0.0, 1.0), 1.0);
            }"""

        private const val TEXT = """
            precision highp float;
            uniform sampler2D uTex, uText;
            varying vec2 vUv;
            void main() {
              vec4 t = texture2D(uText, vec2(vUv.x, 1.0 - vUv.y));   // the bitmap's first row is the top, premultiplied
              gl_FragColor = vec4(t.rgb + texture2D(uTex, vUv).rgb * (1.0 - t.a), 1.0);
            }"""

        // d: soft, red / blue fringe, shake, frame seed
        private const val TV = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec4 g, d;
            varying vec2 vUv;
            $HASH
            vec3 at(vec2 p) { return texture2D(uTex, p / g.xy).rgb; }
            void main() {
              vec2 dc = vUv * g.xy;
              float row = floor(dc.y);
              float wob = (vh13(vec3(row, d.w, 71.0)) - 0.5) * d.z;
              vec2 p = vec2(dc.x - wob, dc.y);
              vec3 a = at(p + vec2(-d.x, 0.0));
              vec3 b = at(p);
              vec3 c = at(p + vec2(d.x, 0.0));
              vec3 soft = 0.25 * a + 0.5 * b + 0.25 * c;
              float r = at(p + vec2(-d.y, 0.0)).r;
              float bl = at(p + vec2(d.y * 0.6, 0.0)).b;
              gl_FragColor = vec4(0.45 * soft.r + 0.55 * r, soft.g, 0.6 * soft.b + 0.4 * bl, 1.0);
            }"""

        // back up smoothly (Catmull-Rom in nine taps; iOS: Lanczos)
        private const val UP = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uLow;
            uniform float uDecode, uHigh, uPair, uLine;
            varying vec2 vUv;
            vec3 at(vec2 p) { return texture2D(uTex, clamp(p / uLow, 0.0, 1.0)).rgb; }
            vec3 smooth9(vec2 uv) {
              vec2 p = uv * uLow;
              vec2 c = floor(p - 0.5) + 0.5;
              vec2 f = p - c;
              vec2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
              vec2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
              vec2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
              vec2 w3 = f * f * (-0.5 + 0.5 * f);
              vec2 w12 = w1 + w2;
              vec2 o12 = w2 / w12;
              vec2 p0 = c - 1.0, p3 = c + 2.0, p12 = c + o12;
              return at(vec2(p0.x, p0.y)) * w0.x * w0.y + at(vec2(p12.x, p0.y)) * w12.x * w0.y + at(vec2(p3.x, p0.y)) * w3.x * w0.y
                   + at(vec2(p0.x, p12.y)) * w0.x * w12.y + at(vec2(p12.x, p12.y)) * w12.x * w12.y + at(vec2(p3.x, p12.y)) * w3.x * w12.y
                   + at(vec2(p0.x, p3.y)) * w0.x * w3.y + at(vec2(p12.x, p3.y)) * w12.x * w3.y + at(vec2(p3.x, p3.y)) * w3.x * w3.y;
            }
            void main() {
              vec3 c = clamp(smooth9(vUv), 0.0, 1.0);
              if (uDecode > 0.5) c = mix(pow((c + 0.055) / 1.055, vec3(2.4)), c / 12.92, step(c, vec3(0.04045)));
              if (uLine > 0.001) {
                float phase = mod(vUv.y * uHigh, uPair) / uPair;
                c *= 1.0 - uLine * (1.0 - smoothstep(0.15, 0.35, abs(phase - 0.25)));
              }
              gl_FragColor = vec4(c, 1.0);
            }"""
    }
}

object Vhs {
    /** The tape picture has about as many pixels as a 640 by 480 one, whatever its shape. */
    const val tapePixels = 640.0 * 480

    fun tapeSize(w: Int, h: Int): Pair<Int, Int> {
        val s = min(1.0, sqrt(tapePixels / (w.toDouble() * h)))
        return max(8, (w * s).roundToInt()) to max(8, (h * s).roundToInt())
    }

    /** What the kernels get for one frame (iOS VHSRenderer.render). */
    class Numbers(val seed: Float, val u: Float, val bl: FloatArray, val jt: FloatArray, val tk: FloatArray, val hs: FloatArray,
                  val tn: FloatArray, val tv: FloatArray)

    fun numbers(v: VHSFX, t: Double, tw: Int, th: Int, whole: Boolean): Numbers {
        fun unit(x: Double) = x.coerceIn(0.0, 1.0)
        val k = unit(v.intensity)
        val frame = floor(t * 30).toInt()
        val seed = Math.floorMod(frame, 4096).toFloat()
        val u = sqrt(tw * th / tapePixels)
        val soft = unit(v.softness); val bleed = unit(v.bleed)
        val jit = unit(v.jitter) * k; val nz = unit(v.noise) * k; val drops = unit(v.dropouts) * k
        // the softness and the bleed go up quickly with the intensity (half way is a soft tape)
        val kk = sqrt(k)
        val dx = u * jit * ((sin(t * 1.3) * 0.7 + sin(t * 3.7) * 0.3) + (rand(frame, 1) - 0.5) * 0.9)
        val dy = if (whole && rand(frame, 2) < 0.025 * jit) (1 + 3 * rand(frame, 3)) * u else 0.0
        var bandY = -1000.0; var bandH = 1.0; var band = 0.0
        val a = unit(v.trackingAmount) * k
        if (v.tracking && a > 0.001) {
            bandH = th * (0.03 + 0.08 * a)
            // it drifts up and down slowly, sometimes higher up
            bandY = th * 0.02 + th * 0.2 * (0.5 + 0.5 * sin(t * 0.8) * cos(t * 0.31))
            band = a
        }
        fun f(vararg x: Double) = FloatArray(x.size) { x[it].toFloat() }
        return Numbers(seed, u.toFloat(),
            f(u * (0.6 + 4 * soft) * kk, u * (3 + 14 * bleed) * kk, u * (0.5 + 6 * bleed) * kk, (0.3 + 0.6 * soft) * kk),
            f(u * (0.4 + 3 * unit(v.jitter)) * k, dx, dy, nz),
            f(bandY, bandH, band, 0.012 * drops.pow(1.5)),
            f(if (whole && v.bottomNoise) th * 0.028 * min(1.0, k * 1.3) else 0.0, u * 14 * k,
              if (whole && v.edges) tw * 0.014 * k + u else -100_000.0, if (whole && v.edges) tw - tw * 0.012 * k - u else 100_000.0),
            f(0.045 * k, 1 + 0.08 * k, 0.15 * nz, 0.0),
            f(u * 1.1 * kk, u * (0.5 + 2 * bleed) * kk, u * 0.5 * jit, seed.toDouble()))
    }

    /** A number in 0..1 for this frame and slot (iOS VHSRenderer.rand, the same 64-bit wrapping hash). */
    fun rand(frame: Int, slot: Int): Double {
        var h = ((frame.toLong() * 73_856_093) xor (slot.toLong() * 19_349_663)).toULong()
        h = h xor (h shr 33); h *= 0xff51afd7ed558ccdUL
        h = h xor (h shr 33); h *= 0xc4ceb9fe1a85ec53UL
        h = h xor (h shr 33)
        return (h % 1_000_000UL).toDouble() / 1_000_000
    }

    // MARK: screen text

    /** The tape's clock when the footage has no date of its own: the moment the app started. */
    val sessionStart: Long = System.currentTimeMillis()

    /** "DEC 22.26", "3:48 PM", "15:48:47:26" (the last two digits: the frame) at `ms`. */
    fun stamps(ms: Long): Triple<String, String, String> {
        val d = Date(ms)
        fun say(p: String) = SimpleDateFormat(p, Locale.US).format(d)
        // some Java versions put a narrow space before AM / PM
        return Triple(say("MMM dd.yy").uppercase(Locale.US), say("h:mm a").uppercase(Locale.US).replace('\u202F', ' '),
                      say("HH:mm:ss") + String.format(Locale.US, ":%02d", floor(ms / 1000.0 * 30).toLong() % 30))
    }

    /** One text of the screen: `dot` pixels a font dot, its top left corner at x, y (y down). */
    data class Line(val text: String, val ink: VhsFont.Ink, val x: Int, val y: Int, val dot: Int, val box: Boolean = false)

    /** The screen text laid out like a real VCR's, in the tape picture's own pixels (iOS VHSRenderer.osd): top left the
     *  cassette and a green TBC (PLAY) or a red blinking dot and REC; top right SP and the clock under it; bottom right
     *  the date; a timecode in a black box at the bottom in the middle. */
    fun osd(v: VHSFX, t: Double, clock: Long?, tw: Int, th: Int, u: Float): List<Line> {
        val out = ArrayList<Line>()
        val dot = max(1, (3.4f * u).roundToInt())
        val line = 7 * dot
        val mx = (tw * 0.085).roundToInt(); val top = (th * 0.11).roundToInt()
        fun put(text: String, ink: VhsFont.Ink, x: Int, yTop: Double, right: Boolean = false, box: Boolean = false) {
            val px = if (right) x - VhsFont.size(text, dot, box).first else x
            out.add(Line(text, ink, px, yTop.roundToInt(), dot, box))
        }
        val row2 = top + line + 2 * dot
        when (v.text) {
            VHSText.off -> {}
            VHSText.play -> {
                put("\u0001", VhsFont.Ink.white, mx, top.toDouble())
                put("TBC", VhsFont.Ink.green, mx, row2.toDouble())
                put("SP \u25B6", VhsFont.Ink.white, tw - mx, top.toDouble(), right = true)
            }
            VHSText.rec -> {
                // the dot blinks once a second
                if ((max(0.0, t) * 2).toInt() % 2 == 0) put("\u25CF", VhsFont.Ink.red, mx, top.toDouble())
                put("REC", VhsFont.Ink.white, mx + 8 * dot, top.toDouble())
                put("SP", VhsFont.Ink.white, tw - mx, top.toDouble(), right = true)
            }
        }
        if (!v.time && !v.timecode && !v.date) return out
        val (date, time, code) = stamps(clock ?: (sessionStart + (max(0.0, t) * 1000).toLong()))
        if (v.time) put(time, VhsFont.Ink.white, tw - mx, (if (v.text == VHSText.off) top else row2).toDouble(), right = true)
        if (v.timecode) put(code, VhsFont.Ink.white, ((tw - VhsFont.size(code, dot, true).first) / 2.0).roundToInt(), th * 0.76, box = true)
        if (v.date) put(date, VhsFont.Ink.white, tw - mx, th * 0.86 - line, right = true)
        return out
    }
}

/** The VCR's screen text: a 5 by 7 pixel font drawn in code (like the character generator chip in a VCR), white with a
 *  thin dark rim, no soft shadow (iOS VHSFont). Our own drawing, no font file. */
object VhsFont {
    enum class Ink(val argb: Int) {
        white(Color.rgb(245, 245, 240)), green(Color.rgb(56, 219, 82)), red(Color.rgb(242, 36, 26))
    }

    /** Each letter: 7 rows top down, "#" lit. Width = the row's length. "\u0001" is the cassette. */
    val glyphs: Map<Char, Array<String>> = mapOf(
        '0' to arrayOf(".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."),
        '1' to arrayOf("..#..", ".##..", "..#..", "..#..", "..#..", "..#..", ".###."),
        '2' to arrayOf(".###.", "#...#", "....#", "...#.", "..#..", ".#...", "#####"),
        '3' to arrayOf("#####", "...#.", "..#..", "...#.", "....#", "#...#", ".###."),
        '4' to arrayOf("...#.", "..##.", ".#.#.", "#..#.", "#####", "...#.", "...#."),
        '5' to arrayOf("#####", "#....", "####.", "....#", "....#", "#...#", ".###."),
        '6' to arrayOf("..##.", ".#...", "#....", "####.", "#...#", "#...#", ".###."),
        '7' to arrayOf("#####", "....#", "...#.", "..#..", ".#...", ".#...", ".#..."),
        '8' to arrayOf(".###.", "#...#", "#...#", ".###.", "#...#", "#...#", ".###."),
        '9' to arrayOf(".###.", "#...#", "#...#", ".####", "....#", "...#.", ".##.."),
        'A' to arrayOf(".###.", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"),
        'B' to arrayOf("####.", "#...#", "#...#", "####.", "#...#", "#...#", "####."),
        'C' to arrayOf(".###.", "#...#", "#....", "#....", "#....", "#...#", ".###."),
        'D' to arrayOf("####.", "#...#", "#...#", "#...#", "#...#", "#...#", "####."),
        'E' to arrayOf("#####", "#....", "#....", "####.", "#....", "#....", "#####"),
        'F' to arrayOf("#####", "#....", "#....", "####.", "#....", "#....", "#...."),
        'G' to arrayOf(".###.", "#...#", "#....", "#.###", "#...#", "#...#", ".####"),
        'H' to arrayOf("#...#", "#...#", "#...#", "#####", "#...#", "#...#", "#...#"),
        'I' to arrayOf(".###.", "..#..", "..#..", "..#..", "..#..", "..#..", ".###."),
        'J' to arrayOf("..###", "...#.", "...#.", "...#.", "...#.", "#..#.", ".##.."),
        'K' to arrayOf("#...#", "#..#.", "#.#..", "##...", "#.#..", "#..#.", "#...#"),
        'L' to arrayOf("#....", "#....", "#....", "#....", "#....", "#....", "#####"),
        'M' to arrayOf("#...#", "##.##", "#.#.#", "#.#.#", "#...#", "#...#", "#...#"),
        'N' to arrayOf("#...#", "#...#", "##..#", "#.#.#", "#..##", "#...#", "#...#"),
        'O' to arrayOf(".###.", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."),
        'P' to arrayOf("####.", "#...#", "#...#", "####.", "#....", "#....", "#...."),
        'Q' to arrayOf(".###.", "#...#", "#...#", "#...#", "#.#.#", "#..#.", ".##.#"),
        'R' to arrayOf("####.", "#...#", "#...#", "####.", "#.#..", "#..#.", "#...#"),
        'S' to arrayOf(".####", "#....", "#....", ".###.", "....#", "....#", "####."),
        'T' to arrayOf("#####", "..#..", "..#..", "..#..", "..#..", "..#..", "..#.."),
        'U' to arrayOf("#...#", "#...#", "#...#", "#...#", "#...#", "#...#", ".###."),
        'V' to arrayOf("#...#", "#...#", "#...#", "#...#", "#...#", ".#.#.", "..#.."),
        'W' to arrayOf("#...#", "#...#", "#...#", "#.#.#", "#.#.#", "#.#.#", ".#.#."),
        'X' to arrayOf("#...#", "#...#", ".#.#.", "..#..", ".#.#.", "#...#", "#...#"),
        'Y' to arrayOf("#...#", "#...#", ".#.#.", "..#..", "..#..", "..#..", "..#.."),
        'Z' to arrayOf("#####", "....#", "...#.", "..#..", ".#...", "#....", "#####"),
        ':' to arrayOf("..", "..", "##", "..", "..", "##", ".."),
        '.' to arrayOf("..", "..", "..", "..", "..", "##", "##"),
        '-' to arrayOf("....", "....", "....", "####", "....", "....", "...."),
        '/' to arrayOf("....#", "....#", "...#.", "..#..", ".#...", "#....", "#...."),
        ' ' to arrayOf("...", "...", "...", "...", "...", "...", "..."),
        '\u25B6' to arrayOf("#...", "##..", "###.", "####", "###.", "##..", "#..."),
        '\u25CF' to arrayOf(".....", ".###.", "#####", "#####", "#####", ".###.", "....."),
        '\u0001' to arrayOf("###########", "###########", "##..###..##", "#.##.#.##.#", "##..###..##", "###########", "###########"),
    )

    private fun glyph(c: Char): Array<String> = glyphs[c] ?: glyphs.getValue(' ')

    /** The text's width and height in pixels: each letter, a dot apart, the rim (or the box) around it. */
    fun size(text: String, dot: Int, box: Boolean = false): Pair<Int, Int> {
        val cols = text.sumOf { glyph(it)[0].length } + max(0, text.length - 1)
        val pad = if (box) 2 * dot else dot
        return cols * dot + 2 * pad to 7 * dot + 2 * pad
    }

    /** The lit dots of `text` as rectangles (left, top, right, bottom) from its top left corner. */
    fun dots(text: String, dot: Int, box: Boolean = false): List<IntArray> {
        // the letters are a little bold sideways, like a VCR's character generator
        val bold = max(1, (dot * 0.34).roundToInt())
        val pad = if (box) 2 * dot else dot
        val out = ArrayList<IntArray>()
        var x = pad
        for (c in text) {
            val g = glyph(c)
            for ((r, row) in g.withIndex()) for ((i, ch) in row.withIndex()) if (ch == '#') {
                val l = x + i * dot; val t = pad + r * dot
                out.add(intArrayOf(l, t, l + dot + bold, t + dot))
            }
            x += (g[0].length + 1) * dot
        }
        return out
    }

    fun draw(c: Canvas, l: Vhs.Line) {
        val p = Paint().apply { isAntiAlias = false }
        val (w, h) = size(l.text, l.dot, l.box)
        if (l.box) {
            p.color = Color.argb(235, 5, 5, 8)
            c.drawRect(l.x.toFloat(), l.y.toFloat(), (l.x + w).toFloat(), (l.y + h).toFloat(), p)
        }
        val rim = max(1, (l.dot * 0.34).roundToInt())
        val dots = dots(l.text, l.dot, l.box)
        fun rects(grow: Int, color: Int, src: Boolean) {
            p.color = color
            // the rim's squares overlap: laid down as one shape, not darker where they meet
            p.xfermode = if (src) android.graphics.PorterDuffXfermode(PorterDuff.Mode.SRC) else null
            for (d in dots) c.drawRect((l.x + d[0] - grow).toFloat(), (l.y + d[1] - grow).toFloat(), (l.x + d[2] + grow).toFloat(), (l.y + d[3] + grow).toFloat(), p)
            p.xfermode = null
        }
        rects(rim, Color.argb(217, 8, 8, 13), src = !l.box)
        rects(0, l.ink.argb, src = false)
    }
}
