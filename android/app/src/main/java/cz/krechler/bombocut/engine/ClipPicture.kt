// A clip's picture on the canvas, every frame (iOS FrameCompositor.clipImage / place / cropped): the crop on the
// clip's own picture (rectangle with softness and rounded corners, or an ellipse with a soft edge, maybe kept
// outside), fit / fill, mirror, stretch, scale and turn around the anchor point, the move, the keyframes at the
// frame's source time (Retime), the clip's own in / out animation, opacity, all over the project's background.
// One small GL shader: for each canvas pixel it finds the clip's pixel (the inverse of ClipPlacement's transform).
// Clip effects (iOS 1.4): Camera Shake (with its motion blur: the picture placed at up to 7 moments across the
// shutter and averaged, like iOS) and Mosaic Blur (the source in blocks); VHS is its own pass (ClipFXShader.kt).
// Not yet: the drawn curve crop (shows the whole picture, like iOS with fewer than 3 points), the 3D turn,
// stabilization, tracking, AutoZoom, Spin, subject masks.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipPlacement
import cz.krechler.bombocut.model.CropKind
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.ShakeMotion
import cz.krechler.bombocut.model.shutterTimes
import kotlin.math.abs
import kotlin.math.sqrt

object ClipPicture {
    /**
     * The placement effect for clip `c` played as one item of a sequence: its first frame is at `at` seconds of the
     * composition and `head` seconds into the clip (a transition's middle cut on the single roll); `lead` / `trail`:
     * how much of the clip is a transition's handle. Output: the whole `width` x `height` canvas, opaque.
     */
    fun effect(c: Clip, width: Int, height: Int, at: Double, head: Double = 0.0, lead: Double = 0.0, trail: Double = 0.0,
               background: List<Double>? = null, preview: Boolean = true): GlEffect =
        Placement(c, width, height, at, head, lead, trail, background?.takeIf { it.size >= 3 } ?: listOf(0.0, 0.0, 0.0), preview)

    /** `preview`: the editor (Camera Shake's motion blur from 3 moments; the export takes 7, like iOS). */
    class Placement(val clip: Clip, val width: Int, val height: Int, val at: Double, val head: Double,
                    val lead: Double, val trail: Double, val background: List<Double>, val preview: Boolean = true) : GlEffect {
        override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(this, useHdr)
    }

    private const val VERTEX = """
attribute vec4 aFramePosition;
uniform vec2 uCanvasSize;
varying vec2 vCanvas;
void main() {
  gl_Position = aFramePosition;
  // canvas pixels, y down (the top of the frame is NDC y = 1)
  vCanvas = vec2((aFramePosition.x + 1.0) * 0.5 * uCanvasSize.x, (1.0 - aFramePosition.y) * 0.5 * uCanvasSize.y);
}
"""

    /** Most moments across the shutter in one frame (the export; the preview takes 3). */
    const val MAX_SAMPLES = 7
    private val SAMPLE_UNIFORMS = (0 until MAX_SAMPLES).joinToString("\n") { "uniform vec3 uS${it}x;\nuniform vec3 uS${it}y;" }
    private val SAMPLE_SUM = "  vec3 sum = shade(uS0x, uS0y);\n" +
        (1 until MAX_SAMPLES).joinToString("\n") { "  if (uCount > $it.5) sum += shade(uS${it}x, uS${it}y);" }

    private val FRAGMENT = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTexSampler;
// canvas pixel -> source pixel (y down) for each moment across the shutter (Camera Shake's motion blur, 1 to 7):
// x = dot(uS<k>x, (X, Y, 1)), y = dot(uS<k>y, ...)
$SAMPLE_UNIFORMS
uniform float uCount;
// Mosaic Blur: the side of a block in source pixels (0: off)
uniform float uMosaic;
// source width, height in pixels; opacity; canvas pixels per source pixel (for a smooth outer edge)
uniform vec4 uSrc;
// background rgb; crop kind (0 none, 1 rectangle, 2 ellipse)
uniform vec4 uBg;
// rectangle crop: kept part x, y, width, height (fractions of the picture, top-left)
uniform vec4 uCrop;
// corner radius px, softness sigma px, ellipse soft band, invert (1 = keep the outside)
uniform vec4 uShape;
// ellipse middle and radii (fractions of the picture)
uniform vec4 uEllipse;
varying vec2 vCanvas;

float roundedRect(vec2 p) {
  vec2 lo = uCrop.xy * uSrc.xy;
  vec2 size = uCrop.zw * uSrc.xy;
  vec2 c = lo + size * 0.5;
  float r = min(uShape.x, 0.5 * min(size.x, size.y));
  vec2 q = abs(p - c) - (size * 0.5 - vec2(r));
  // signed distance, positive inside (px)
  float outside = length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - r;
  float inside = -outside;
  float sigma = uShape.y;
  if (sigma < 0.01) return clamp(inside + 0.5, 0.0, 1.0);
  // iOS: the edge eroded by 1.6 sigma, then a gaussian blur of sigma (grows inwards)
  float z = (inside - 1.6 * sigma) / sigma;
  return smoothstep(-2.2, 2.2, z);
}

float ellipse(vec2 uv) {
  vec2 d = (uv - uEllipse.xy) / max(uEllipse.zw, vec2(0.001));
  float r = length(d);
  return clamp((1.0 - r) / max(uShape.z, 0.006), 0.0, 1.0);
}

vec4 tap(vec2 p) {
  return texture2D(uTexSampler, vec2(clamp(p.x / uSrc.x, 0.0, 1.0), 1.0 - clamp(p.y / uSrc.y, 0.0, 1.0)));
}

// the source at p, or the mean of its mosaic block (squares around the picture's middle, like CIPixellate)
vec4 source(vec2 p) {
  if (uMosaic < 0.5) return tap(p);
  vec2 mid = uSrc.xy * 0.5;
  vec2 c = mid + (floor((p - mid) / uMosaic) + 0.5) * uMosaic;
  float q = uMosaic * 0.25;
  return 0.25 * (tap(c + vec2(-q, -q)) + tap(c + vec2(q, -q)) + tap(c + vec2(-q, q)) + tap(c + vec2(q, q)));
}

// this canvas pixel with the picture where (sx, sy) puts it: the picture over the background
vec3 shade(vec3 sx, vec3 sy) {
  vec3 h = vec3(vCanvas, 1.0);
  vec2 p = vec2(dot(sx, h), dot(sy, h));
  vec2 uv = p / uSrc.xy;
  // the picture's outer edge, smooth over about a canvas pixel
  float e = min(min(p.x, uSrc.x - p.x), min(p.y, uSrc.y - p.y));
  float cover = clamp(e * uSrc.w + 0.5, 0.0, 1.0);
  vec4 color = source(p);
  float mask = 1.0;
  float rect = roundedRect(p);
  float ell = ellipse(uv);
  if (uBg.w > 1.5) {
    mask = ell;
  } else if (uBg.w > 0.5) {
    mask = rect;
  }
  if (uShape.w > 0.5 && uBg.w > 1.5) mask = 1.0 - mask;
  float a = cover * mask * color.a * uSrc.z;
  return mix(uBg.rgb, color.rgb, a);
}

void main() {
$SAMPLE_SUM
  gl_FragColor = vec4(sum / max(uCount, 1.0), 1.0);
}
"""

    private class Program(private val fx: Placement, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private val program: GlProgram = try {
            GlProgram(VERTEX, FRAGMENT)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        private var srcW = 1.0
        private var srcH = 1.0
        private var logged = 0

        init {
            program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            srcW = maxOf(1, inputWidth).toDouble()
            srcH = maxOf(1, inputHeight).toDouble()
            return Size(fx.width, fx.height)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val c = fx.clip
            val cw = fx.width.toDouble(); val ch = fx.height.toDouble()
            // the frame's time in the clip: item effects see composition time (the item starts at `at`)
            val t = presentationTimeUs / 1_000_000.0
            val local = (fx.head + t - fx.at).coerceIn(0.0, maxOf(0.0, c.duration))
            if (logged < 3) {
                logged++
                android.util.Log.i("Bombocut", "clip placement ${c.id}: frame at $presentationTimeUs us, item at ${fx.at} s, clip local $local s, source ${srcW.toInt()}x${srcH.toInt()}")
            }
            val pose = ClipPlacement.at(c, local, fx.lead, fx.trail)
            val crop = c.crop
            // Effects (one per clip): Camera Shake moves the picture like a shaken camera, at moments across the
            // shutter for its motion blur (iOS FXRenderer.shaken / shutterTimes); time on the clip's own part
            val shake = c.fx?.takeIf { it.kind == FXKind.cameraShake }?.shakeSettings
            val own = maxOf(0.0, local - fx.lead)
            val times = if (shake != null && shake.shutter > 1 && shake.intensity > 0.001)
                shutterTimes(own, shake.shutter, if (fx.preview) 3 else ClipPicture.MAX_SAMPLES) else listOf(own)
            fun placed(tr: cz.krechler.bombocut.model.ClipTransform) = ClipPlacement.animated(
                ClipPlacement.sourceToCanvas(srcW, srcH, c.fill, tr, crop?.flipX == true, crop?.flipY == true,
                                             c.desqueeze ?: 1.0, cw, ch),
                pose.anim, cw, ch)
            val samples = times.map { u ->
                if (shake == null) placed(pose.transform) else {
                    val o = ShakeMotion.offset(shake, u)
                    val tr = pose.transform
                    placed(tr.copy(x = tr.x + o.x, y = tr.y + o.y, rotation = tr.rotation + o.rotation,
                                   scale = tr.scale * ShakeMotion.zoom(shake, cw / ch)))
                }
            }
            val m = samples[samples.size / 2]
            val inv = m.inverted()
            val pxScale = sqrt(abs(m.a * m.d - m.b * m.c)).coerceAtLeast(1e-3)
            val kind = when {
                crop == null || crop.keepsAll -> 0f
                crop.kind == CropKind.rect -> 1f
                crop.kind == CropKind.ellipse -> 2f
                else -> 0f   // the drawn curve: not yet
            }
            val r = crop?.rect ?: listOf(0.0, 0.0, 1.0, 1.0)
            val short = minOf(r[2] * srcW, r[3] * srcH)
            val radius = (crop?.radius ?: 0.0) * short / 2
            val sigma = (crop?.softness ?: 0.0) * minOf(srcW, srcH) * 0.04
            val band = maxOf(0.006, minOf(crop?.feather ?: 0.0, 1.0) * 0.7)
            val el = crop?.ellipse(srcW / srcH) ?: cz.krechler.bombocut.model.CropEllipse()
            val bg = fx.background
            try {
                program.use()
                program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
                program.setFloatsUniform("uCanvasSize", floatArrayOf(cw.toFloat(), ch.toFloat()))
                for (k in 0 until ClipPicture.MAX_SAMPLES) {
                    val iv = samples.getOrNull(k)?.inverted() ?: inv
                    program.setFloatsUniform("uS${k}x", floatArrayOf(iv.a.toFloat(), iv.c.toFloat(), iv.tx.toFloat()))
                    program.setFloatsUniform("uS${k}y", floatArrayOf(iv.b.toFloat(), iv.d.toFloat(), iv.ty.toFloat()))
                }
                program.setFloatUniform("uCount", samples.size.toFloat())
                // Mosaic Blur: squares a tenth of a percent to 8 % of the picture's width (iOS FXRenderer.mosaic)
                val mosaic = c.fx?.takeIf { it.kind == FXKind.mosaic }?.mosaicSettings
                program.setFloatUniform("uMosaic", mosaic?.let { maxOf(2.0, srcW * (0.006 + 0.074 * it.blockSize.coerceIn(0.0, 1.0))).toFloat() } ?: 0f)
                program.setFloatsUniform("uSrc", floatArrayOf(srcW.toFloat(), srcH.toFloat(),
                                                              pose.opacity.coerceIn(0.0, 1.0).toFloat(), pxScale.toFloat()))
                program.setFloatsUniform("uBg", floatArrayOf(bg[0].toFloat(), bg[1].toFloat(), bg[2].toFloat(), kind))
                program.setFloatsUniform("uCrop", floatArrayOf(r[0].toFloat(), r[1].toFloat(), r[2].toFloat(), r[3].toFloat()))
                program.setFloatsUniform("uShape", floatArrayOf(radius.toFloat(), sigma.toFloat(), band.toFloat(),
                                                                if (crop?.invert == true) 1f else 0f))
                program.setFloatsUniform("uEllipse", floatArrayOf(el.cx.toFloat(), el.cy.toFloat(), el.rx.toFloat(), el.ry.toFloat()))
                program.bindAttributesAndUniforms()
                GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e, presentationTimeUs)
            }
        }

        override fun release() {
            super.release()
            try {
                program.delete()
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e)
            }
        }
    }
}
