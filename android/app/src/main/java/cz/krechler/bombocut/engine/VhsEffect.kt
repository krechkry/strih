// EFF-03 VHS Overlay (iOS FXRenderer.vhs, Core Image passes) as one GL pass on the clip's finished picture plus the
// VCR's screen text: little detail sideways, colors bleeding (red to the right, blue a little left), a wobble and a
// few torn lines, the tracking band near the bottom, tape static, about 240 scanlines; PLAY / REC top left and the
// date bottom right. The random choices come from the same per-frame hash as iOS (30 a second, preview = export).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import android.graphics.Typeface
import android.opengl.GLES20
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import androidx.media3.effect.OverlayEffect
import com.google.common.collect.ImmutableList
import cz.krechler.bombocut.model.VHSFX
import cz.krechler.bombocut.model.VHSText
import kotlin.math.cos
import kotlin.math.sin

object Vhs {
    /** A number in 0..1 for this frame and slot (iOS FXRenderer.rand, same 64-bit wrapping hash). */
    fun rand(frame: Int, slot: Int): Double {
        var h = ((frame.toLong() * 73_856_093) xor (slot.toLong() * 19_349_663)).toULong()
        h = h xor (h shr 33); h *= 0xff51afd7ed558ccdUL
        h = h xor (h shr 33); h *= 0xc4ceb9fe1a85ec53UL
        h = h xor (h shr 33)
        return (h % 1_000_000UL).toDouble() / 1_000_000
    }

    /** The effects for a clip whose local time 0 is at timeline second `start`. */
    /** `keepAlpha`: on a layer, its see-through parts stay see-through. */
    fun effects(v: VHSFX, start: Double, w: Int, h: Int, keepAlpha: Boolean = false): List<androidx.media3.common.Effect> =
        listOf(Picture(v, start, keepAlpha), OverlayEffect(ImmutableList.of<androidx.media3.effect.TextureOverlay>(Osd(v, start, w, h))))

    /** The tape picture alone, without the screen text (an adjustment layer's VHS, iOS 1.5 24). */
    fun picture(v: VHSFX, start: Double): GlEffect = Picture(v, start, false)

    private class Picture(val v: VHSFX, val start: Double, val keepAlpha: Boolean) : GlEffect {
        override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, v, start, keepAlpha)
    }

    private class Program(useHdr: Boolean, val v: VHSFX, val start: Double, val keepAlpha: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private var w = 1f; private var h = 1f
        private val gl = GlProgram(VERTEX, FRAGMENT).apply {
            setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }
        override fun configure(inputWidth: Int, inputHeight: Int): Size { w = inputWidth.toFloat(); h = inputHeight.toFloat(); return Size(inputWidth, inputHeight) }
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val t = maxOf(0.0, presentationTimeUs / 1e6 - start)
            val frame = (t * 30).toInt()
            val k = v.intensity.coerceIn(0.0, 1.0)
            val jit = v.jitter.coerceIn(0.0, 1.0) * k
            val tears = FloatArray(9)   // up to 3 tears: y, band, dx (fractions)
            val n = (rand(frame, 2) * 3.0 * jit + 0.35).toInt().coerceAtMost(3)
            for (i in 0 until n) {
                tears[i * 3] = rand(frame, 10 + i).toFloat()
                tears[i * 3 + 1] = (0.006 + 0.03 * rand(frame, 20 + i)).toFloat()
                tears[i * 3 + 2] = ((rand(frame, 30 + i) - 0.5) * 0.05 * jit).toFloat()
            }
            val a = if (v.tracking) v.trackingAmount.coerceIn(0.0, 1.0) * k else 0.0
            val drift = 0.5 + 0.5 * sin(t * 0.8) * cos(t * 0.31)
            val rows = FloatArray(5) { r -> ((rand(frame, 40 + r) - 0.3) * 0.06 * a).toFloat() }
            gl.use()
            gl.setSamplerTexIdUniform("uTex", inputTexId, 0)
            gl.setFloatsUniform("uSize", floatArrayOf(w, h))
            gl.setFloatUniform("uK", k.toFloat())
            gl.setFloatUniform("uKeep", if (keepAlpha) 1f else 0f)
            gl.setFloatUniform("uBleed", (v.bleed.coerceIn(0.0, 1.0) * k).toFloat())
            gl.setFloatUniform("uWobble", ((rand(frame, 1) - 0.5) * 0.004 * jit).toFloat())
            gl.setFloatsUniform("uTear0", floatArrayOf(tears[0], tears[1], tears[2]))
            gl.setFloatsUniform("uTear1", floatArrayOf(tears[3], tears[4], tears[5]))
            gl.setFloatsUniform("uTear2", floatArrayOf(tears[6], tears[7], tears[8]))
            gl.setFloatUniform("uTrack", a.toFloat())
            gl.setFloatUniform("uBandY", (0.01 + 0.14 * drift).toFloat())
            gl.setFloatsUniform("uRowsA", floatArrayOf(rows[0], rows[1], rows[2], rows[3]))
            gl.setFloatUniform("uRow4", rows[4])
            gl.setFloatUniform("uNoise", (v.noise.coerceIn(0.0, 1.0) * k).toFloat())
            gl.setFloatUniform("uScan", (v.scanlines.coerceIn(0.0, 1.0) * k).toFloat())
            gl.setFloatUniform("uSeed", (frame % 997).toFloat())
            gl.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
        }
        override fun release() { super.release(); gl.delete() }
    }

    /** PLAY / REC top left (REC's dot blinks), the date bottom right, white with a dark shadow. */
    private class Osd(val v: VHSFX, val start: Double, val w: Int, val h: Int) : BitmapOverlay() {
        private val frame = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        private var drawn: String? = null
        override fun getBitmap(presentationTimeUs: Long): Bitmap {
            val t = maxOf(0.0, presentationTimeUs / 1e6 - start)
            val label = label(v, t)
            val key = "$label|${v.date}"
            if (key == drawn) return frame
            drawn = key
            val c = Canvas(frame)
            c.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
            screenText(c, w, h, v, t)
            return frame
        }
    }

    private val date = java.text.SimpleDateFormat("MMM. d yyyy", java.util.Locale.US).format(java.util.Date()).uppercase()

    private fun label(v: VHSFX, t: Double): String? = when (v.text) {
        VHSText.off -> null
        VHSText.play -> "PLAY ▶"
        VHSText.rec -> if ((t * 2).toInt() % 2 == 0) "● REC" else "  REC"
    }

    /** The VCR's screen text on a w x h picture, `t` seconds in (a picture layer draws it too, LayerFX). */
    fun screenText(c: Canvas, w: Int, h: Int, v: VHSFX, t: Double) {
            val textH = h * 0.05f
            val p = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = Color.WHITE; textSize = textH; typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
                letterSpacing = 0.06f; setShadowLayer(textH * 0.06f, textH * 0.06f, textH * 0.06f, Color.argb(204, 0, 0, 0))
            }
            val padX = w * 0.07f; val padY = h * 0.07f
            label(v, t)?.let { c.drawText(it, padX, padY + textH, p) }
            if (v.date) c.drawText(date, w - padX - p.measureText(date), h - padY, p)
    }

    private const val VERTEX = """
        attribute vec4 aFramePosition;
        varying vec2 vUv;
        void main() { gl_Position = aFramePosition; vUv = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5); }"""

    private const val FRAGMENT = """
        precision highp float;
        uniform sampler2D uTex;
        uniform vec2 uSize;
        uniform float uK, uBleed, uWobble, uTrack, uBandY, uNoise, uScan, uSeed, uKeep;
        uniform vec3 uTear0, uTear1, uTear2;
        uniform vec4 uRowsA;
        uniform float uRow4;
        float tearShift(vec3 tr, float y) { return (tr.y > 0.0 && y >= tr.x && y < tr.x + tr.y) ? tr.z : 0.0; }
        varying vec2 vUv;
        float hash(vec2 p) { return fract(sin(dot(p, vec2(12.9898, 78.233)) + uSeed * 0.137) * 43758.5453); }
        vec3 soft(vec2 uv) {
          // little detail sideways: a few taps across
          float r = 0.0022 * uK;
          vec3 c = vec3(0.0);
          for (int i = -2; i <= 2; i++) c += texture2D(uTex, clamp(uv + vec2(float(i) * r * 0.5, 0.0), 0.0, 1.0)).rgb;
          return c / 5.0;
        }
        void main() {
          vec2 uv = vUv;
          float yTop = 1.0 - uv.y;                       // from the top, like iOS's rows from the bottom flipped
          uv.x += uWobble;
          // a few torn lines
          uv.x += tearShift(uTear0, uv.y) + tearShift(uTear1, uv.y) + tearShift(uTear2, uv.y);
          // the tracking band near the bottom (its rows torn sideways)
          float bandH = 0.035 + 0.07 * uTrack;
          bool inBand = uTrack > 0.001 && uv.y >= uBandY && uv.y < uBandY + bandH;
          if (inBand) {
            float r = floor((uv.y - uBandY) / bandH * 5.0);
            uv.x += r < 0.5 ? uRowsA.x : r < 1.5 ? uRowsA.y : r < 2.5 ? uRowsA.z : r < 3.5 ? uRowsA.w : uRow4;
          }
          vec3 c = soft(uv);
          // colors bleeding: red from the left (shifted right), blue from a little to the right
          float b = 0.007 * uBleed;
          if (b > 0.0) {
            float red = 0.0; float blue = 0.0;
            for (int i = 0; i < 4; i++) {
              red = max(red, texture2D(uTex, clamp(uv - vec2(b * (1.0 + float(i) * 0.5), 0.0), 0.0, 1.0)).r);
              blue = max(blue, texture2D(uTex, clamp(uv + vec2(b * 0.5 + b * float(i) * 0.3, 0.0), 0.0, 1.0)).b);
            }
            c.r = max(c.r, red * 0.95); c.b = max(c.b, blue * 0.9);
          }
          // tape static: gray noise all over, brighter streaks in the band
          if (uNoise > 0.001) {
            float g = 0.2 + 0.6 * hash(floor(vec2(uv.x * uSize.x / 2.5, uv.y * uSize.y) / max(1.0, uSize.y / 400.0)));
            vec3 over = mix(2.0 * c * g, 1.0 - 2.0 * (1.0 - c) * (1.0 - g), step(0.5, c));
            c = mix(c, over, min(1.0, uNoise * 0.6));
          }
          if (inBand) {
            float s = hash(floor(vec2(uv.x * 18.0, uv.y * uSize.y / max(1.0, uSize.y / 300.0))) + 7.0);
            float streak = clamp((s - (0.88 - 0.1 * uTrack)) / max(0.12 + 0.1 * uTrack, 0.002), 0.0, 1.0) * 0.9 * uTrack;
            c = 1.0 - (1.0 - c) * (1.0 - vec3(streak));
          }
          // scanlines: about 240 dark lines across
          if (uScan > 0.001) {
            float pair = max(2.0, uSize.y / 240.0);
            float phase = mod(yTop * uSize.y, pair) / pair;
            float dark = 1.0 - 0.45 * uScan;
            c *= mix(dark, 1.0, smoothstep(0.3, 0.7, abs(phase * 2.0 - 1.0)));
          }
          float a = uKeep > 0.5 ? texture2D(uTex, vUv).a : 1.0;
          gl_FragColor = vec4(clamp(c, 0.0, 1.0) * a, a);
        }"""
}
