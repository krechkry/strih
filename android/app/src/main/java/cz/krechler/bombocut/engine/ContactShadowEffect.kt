// iOS 1.5 07 Contact Shadow (FXRenderer.contactShadowOnly, ContactFloor) on the placed picture: its shape (the alpha:
// a cut-out, a crop, a sticker; else the rectangle) is flipped down at its lowest point (or laid back behind it),
// squashed to Length, leaned by Angle, black, fading and blurring more the farther it gets from the contact, under the
// picture. The floor and the top are found every frame from a small per-row read of the alpha (ContactFloor's rows).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.ContactShadowFX
import java.nio.ByteBuffer
import java.nio.ByteOrder

class ContactShadowEffect(private val s: ContactShadowFX) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, s)

    companion object {
        const val ROWS = 512
        /** iOS ContactFloor.threshold (102 of 255). */
        const val THRESHOLD = 102

        /** The floor and top (pixels, y up) from the rows' alpha (row 0 at the bottom), null when nothing shows. */
        fun span(rows: IntArray, height: Int): Pair<Double, Double>? {
            val lo = rows.indexOfFirst { it >= THRESHOLD }.takeIf { it >= 0 } ?: return null
            val hi = rows.indexOfLast { it >= THRESHOLD }
            val rowH = height.toDouble() / rows.size
            val floor = lo * rowH
            return floor to maxOf((hi + 1) * rowH, floor + 1)
        }

        /** The most alpha across each row (128 taps), one row of the picture per pixel of a 1 x ROWS strip. */
        private const val ROWMAX = """
            precision highp float;
            uniform sampler2D uTex;
            varying vec2 vUv;
            void main() {
              float m = 0.0;
              for (int i = 0; i < 128; i++) m = max(m, texture2D(uTex, vec2((float(i) + 0.5) / 128.0, vUv.y)).a);
              gl_FragColor = vec4(m);
            }"""

        private const val FINAL = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uSize;
            uniform vec4 uSpan;      // floor, top, tip, opacity
            uniform vec4 uShape;     // kx, ky, keep at the far end, blur radius (px)
            varying vec2 vUv;
            float shape(vec2 p) {
              float y = uSpan.x + (p.y - uSpan.x) / uShape.y;
              float x = p.x - uShape.x * (y - uSpan.x);
              if (y < uSpan.x || y > uSpan.y || x < 0.0 || x > uSize.x) return 0.0;
              return texture2D(uTex, vec2(x, y) / uSize).a;
            }
            void main() {
              vec2 p = vUv * uSize;
              vec4 c = texture2D(uTex, vUv);
              float t = clamp((p.y - uSpan.x) / (uSpan.z - uSpan.x), 0.0, 1.0);
              float r = uShape.w * mix(0.17, 1.0, t);
              float a = 0.0;
              if (r < 0.6) a = shape(p);
              else {
                float ws = 0.0;
                for (int i = 0; i < 24; i++) {
                  float fi = float(i) + 0.5;
                  float rr = sqrt(fi / 24.0) * r;
                  float ang = fi * 2.39996;
                  float w = exp(-2.0 * rr * rr / (r * r));
                  a += shape(p + vec2(cos(ang), sin(ang)) * rr) * w;
                  ws += w;
                }
                a /= ws;
              }
              a *= uSpan.w * mix(1.0, uShape.z, t);
              gl_FragColor = vec4(c.rgb, c.a + a * (1.0 - c.a));
            }"""
    }

    private class Program(useHdr: Boolean, val s: ContactShadowFX) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private var w = 0; private var h = 0
        private val buf = ByteBuffer.allocateDirect(ROWS * 4).order(ByteOrder.nativeOrder())

        override fun configure(inputWidth: Int, inputHeight: Int): Size { w = inputWidth; h = inputHeight; return Size(w, h) }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val out = gl.bound()
            // 8 bits a channel, so the rows can be read back whatever the video is (HDR works in half floats)
            val strip = gl.target("cs.rows", 1, ROWS, hdr = false)
            gl.pass(ROWMAX, inputTexId, strip)
            buf.position(0)
            GLES20.glReadPixels(0, 0, 1, ROWS, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buf)
            val rows = IntArray(ROWS) { buf.get(it * 4 + 3).toInt() and 0xFF }
            gl.focus(out, w, h)
            val span = span(rows, h)
            val stretch = s.stretch
            val ky = if (s.behind) stretch else -stretch
            val kx = s.lean * stretch
            val floor = span?.first ?: 0.0; val top = span?.second ?: 0.0
            val height = top - floor
            val tip = floor + (if (s.behind) 1 else -1) * height * stretch
            val on = span != null && height > 1 && kotlin.math.abs(tip - floor) > 0.5 && s.opacity > 0.001
            gl.pass(FINAL, inputTexId, null) { g ->
                g.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
                g.setFloatsUniform("uSpan", floatArrayOf(floor.toFloat(), top.toFloat(), tip.toFloat(), if (on) s.opacity.coerceIn(0.0, 1.0).toFloat() else 0f))
                g.setFloatsUniform("uShape", floatArrayOf(kx.toFloat(), ky.toFloat(), (1 - s.fade.coerceIn(0.0, 1.0)).toFloat(),
                                                          minOf(150.0, s.radius(height, minOf(w, h).toDouble())).toFloat()))
            }
        }

        override fun release() { super.release(); gl.release() }
    }
}
