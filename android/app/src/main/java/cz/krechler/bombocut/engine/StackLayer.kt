// A Stack's own layer on the picture of its clips (iOS FrameCompositor.stackLayer): the canvas treated like a clip
// of its own whose source is that picture. Its Adjust colors and
// filter (the LUTs of ClipColor, following its keyframes on Stack time), placement with keyframes, crop
// (rectangle / ellipse, the shapes of ClipPicture), in / out animation and opacity, over the project's background.
// One GL pass on each of its clips (after the clip's own placement, before the compositor mixes the transitions and
// the video layers: iOS puts it after a transition between two clips of the same Stack, here each side gets it).
// Its layers (iOS 1.4: texts, pictures, videos that belong to it) get its placement and opacity in TextLayer and
// the compositor's layout (StackSpan.place); its colors don't reach them yet.
// Not yet (iOS has them): AutoZoom, Spin, stabilization, tracking, chroma key, subject mask, motion blur of its own
// moves, film effects (grain, vignette...).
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
import cz.krechler.bombocut.model.ClipPlacement
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.Project

/** Where a Stack with a layer of its own plays: its start and end on the timeline, its colors over time. */
class StackSpan(val stack: ClipStack, val start: Double, val end: Double) {
    val length: Double get() = maxOf(end - start, 0.01)
    val filter: LookFilter? = LookColor.colorFilter(stack.filter)
    val colors = ColorTimeline(stack.keyframes, stack.effects, { t -> (t - start).coerceIn(0.0, end - start) })
    val changesColor: Boolean = !colors.isStatic || LookColor.changes(colors.fixed, filter)

    /**
     * The Stack's placement at timeline time `t` on a `cw` x `ch` canvas (canvas pixels, y down, to canvas pixels)
     * and its opacity, or null outside the Stack.
     */
    fun place(t: Double, cw: Double, ch: Double): Pair<cz.krechler.bombocut.model.Affine, Double>? {
        if (t < start - 1e-4 || t >= end - 1e-4) return null
        val local = (t - start).coerceIn(0.0, end - start)
        val look = stack.look(local)
        val anim = if (stack.anim.isNone) null else stack.anim.pose(local, length)
        val crop = stack.crop
        val m = ClipPlacement.animated(
            ClipPlacement.sourceToCanvas(cw, ch, false, look.transform, crop?.flipX == true, crop?.flipY == true, 1.0, cw, ch), anim, cw, ch)
        return m to look.opacity * (anim?.opacity ?: 1.0)
    }

    companion object {
        /** Layer id -> the Stack it belongs to, for Stacks that draw something (iOS OverlayStore.members). */
        fun members(project: Project): Map<java.util.UUID, StackSpan> =
            of(project).flatMap { sp -> sp.stack.layerIDs.map { it to sp } }.toMap()

        /**
         * A layer's center (canvas pixels), scale, turn (degrees, clockwise) and opacity under its Stack's
         * placement at time t (unchanged outside the Stack).
         */
        fun moved(sp: StackSpan?, t: Double, cw: Double, ch: Double, cx: Double, cy: Double, scale: Double, deg: Double, alpha: Double): DoubleArray {
            val (m, op) = sp?.place(t, cw, ch) ?: return doubleArrayOf(cx, cy, scale, deg, alpha)
            val c = m.apply(cz.krechler.bombocut.model.Pt(cx, cy))
            val s = kotlin.math.sqrt(kotlin.math.abs(m.a * m.d - m.b * m.c))
            return doubleArrayOf(c.x, c.y, scale * s, deg + Math.toDegrees(kotlin.math.atan2(m.b, m.a)), alpha * op)
        }

        /** The project's Stacks that draw something (closed or open: the layer stays on while it is edited). */
        fun of(project: Project): List<StackSpan> = project.stacks.filter { it.hasLayer }.mapNotNull { s ->
            project.stackTime(s)?.let { StackSpan(s, it.first, it.second) }
        }
    }
}

/** `always`: on one clip of the Stack, every frame of it gets the layer (its transition's handles too). */
class StackLayer(val spans: List<StackSpan>, val width: Int, val height: Int, val background: List<Double>,
                 val always: Boolean = false) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram {
        ClipColor.attach(context)
        for (s in spans) if (s.changesColor) ClipColor.prefetch(s.colors.all(), s.filter)
        return Program(this, useHdr)
    }

    companion object {
        /** Clip id -> its Stack's layer as an effect on that clip (only Stacks that draw something). */
        fun forClips(project: Project, width: Int, height: Int): Map<java.util.UUID, StackLayer> {
            val bg = project.background?.takeIf { it.size >= 3 } ?: listOf(0.0, 0.0, 0.0)
            return StackSpan.of(project).flatMap { sp -> sp.stack.clipIDs.map { it to StackLayer(listOf(sp), width, height, bg, always = true) } }.toMap()
        }

        // Media3's LUT lookup (as in ClipColor's LutMixProgram), then the placement and crop of ClipPicture
        private const val FRAGMENT = ClipPicture.SHAPES + """
uniform sampler2D uLutA;
uniform sampler2D uLutB;
// LUT length, mix of A and B, 1 = colors change
uniform vec3 uLut;

vec3 lookup(sampler2D lut, vec3 color) {
  float n = uLut.x;
  float redCoord = color.r * (n - 1.0);
  float redCoordLow = clamp(floor(redCoord), 0.0, n - 2.0);
  float lowerY = (0.5 + redCoordLow * n + color.g * (n - 1.0)) / (n * n);
  float upperY = lowerY + 1.0 / n;
  float x = (0.5 + color.b * (n - 1.0)) / n;
  vec3 lowerRgb = texture2D(lut, vec2(x, lowerY)).rgb;
  vec3 upperRgb = texture2D(lut, vec2(x, upperY)).rgb;
  return mix(lowerRgb, upperRgb, redCoord - redCoordLow);
}

void main() {
  vec2 p = sourcePoint();
  vec4 color = sourceColor(p);
  vec3 rgb = color.rgb;
  if (uLut.z > 0.5) {
    vec3 c = clamp(rgb, 0.0, 1.0);
    rgb = mix(lookup(uLutA, c), lookup(uLutB, c), uLut.y);
  }
  float a = coverage(p, color.a);
  gl_FragColor = vec4(mix(uBg.rgb, rgb, a), 1.0);
}
"""
    }

    private class Program(private val fx: StackLayer, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private val program: GlProgram = try {
            GlProgram(ClipPicture.VERTEX, FRAGMENT)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        private val textures = LinkedHashMap<Pair<Effects, LookFilter?>, Int>()
        private var srcW = 1.0
        private var srcH = 1.0
        private var logged = 0

        init {
            program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            srcW = maxOf(1, inputWidth).toDouble()
            srcH = maxOf(1, inputHeight).toDouble()
            return Size(inputWidth, inputHeight)
        }

        private fun texture(e: Effects, f: LookFilter?): Int {
            val key = e to f
            textures[key]?.let { return it }
            if (textures.size >= 24) {
                for (t in textures.values) GlUtil.deleteTexture(t)
                textures.clear()
            }
            val t = GlUtil.createTexture(ClipColor.bitmap(e, f))
            textures[key] = t
            return t
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val t = presentationTimeUs / 1_000_000.0
            val cw = srcW; val ch = srcH
            val span = if (fx.always) fx.spans.firstOrNull() else fx.spans.firstOrNull { t >= it.start - 1e-4 && t < it.end - 1e-4 }
            try {
                program.use()
                program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
                var lutA = inputTexId; var lutB = inputTexId
                var lut = floatArrayOf(ClipColor.N.toFloat(), 0f, 0f)
                if (span == null) {
                    // outside every Stack: the picture as it is
                    ClipPicture.bindPlacement(program, cz.krechler.bombocut.model.Affine(), null, cw, ch, cw, ch, 1.0, fx.background)
                } else {
                    val s = span.stack
                    val local = (t - span.start).coerceIn(0.0, span.end - span.start)
                    val look = s.look(local)
                    val anim = if (s.anim.isNone) null else s.anim.pose(local, span.length)
                    val crop = s.crop
                    val m = ClipPlacement.animated(
                        ClipPlacement.sourceToCanvas(cw, ch, false, look.transform, crop?.flipX == true, crop?.flipY == true, 1.0, cw, ch),
                        anim, cw, ch)
                    val opacity = look.opacity * (anim?.opacity ?: 1.0)
                    if (logged < 3) {
                        logged++
                        android.util.Log.i("Bombocut", "stack layer ${s.id}: frame at $presentationTimeUs us, stack local $local s, ${look.transform}, opacity $opacity")
                    }
                    ClipPicture.bindPlacement(program, m, crop, cw, ch, cw, ch, opacity, fx.background)
                    if (span.changesColor) {
                        val c = span.colors.at(t)
                        lutA = texture(c.a, span.filter)
                        lutB = if (c.b == c.a) lutA else texture(c.b, span.filter)
                        lut = floatArrayOf(ClipColor.N.toFloat(), c.mix.toFloat(), 1f)
                    }
                }
                program.setSamplerTexIdUniform("uLutA", lutA, 1)
                program.setSamplerTexIdUniform("uLutB", lutB, 2)
                program.setFloatsUniform("uLut", lut)
                program.bindAttributesAndUniforms()
                GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e, presentationTimeUs)
            }
        }

        override fun release() {
            super.release()
            try {
                for (t in textures.values) GlUtil.deleteTexture(t)
                textures.clear()
                program.delete()
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e)
            }
        }
    }
}
