// A clip's picture on the canvas, every frame (iOS FrameCompositor.clipImage / place / cropped): the crop on the
// clip's own picture (rectangle with softness and rounded corners, or an ellipse with a soft edge, maybe kept
// outside), fit / fill, mirror, stretch, scale and turn around the anchor point, the move, the keyframes at the
// frame's source time (Retime), the clip's own in / out animation, opacity, all over the project's background.
// One small GL shader: for each canvas pixel it finds the clip's pixel (the inverse of ClipPlacement's transform).
// On the A / B rolls the transition's move (slide, zoom) is drawn here too, see-through around the moved frame, so
// a roll never spills out of its tile in the compositor (LayerCompositor). Video layers use the same shader
// (`layer`): crop, mirror, de-squeeze and their placement on a see-through canvas.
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
import cz.krechler.bombocut.model.Affine
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipPlacement
import cz.krechler.bombocut.model.CropKind
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.LayerPlacement
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.Pose
import kotlin.math.abs
import kotlin.math.sqrt

object ClipPicture {
    /**
     * The placement effect for clip `c` played as one item of a sequence: its first frame is at `at` seconds of the
     * composition and `head` seconds into the clip (a transition's middle cut on the single roll); `lead` / `trail`:
     * how much of the clip is a transition's handle. Output: the whole `width` x `height` canvas, opaque.
     */
    fun effect(c: Clip, width: Int, height: Int, at: Double, head: Double = 0.0, lead: Double = 0.0, trail: Double = 0.0,
               background: List<Double>? = null, roll: ((Double) -> CompositionBuilder.RollPose)? = null): GlEffect =
        Placement(c, width, height, at, head, lead, trail, background?.takeIf { it.size >= 3 } ?: listOf(0.0, 0.0, 0.0), roll)

    /**
     * `roll`: the clip is on an A / B roll; its pose at each timeline second (the move of a slide or a zoom, the
     * opacity stays with the compositor). The output is then see-through outside the moved frame.
     */
    class Placement(val clip: Clip, val width: Int, val height: Int, val at: Double, val head: Double,
                    val lead: Double, val trail: Double, val background: List<Double>,
                    val roll: ((Double) -> CompositionBuilder.RollPose)? = null) : GlEffect {
        override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, width, height) { t, w, h -> shot(t, w, h) }

        fun shot(t: Double, srcW: Double, srcH: Double): Shot {
            val c = clip
            val cw = width.toDouble(); val ch = height.toDouble()
            // the frame's time in the clip: item effects see composition time (the item starts at `at`)
            val local = (head + t - at).coerceIn(0.0, maxOf(0.0, c.duration))
            val pose = ClipPlacement.at(c, local, lead, trail)
            val crop = c.crop
            val m = ClipPlacement.animated(
                ClipPlacement.sourceToCanvas(srcW, srcH, c.fill, pose.transform, crop?.flipX == true, crop?.flipY == true,
                                             c.desqueeze ?: 1.0, cw, ch),
                pose.anim, cw, ch)
            val r = roll?.invoke(t)
            val frame = r?.let { ClipPlacement.animated(Affine(), Pose(it.dx, it.dy, it.scale), cw, ch) }
            return Shot(m, pose.opacity, crop, if (r == null) Out.opaque else Out.roll, background, frame)
        }
    }

<<<<<<< HEAD
    internal const val VERTEX = """
=======
    /** A video layer's picture on a see-through canvas: crop, mirror, de-squeeze, placement (iOS OverlayRenderer.layer). */
    fun layer(o: Overlay, width: Int, height: Int, live: Boolean): GlEffect = Layer(o, width, height, live)

    class Layer(val overlay: Overlay, val width: Int, val height: Int, val live: Boolean) : GlEffect {
        override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, width, height) { t, w, h -> shot(t, w, h) }

        fun shot(t: Double, srcW: Double, srcH: Double): Shot {
            // the preview follows edits without a rebuild (the layer as it is now)
            val o = (if (live) LiveLayers.project?.overlays?.firstOrNull { it.id == overlay.id } else null) ?: overlay
            val (tr, _) = LayerPlacement.shown(o, t.coerceIn(o.start, maxOf(o.start, o.end - 1e-3)))
            val m = LayerPlacement.sourceToCanvas(o, tr, srcW, srcH, width.toDouble(), height.toDouble(), natural = false)
            // opacity and the blend mode: LayerCompositor
            return Shot(m, 1.0, o.crop, Out.layer, listOf(0.0, 0.0, 0.0), null)
        }
    }

    enum class Out { opaque, roll, layer }

    /** Nothing at all (a video layer's row where the layer isn't): see-through, the size it came in. */
    fun clear(): GlEffect = GlEffect { _, useHdr -> ClearProgram(useHdr) }

    private class ClearProgram(useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private var size = Size(1, 1)
        override fun configure(inputWidth: Int, inputHeight: Int): Size { size = Size(inputWidth, inputHeight); return size }
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            GLES20.glClearColor(0f, 0f, 0f, 0f)
            GLES20.glClear(GLES20.GL_COLOR_BUFFER_BIT)
        }
    }

    /** One frame's placement: source -> canvas, opacity, crop, what goes around it; `frame`: a roll's move. */
    class Shot(val m: Affine, val opacity: Double, val crop: CropRect?, val out: Out, val background: List<Double>, val frame: Affine?)

    private const val VERTEX = """
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
attribute vec4 aFramePosition;
uniform vec2 uCanvasSize;
varying vec2 vCanvas;
void main() {
  gl_Position = aFramePosition;
  // canvas pixels, y down (the top of the frame is NDC y = 1)
  vCanvas = vec2((aFramePosition.x + 1.0) * 0.5 * uCanvasSize.x, (1.0 - aFramePosition.y) * 0.5 * uCanvasSize.y);
}
"""

    /** The uniforms and the crop shapes (a Stack's layer uses them too, StackLayer.kt). */
    internal const val SHAPES = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTexSampler;
// canvas pixel -> source pixel (y down): x = dot(uInvX, (X, Y, 1)), y = dot(uInvY, ...)
uniform vec3 uInvX;
uniform vec3 uInvY;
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
// canvas pixel -> the roll's frame (a slide or a zoom moves the whole frame)
uniform vec3 uFrameX;
uniform vec3 uFrameY;
// output: 0 opaque over the background, 1 a roll (see-through outside its frame), 2 a layer (see-through around it);
// canvas pixels per frame pixel; canvas width, height
uniform vec4 uOut;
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

<<<<<<< HEAD
// how much of the placed picture covers canvas point p (source pixels): its outer edge, the crop, the opacity
float coverage(vec2 p, float alpha) {
=======
void main() {
  vec3 c0 = vec3(vCanvas, 1.0);
  vec2 f = vec2(dot(uFrameX, c0), dot(uFrameY, c0));
  vec3 h = vec3(f, 1.0);
  vec2 p = vec2(dot(uInvX, h), dot(uInvY, h));
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
  vec2 uv = p / uSrc.xy;
  float e = min(min(p.x, uSrc.x - p.x), min(p.y, uSrc.y - p.y));
  float cover = clamp(e * uSrc.w + 0.5, 0.0, 1.0);
  float mask = 1.0;
  float rect = roundedRect(p);
  float ell = ellipse(uv);
  if (uBg.w > 1.5) {
    mask = ell;
  } else if (uBg.w > 0.5) {
    mask = rect;
  }
  if (uShape.w > 0.5 && uBg.w > 1.5) mask = 1.0 - mask;
<<<<<<< HEAD
  return cover * mask * alpha * uSrc.z;
}

vec2 sourcePoint() {
  vec3 h = vec3(vCanvas, 1.0);
  return vec2(dot(uInvX, h), dot(uInvY, h));
}

vec4 sourceColor(vec2 p) {
  vec2 uv = p / uSrc.xy;
  return texture2D(uTexSampler, vec2(clamp(uv.x, 0.0, 1.0), 1.0 - clamp(uv.y, 0.0, 1.0)));
}
"""

    private const val FRAGMENT = SHAPES + """
void main() {
  // the picture's outer edge is smooth over about a canvas pixel
  vec2 p = sourcePoint();
  vec4 color = sourceColor(p);
  float a = coverage(p, color.a);
  gl_FragColor = vec4(mix(uBg.rgb, color.rgb, a), 1.0);
}
"""

    /**
     * The placement uniforms of SHAPES: `m` takes source pixels (y down, `srcW` x `srcH`) to canvas pixels, `crop`
     * on the source picture, `opacity`, the background behind it.
     */
    internal fun bindPlacement(program: GlProgram, m: cz.krechler.bombocut.model.Affine, crop: cz.krechler.bombocut.model.CropRect?,
                               srcW: Double, srcH: Double, cw: Double, ch: Double, opacity: Double, bg: List<Double>) {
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
        program.setFloatsUniform("uCanvasSize", floatArrayOf(cw.toFloat(), ch.toFloat()))
        program.setFloatsUniform("uInvX", floatArrayOf(inv.a.toFloat(), inv.c.toFloat(), inv.tx.toFloat()))
        program.setFloatsUniform("uInvY", floatArrayOf(inv.b.toFloat(), inv.d.toFloat(), inv.ty.toFloat()))
        program.setFloatsUniform("uSrc", floatArrayOf(srcW.toFloat(), srcH.toFloat(), opacity.coerceIn(0.0, 1.0).toFloat(), pxScale.toFloat()))
        program.setFloatsUniform("uBg", floatArrayOf(bg[0].toFloat(), bg[1].toFloat(), bg[2].toFloat(), kind))
        program.setFloatsUniform("uCrop", floatArrayOf(r[0].toFloat(), r[1].toFloat(), r[2].toFloat(), r[3].toFloat()))
        program.setFloatsUniform("uShape", floatArrayOf(radius.toFloat(), sigma.toFloat(), band.toFloat(), if (crop?.invert == true) 1f else 0f))
        program.setFloatsUniform("uEllipse", floatArrayOf(el.cx.toFloat(), el.cy.toFloat(), el.rx.toFloat(), el.ry.toFloat()))
    }

    private class Program(private val fx: Placement, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
=======
  float a = cover * mask * color.a * uSrc.z;
  if (uOut.x > 1.5) {
    gl_FragColor = vec4(color.rgb, a);
  } else if (uOut.x > 0.5) {
    float fe = min(min(f.x, uOut.z - f.x), min(f.y, uOut.w - f.y));
    gl_FragColor = vec4(mix(uBg.rgb, color.rgb, a), clamp(fe * uOut.y + 0.5, 0.0, 1.0));
  } else {
    gl_FragColor = vec4(mix(uBg.rgb, color.rgb, a), 1.0);
  }
}
"""

    private class Program(useHdr: Boolean, private val width: Int, private val height: Int,
                          private val shot: (Double, Double, Double) -> Shot) : BaseGlShaderProgram(useHdr, 1) {
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
        private val program: GlProgram = try {
            GlProgram(VERTEX, FRAGMENT)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        private var srcW = 1.0
        private var srcH = 1.0

        init {
            program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            srcW = maxOf(1, inputWidth).toDouble()
            srcH = maxOf(1, inputHeight).toDouble()
            return Size(width, height)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
<<<<<<< HEAD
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
            val m = ClipPlacement.animated(
                ClipPlacement.sourceToCanvas(srcW, srcH, c.fill, pose.transform, crop?.flipX == true, crop?.flipY == true,
                                             c.desqueeze ?: 1.0, cw, ch),
                pose.anim, cw, ch)
            try {
                program.use()
                program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
                bindPlacement(program, m, crop, srcW, srcH, cw, ch, pose.opacity, fx.background)
=======
            val cw = width.toDouble(); val ch = height.toDouble()
            val s = shot(presentationTimeUs / 1_000_000.0, srcW, srcH)
            val m = s.m
            val inv = m.inverted()
            val pxScale = sqrt(abs(m.a * m.d - m.b * m.c)).coerceAtLeast(1e-3)
            val crop = s.crop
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
            val bg = s.background
            val fi = (s.frame ?: Affine()).inverted()
            val frameScale = s.frame?.let { sqrt(abs(it.a * it.d - it.b * it.c)) }?.coerceAtLeast(1e-3) ?: 1.0
            try {
                program.use()
                program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
                program.setFloatsUniform("uCanvasSize", floatArrayOf(cw.toFloat(), ch.toFloat()))
                program.setFloatsUniform("uInvX", floatArrayOf(inv.a.toFloat(), inv.c.toFloat(), inv.tx.toFloat()))
                program.setFloatsUniform("uInvY", floatArrayOf(inv.b.toFloat(), inv.d.toFloat(), inv.ty.toFloat()))
                program.setFloatsUniform("uFrameX", floatArrayOf(fi.a.toFloat(), fi.c.toFloat(), fi.tx.toFloat()))
                program.setFloatsUniform("uFrameY", floatArrayOf(fi.b.toFloat(), fi.d.toFloat(), fi.ty.toFloat()))
                program.setFloatsUniform("uOut", floatArrayOf(s.out.ordinal.toFloat(), frameScale.toFloat(), cw.toFloat(), ch.toFloat()))
                program.setFloatsUniform("uSrc", floatArrayOf(srcW.toFloat(), srcH.toFloat(),
                                                              s.opacity.coerceIn(0.0, 1.0).toFloat(), pxScale.toFloat()))
                program.setFloatsUniform("uBg", floatArrayOf(bg[0].toFloat(), bg[1].toFloat(), bg[2].toFloat(), kind))
                program.setFloatsUniform("uCrop", floatArrayOf(r[0].toFloat(), r[1].toFloat(), r[2].toFloat(), r[3].toFloat()))
                program.setFloatsUniform("uShape", floatArrayOf(radius.toFloat(), sigma.toFloat(), band.toFloat(),
                                                                if (crop?.invert == true) 1f else 0f))
                program.setFloatsUniform("uEllipse", floatArrayOf(el.cx.toFloat(), el.cy.toFloat(), el.rx.toFloat(), el.ry.toFloat()))
>>>>>>> 575919fef2a4197f8c9004cfeb3e881841ea0af7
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
