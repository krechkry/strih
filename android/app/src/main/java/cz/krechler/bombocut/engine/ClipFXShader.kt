// Ported from Bombocut/Engine/FXRenderer.swift (iOS 1.4), EFF-03 VHS Overlay: the clip's finished picture (the whole
// canvas, after ClipPicture) as if played from a VHS tape, in one GL pass: soft sideways detail, colors bleeding to
// the right, a wobble and a few torn lines, the tracking band with its streaks, tape static, scanlines and the VCR's
// screen text (PLAY / REC, the date). The random parts come from the frame number (30 a second), so the same frame
// always looks the same (preview = export). Camera Shake and Mosaic are in ClipPicture.kt.
// Differences from iOS: Core Image's blurs are a few taps here, overlapping torn lines don't stack their shifts,
// the static is a hash per cell instead of CIRandomGenerator (same cell sizes, different grain).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Paint
import android.graphics.Typeface
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.VHSFX
import cz.krechler.bombocut.model.VHSText
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.sin

object ClipFXShader {
    /** The VHS look on a canvas-size picture; `ownStart`: composition time where the clip's own part starts. */
    fun vhs(v: VHSFX, ownStart: Double): GlEffect = Vhs(v, ownStart)

    class Vhs(val v: VHSFX, val ownStart: Double) : GlEffect {
        override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = VhsProgram(this, useHdr)
    }

    /** Mosaic Blur on a video layer's own picture (clips get it in ClipPicture). */
    fun mosaic(m: cz.krechler.bombocut.model.MosaicFX): GlEffect = Mosaic(m)

    class Mosaic(val m: cz.krechler.bombocut.model.MosaicFX) : GlEffect {
        override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = MosaicProgram(this, useHdr)
    }

    /** A number in 0..<1 for this frame and slot, the same every time (iOS FXRenderer.rand). */
    fun rand(frame: Int, slot: Int): Double {
        val v = (frame.toLong() * 73_856_093L) xor (slot.toLong() * 19_349_663L)
        var h = v.toULong()
        h = h xor (h shr 33)
        h *= 0xff51afd7ed558ccdUL
        h = h xor (h shr 33)
        h *= 0xc4ceb9fe1a85ec53UL
        h = h xor (h shr 33)
        return (h % 1_000_000UL).toDouble() / 1_000_000
    }

    internal const val VERTEX = """
attribute vec4 aFramePosition;
uniform vec2 uFrameSize;
varying vec2 vPx;
void main() {
  gl_Position = aFramePosition;
  // canvas pixels, y down
  vPx = vec2((aFramePosition.x + 1.0) * 0.5 * uFrameSize.x, (1.0 - aFramePosition.y) * 0.5 * uFrameSize.y);
}
"""

    private const val FRAGMENT = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTexSampler;
uniform sampler2D uOsd;
uniform vec2 uSize;
// soft (px), bleed (px), wobble (px), frame number
uniform vec4 uSmear;
// torn lines: bottom y (from the bottom, px), height, shift, on
uniform vec4 uTear0;
uniform vec4 uTear1;
uniform vec4 uTear2;
// tracking band: bottom y (from the bottom), height, amount (0: off), unused
uniform vec4 uBand;
// the band's 5 rows' shifts
uniform vec4 uRows;
uniform float uRow4;
// static amount, scanlines amount, OSD on, unused
uniform vec4 uLook;
varying vec2 vPx;

vec3 at(vec2 p) {
  vec2 uv = vec2(clamp(p.x / uSize.x, 0.0, 1.0), 1.0 - clamp(p.y / uSize.y, 0.0, 1.0));
  return texture2D(uTexSampler, uv).rgb;
}

// sideways smear over r px around p (5 taps)
vec3 smear(vec2 p, float r) {
  if (r < 0.4) return at(p);
  return (at(p - vec2(r, 0.0)) + at(p - vec2(0.5 * r, 0.0)) + at(p) + at(p + vec2(0.5 * r, 0.0)) + at(p + vec2(r, 0.0))) * 0.2;
}

float hash(vec2 c, float salt) {
  return fract(sin(dot(c, vec2(12.9898, 78.233)) + salt * 37.719) * 43758.5453);
}

// white horizontal streaks where the noise is above density (cells w/18 wide), new every frame
float streaks(vec2 up, float density, float salt) {
  float cellY = max(1.0, uSize.y / 300.0);
  vec2 cell = floor(vec2(up.x / (uSize.x / 18.0), up.y / cellY));
  float r = hash(cell, uSmear.w * 1.618 + salt);
  float gain = 1.0 / max(1.0 - density, 0.002);
  return clamp((r - density) * gain, 0.0, 1.0);
}

vec3 screen(vec3 a, float b) { return 1.0 - (1.0 - a) * (1.0 - b); }

void main() {
  vec2 p = vPx;
  float yUp = uSize.y - p.y;
  // the shifts: the wobble, torn lines, the tracking band's rows
  float dx = uSmear.z;
  if (uTear0.w > 0.5 && yUp >= uTear0.x && yUp < uTear0.x + uTear0.y) dx += uTear0.z;
  if (uTear1.w > 0.5 && yUp >= uTear1.x && yUp < uTear1.x + uTear1.y) dx += uTear1.z;
  if (uTear2.w > 0.5 && yUp >= uTear2.x && yUp < uTear2.x + uTear2.y) dx += uTear2.z;
  bool inBand = uBand.z > 0.001 && yUp >= uBand.x && yUp < uBand.x + uBand.y;
  if (inBand) {
    float row = floor((yUp - uBand.x) / (uBand.y / 5.0));
    dx += row < 0.5 ? uRows.x : row < 1.5 ? uRows.y : row < 2.5 ? uRows.z : row < 3.5 ? uRows.w : uRow4;
  }
  vec2 q = vec2(p.x - dx, p.y);
  // soft sideways detail; red pushed and smeared right, blue a little left
  float soft = uSmear.x;
  float bleed = uSmear.y;
  vec3 c = smear(q, soft);
  if (bleed > 0.4) {
    c.r = smear(q - vec2(bleed, 0.0), sqrt(soft * soft + 2.25 * bleed * bleed)).r;
    c.b = smear(q + vec2(0.5 * bleed, 0.0), sqrt(soft * soft + bleed * bleed)).b;
  }
  vec2 up = vec2(p.x, yUp);
  // the tracking band's static
  if (inBand) c = screen(c, streaks(up, 0.88 - 0.1 * uBand.z, 7.0) * 0.9 * uBand.z);
  // tape static: gray cells overlaid, plus a few bright streaks
  float nz = uLook.x;
  if (nz > 0.001) {
    float cell = max(1.0, uSize.y / 400.0);
    float g = 0.2 + 0.6 * hash(floor(vec2(up.x / (cell * 2.5), up.y / cell)), uSmear.w);
    vec3 over = vec3(
      c.r < 0.5 ? 2.0 * c.r * g : 1.0 - 2.0 * (1.0 - c.r) * (1.0 - g),
      c.g < 0.5 ? 2.0 * c.g * g : 1.0 - 2.0 * (1.0 - c.g) * (1.0 - g),
      c.b < 0.5 ? 2.0 * c.b * g : 1.0 - 2.0 * (1.0 - c.b) * (1.0 - g));
    c = mix(c, over, min(1.0, nz * 0.6));
    c = screen(c, streaks(up, 0.985 - 0.012 * nz, 3.0) * 0.55 * nz);
  }
  // scanlines: about 240 dark lines across the picture (never thinner than 2 pixels a pair)
  float sl = uLook.y;
  if (sl > 0.001) {
    float pair = max(2.0, uSize.y / 240.0);
    float light = smoothstep(-0.6, 0.6, -sin(6.2831853 * yUp / pair));
    c *= mix(1.0 - 0.45 * sl, 1.0, light);
  }
  // the VCR's screen text (premultiplied, drawn once per text)
  if (uLook.z > 0.5) {
    vec4 t = texture2D(uOsd, p / uSize);
    c = c * (1.0 - t.a) + t.rgb;
  }
  gl_FragColor = vec4(clamp(c, 0.0, 1.0), 1.0);
}
"""

    private class VhsProgram(private val fx: Vhs, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private val program: GlProgram = try {
            GlProgram(VERTEX, FRAGMENT)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        private var w = 1.0
        private var h = 1.0
        /** The screen text pictures by their words (REC blinks: two of them). */
        private val osd = HashMap<String, Int>()

        init {
            program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = maxOf(1, inputWidth).toDouble()
            h = maxOf(1, inputHeight).toDouble()
            return Size(inputWidth, inputHeight)
        }

        /** PLAY / REC top left, the date bottom right, on a transparent canvas-size picture. */
        private fun osdTexture(label: String?, date: String?): Int {
            val key = "$label|$date"
            osd[key]?.let { return it }
            val bmp = Bitmap.createBitmap(w.toInt(), h.toInt(), Bitmap.Config.ARGB_8888)
            val canvas = Canvas(bmp)
            val textH = h * 0.05
            val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                typeface = Typeface.create(Typeface.MONOSPACE, Typeface.BOLD)
                textSize = maxOf(8.0, textH).toFloat()
                color = android.graphics.Color.WHITE
                letterSpacing = 0.06f
                setShadowLayer(0.01f, (textH * 0.06).toFloat(), (textH * 0.06).toFloat(), android.graphics.Color.argb(204, 0, 0, 0))
            }
            val ascent = -paint.fontMetrics.ascent
            val padX = (w * 0.07).toFloat(); val padY = (h * 0.07).toFloat()
            label?.let { canvas.drawText(it, padX, padY + ascent, paint) }
            date?.let {
                val descent = paint.fontMetrics.descent
                canvas.drawText(it, w.toFloat() - padX - paint.measureText(it), h.toFloat() - padY - descent, paint)
            }
            val id = GlUtil.createTexture(bmp)
            bmp.recycle()
            if (osd.size > 6) { osd.values.forEach { runCatching { GlUtil.deleteTexture(it) } }; osd.clear() }
            osd[key] = id
            return id
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val v = fx.v
            val t = maxOf(0.0, presentationTimeUs / 1_000_000.0 - fx.ownStart)
            val k = v.intensity.coerceIn(0.0, 1.0)
            val frame = floor(t * 30).toInt()
            fun unit(x: Double) = x.coerceIn(0.0, 1.0)
            val soft = w * 0.0022 * k
            val bleed = w * 0.007 * unit(v.bleed) * k
            val jit = unit(v.jitter) * k
            val wobble = if (jit > 0.001) (rand(frame, 1) - 0.5) * w * 0.004 * jit else 0.0
            val tears = if (jit > 0.001) (rand(frame, 2) * 3.0 * jit + 0.35).toInt() else 0
            val a = if (v.tracking) unit(v.trackingAmount) * k else 0.0
            val bandH = h * (0.035 + 0.07 * a)
            val drift = 0.5 + 0.5 * sin(t * 0.8) * cos(t * 0.31)
            val y0 = h * 0.01 + h * 0.14 * drift
            val rows = (0 until 5).map { r -> (rand(frame, 40 + r) - 0.3) * w * 0.06 * a }
            val label = when {
                k <= 0.001 || v.text == VHSText.off -> null
                v.text == VHSText.play -> "PLAY ▶"
                ((t * 2).toInt() % 2 == 0) -> "● REC"
                else -> "  REC"
            }
            val date = if (k > 0.001 && v.date) dateStamp() else null
            try {
                program.use()
                program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
                val osdOn = label != null || date != null
                program.setSamplerTexIdUniform("uOsd", if (osdOn) osdTexture(label, date) else inputTexId, 1)
                program.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
                program.setFloatsUniform("uFrameSize", floatArrayOf(w.toFloat(), h.toFloat()))
                program.setFloatsUniform("uSmear", floatArrayOf(soft.toFloat(), bleed.toFloat(), wobble.toFloat(), frame.toFloat()))
                for (n in 0 until 3) {
                    val on = n < tears && k > 0.001
                    val y = rand(frame, 10 + n) * h
                    val band = h * (0.006 + 0.03 * rand(frame, 20 + n))
                    val dx = (rand(frame, 30 + n) - 0.5) * w * 0.05 * jit
                    program.setFloatsUniform("uTear$n", floatArrayOf(y.toFloat(), band.toFloat(), dx.toFloat(), if (on) 1f else 0f))
                }
                program.setFloatsUniform("uBand", floatArrayOf(y0.toFloat(), bandH.toFloat(), a.toFloat(), 0f))
                program.setFloatsUniform("uRows", floatArrayOf(rows[0].toFloat(), rows[1].toFloat(), rows[2].toFloat(), rows[3].toFloat()))
                program.setFloatUniform("uRow4", rows[4].toFloat())
                program.setFloatsUniform("uLook", floatArrayOf((unit(v.noise) * k).toFloat(), (unit(v.scanlines) * k).toFloat(),
                                                               if (osdOn) 1f else 0f, 0f))
                program.bindAttributesAndUniforms()
                GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e, presentationTimeUs)
            }
        }

        override fun release() {
            super.release()
            try {
                osd.values.forEach { GlUtil.deleteTexture(it) }
                osd.clear()
                program.delete()
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e)
            }
        }
    }

    private const val MOSAIC = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTexSampler;
uniform vec2 uSize;
uniform float uBlock;
varying vec2 vPx;

vec4 at(vec2 p) {
  return texture2D(uTexSampler, vec2(clamp(p.x / uSize.x, 0.0, 1.0), 1.0 - clamp(p.y / uSize.y, 0.0, 1.0)));
}

void main() {
  vec2 mid = uSize * 0.5;
  vec2 c = mid + (floor((vPx - mid) / uBlock) + 0.5) * uBlock;
  float q = uBlock * 0.25;
  gl_FragColor = 0.25 * (at(c + vec2(-q, -q)) + at(c + vec2(q, -q)) + at(c + vec2(-q, q)) + at(c + vec2(q, q)));
}
"""

    private class MosaicProgram(private val fx: Mosaic, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private val program: GlProgram = try {
            GlProgram(VERTEX, MOSAIC)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        private var w = 1.0
        private var h = 1.0

        init {
            program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = maxOf(1, inputWidth).toDouble()
            h = maxOf(1, inputHeight).toDouble()
            return Size(inputWidth, inputHeight)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            try {
                program.use()
                program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
                program.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
                program.setFloatsUniform("uFrameSize", floatArrayOf(w.toFloat(), h.toFloat()))
                program.setFloatUniform("uBlock", maxOf(2.0, w * (0.006 + 0.074 * fx.m.blockSize.coerceIn(0.0, 1.0))).toFloat())
                program.bindAttributesAndUniforms()
                GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e, presentationTimeUs)
            }
        }

        override fun release() {
            super.release()
            try { program.delete() } catch (e: GlUtil.GlException) { throw VideoFrameProcessingException(e) }
        }
    }

    /** Today, the way a camcorder stamps it ("NOV. 30 2026"). */
    fun dateStamp(): String = java.text.SimpleDateFormat("MMM. d yyyy", java.util.Locale.US).format(java.util.Date()).uppercase(java.util.Locale.US)
}
