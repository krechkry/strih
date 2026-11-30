// A clip's picture on the canvas, every frame (iOS FrameCompositor.clipImage / place / cropped): the crop on the
// clip's own picture (rectangle with softness and rounded corners, or an ellipse with a soft edge, maybe kept
// outside), fit / fill, mirror, stretch, scale and turn around the anchor point, the move, the keyframes at the
// frame's source time (Retime), the clip's own in / out animation, opacity, all over the project's background.
// One small GL shader: for each canvas pixel it finds the clip's pixel (the inverse of ClipPlacement's transform).
// AutoZoom (on the placement), stabilization (on the upright source, then cropped to it) and tracking (the
// placement shifted / zoomed so the subject stays put), the same order as iOS `place`.
// On the A / B rolls the transition's move (slide, zoom) is drawn here too, see-through around the moved frame, so
// a roll never spills out of its tile in the compositor (LayerCompositor). Video layers use the same shader
// (`layer`): crop, mirror, de-squeeze and their placement on a see-through canvas.
// Not yet: the drawn curve crop (shows the whole picture, like iOS with fewer than 3 points), the 3D turn,
// Spin, subject masks.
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
               background: List<Double>? = null, roll: ((Double) -> CompositionBuilder.RollPose)? = null,
               stack: StackSpan? = null, inStack: (Double) -> Boolean = { false }): GlEffect =
        Placement(c, width, height, at, head, lead, trail, background?.takeIf { it.size >= 3 } ?: listOf(0.0, 0.0, 0.0), roll, stack, inStack)

    /**
     * `roll`: the clip is on an A / B roll; its pose at each timeline second (the move of a slide or a zoom, the
     * opacity stays with the compositor). The output is then see-through outside the moved frame.
     */
    class Placement(val clip: Clip, val width: Int, val height: Int, val at: Double, val head: Double,
                    val lead: Double, val trail: Double, val background: List<Double>,
                    val roll: ((Double) -> CompositionBuilder.RollPose)? = null,
                    /** The clip is in a Stack that draws something: its placement and opacity go on top (StackLayer.kt). */
                    val stack: StackSpan? = null,
                    /** Timeline seconds in a transition between two clips of that Stack (it goes under the Stack). */
                    val inStack: (Double) -> Boolean = { false }) : GlEffect {
        override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, width, height) { t, w, h -> shot(t, w, h) }

        // stabilization and tracking, worked out once for the clip
        private val curves by lazy { ClipPlacement.curves(clip) }
        private var logged = 0

        fun shot(t: Double, srcW: Double, srcH: Double): Shot {
            val c = clip
            val cw = width.toDouble(); val ch = height.toDouble()
            // the frame's time in the clip: item effects see composition time (the item starts at `at`)
            val local = (head + t - at).coerceIn(0.0, maxOf(0.0, c.duration))
            val pose = ClipPlacement.at(c, local, lead, trail)
            val crop = c.crop
            // AutoZoom on the placement, then stabilization and tracking (iOS clipImage / place)
            val placed = ClipPlacement.sourceToCanvas(srcW, srcH, c.fill, ClipPlacement.zoomed(c, pose.transform, local, lead, trail),
                                                      crop?.flipX == true, crop?.flipY == true, c.desqueeze ?: 1.0, cw, ch)
            val (stab, followed) = ClipPlacement.motion(curves, pose.source, srcW, srcH, placed, cw, ch)
            var m = ClipPlacement.animated(followed, pose.anim, cw, ch)
            var opacity = pose.opacity
            // its Stack's layer over the clip's picture (a transition's handles too)
            if (logged < 3) {
                logged++
                android.util.Log.i("Bombocut", "clip placement ${c.id}: frame at $t s, clip local $local s, source ${srcW.toInt()}x${srcH.toInt()}" +
                    ", autoZoom ${c.autoZoom != null}, stab ${curves.stab != null}, track ${curves.track != null}")
            }
            val r = roll?.invoke(t)
            var frame = r?.let { ClipPlacement.animated(Affine(), Pose(it.dx, it.dy, it.scale), cw, ch) }
            val inStackPose = stack?.place(t, cw, ch, clamp = true)
            if (inStackPose != null) {
                opacity *= inStackPose.second
                // a transition between two clips of the Stack goes under the Stack (iOS: the Stack's layer goes on
                // the transition's result): the roll's move first, then the Stack's placement on the moved frame;
                // otherwise the Stack's placement on the clip's own picture, the roll's move after it
                if (frame != null && inStack(t)) frame = frame.then(inStackPose.first) else m = m.then(inStackPose.first)
            }
            return Shot(m, opacity, crop, if (r == null) Out.opaque else Out.roll, background, frame, stab)
        }
    }

    /** A video layer's picture on a see-through canvas: crop, mirror, de-squeeze, placement (iOS OverlayRenderer.layer). */
    fun layer(o: Overlay, width: Int, height: Int, live: Boolean, stack: StackSpan? = null): GlEffect = Layer(o, width, height, live, stack)

    /** `stack`: the layer belongs to a Stack (iOS 1.4): the Stack's placement goes on top while it plays. */
    class Layer(val overlay: Overlay, val width: Int, val height: Int, val live: Boolean, val stack: StackSpan? = null) : GlEffect {
        override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(useHdr, width, height) { t, w, h -> shot(t, w, h) }

        /** The stabilization's curve, made again only when the layer's stabilization changes. */
        private var curvesOf: cz.krechler.bombocut.model.Stabilization? = null
        private var curves = ClipPlacement.Curves(null, null)

        fun shot(t: Double, srcW: Double, srcH: Double): Shot {
            // the preview follows edits without a rebuild (the layer as it is now)
            val o = (if (live) LiveLayers.project?.overlays?.firstOrNull { it.id == overlay.id } else null) ?: overlay
            val now = t.coerceIn(o.start, maxOf(o.start, o.end - 1e-3))
            val (tr, _) = LayerPlacement.shown(o, now)
            val cw = width.toDouble(); val ch = height.toDouble()
            val placed = LayerPlacement.sourceToCanvas(o, tr, srcW, srcH, cw, ch, natural = false)
            // stabilization at the frame's source time, like a clip (iOS OverlayRenderer.layer: FrameCompositor.motion)
            if (o.stabilization != curvesOf) { curvesOf = o.stabilization; curves = ClipPlacement.Curves(o.stabilization?.curve(o.aspect ?: (16.0 / 9)), null) }
            val (stab, followed) = ClipPlacement.motion(curves, o.sourceTime(now), srcW, srcH, placed, cw, ch)
            var m = followed
            stack?.place(t, cw, ch)?.let { m = m.then(it.first) }
            // opacity and the blend mode: LayerCompositor
            return Shot(m, 1.0, o.crop, Out.layer, listOf(0.0, 0.0, 0.0), null, stab)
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

    /**
     * One frame's placement: source -> canvas (`stab` first when stabilized: source -> stabilized source), opacity,
     * crop, what goes around it; `frame`: a roll's move.
     */
    class Shot(val m: Affine, val opacity: Double, val crop: CropRect?, val out: Out, val background: List<Double>, val frame: Affine?,
               val stab: Affine? = null)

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

    private const val FRAGMENT = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTexSampler;
// canvas pixel -> (stabilized) source pixel (y down): x = dot(uInvX, (X, Y, 1)), y = dot(uInvY, ...)
uniform vec3 uInvX;
uniform vec3 uInvY;
// stabilized source pixel -> source pixel (identity without stabilization)
uniform vec3 uStabX;
uniform vec3 uStabY;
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

void main() {
  vec3 c0 = vec3(vCanvas, 1.0);
  vec2 f = vec2(dot(uFrameX, c0), dot(uFrameY, c0));
  vec3 h = vec3(f, 1.0);
  vec2 q = vec2(dot(uInvX, h), dot(uInvY, h));
  vec3 hq = vec3(q, 1.0);
  vec2 p = vec2(dot(uStabX, hq), dot(uStabY, hq));
  vec2 uv = p / uSrc.xy;
  // the picture's outer edge, smooth over about a canvas pixel (the stabilized picture is cropped to the frame too)
  float e = min(min(q.x, uSrc.x - q.x), min(q.y, uSrc.y - q.y));
  float e2 = min(min(p.x, uSrc.x - p.x), min(p.y, uSrc.y - p.y));
  float cover = clamp(min(e, e2) * uSrc.w + 0.5, 0.0, 1.0);
  vec4 color = texture2D(uTexSampler, vec2(clamp(uv.x, 0.0, 1.0), 1.0 - clamp(uv.y, 0.0, 1.0)));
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
            val cw = width.toDouble(); val ch = height.toDouble()
            val s = shot(presentationTimeUs / 1_000_000.0, srcW, srcH)
            val m = s.m
            val stab = s.stab
            val inv = m.inverted()
            val sInv = stab?.inverted() ?: cz.krechler.bombocut.model.Affine.identity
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
                program.setFloatsUniform("uStabX", floatArrayOf(sInv.a.toFloat(), sInv.c.toFloat(), sInv.tx.toFloat()))
                program.setFloatsUniform("uStabY", floatArrayOf(sInv.b.toFloat(), sInv.d.toFloat(), sInv.ty.toFloat()))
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
