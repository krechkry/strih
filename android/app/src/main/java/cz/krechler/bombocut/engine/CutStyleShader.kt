// Ported from Bombocut/Engine/CutStyleRenderer.swift and the moves' motion blur in FrameCompositor.swift (iOS 1.4).
// Android plays a transition as two rolls blended by Media3's compositor (CompositionBuilder.rollPose), so it can't
// draw one picture from both clips the way iOS does. Instead each clip's own picture gets the transition's look in
// this pass, in its handles, and the compositor shows the right one:
// - Flash, Light Leak: the same flash / light on both clips (screen and dissolve work per pixel, so the blend of the
//   two flashed pictures is the flashed blend); the switch at the brightest moment by the rolls' opacity.
// - Shake: both clips shaken the same way, the switch in the middle; real motion blur (the picture at up to 7
//   moments across the shutter, averaged), only from the moments on this clip's side of the switch.
// - Glitch: each clip draws the rows that show it and leaves the others clear, so the clip under it shows there.
// - Zoom, slide, pop (TRANS-00): the motion blur of the move, as the same sub-frame average of this clip's moves
//   (iOS averages the two clips together, so at the switch itself iOS mixes both clips and Android shows one).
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
import cz.krechler.bombocut.model.CutStyleCurve
import cz.krechler.bombocut.model.CutStyleKind
import cz.krechler.bombocut.model.CutStyleMath
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.shutterTimes
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.floor

object CutStyleShader {
    /** One transition this clip takes part in: where it starts on the timeline, how long, and which side it is. */
    data class Side(val start: Double, val length: Double, val cut: CutTransition, val incoming: Boolean)

    /** The transition needs this pass: a look, or a move with motion blur. */
    fun needs(cut: CutTransition?): Boolean = cut != null && (cut.style != null || (cut.moves && cut.shutterAngle > 1))

    /** The pass for a clip's transitions (null: none of them needs it). */
    fun effect(sides: List<Side>, background: List<Double>, preview: Boolean): GlEffect? {
        val used = sides.filter { needs(it.cut) && it.length > 0.001 }
        if (used.isEmpty()) return null
        return Pass(used, background.takeIf { it.size >= 3 } ?: listOf(0.0, 0.0, 0.0), preview)
    }

    class Pass(val sides: List<Side>, val background: List<Double>, val preview: Boolean) : GlEffect {
        override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram = Program(this, useHdr)
    }

    private const val SAMPLES = 7
    private const val STRIPS = 12
    private const val PATCHES = 6

    private fun many(n: Int, f: (Int) -> String) = (0 until n).joinToString("\n") { f(it) }

    private val FRAGMENT = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uTexSampler;
uniform vec2 uSize;
// 0 as it is, 1 move blur, 2 shake, 3 flash, 4 light leak, 5 glitch
uniform float uMode;
uniform float uCount;
${many(SAMPLES) { "uniform vec3 uS${it}x;\nuniform vec3 uS${it}y;" }}
uniform vec3 uBg;
// flash: amount, glow, blur radius px, exposure (EV); its color
uniform vec4 uFlash;
uniform vec3 uFlashColor;
// light leak: patches (middle x, middle y down, half width, half height) and their light
${many(PATCHES) { "uniform vec4 uP$it;\nuniform vec3 uC$it;" }}
uniform vec3 uWash;
uniform vec2 uLeak;
// glitch: block px, RGB split px, white flash, this clip is the one the rows come from (1) or the other one (0)
uniform vec4 uG;
uniform float uRowCount;
// rows: bottom (from the bottom, px), height, shift px, from the other clip
${many(STRIPS) { "uniform vec4 uR$it;" }}
varying vec2 vPx;

vec4 at(vec2 p) {
  return texture2D(uTexSampler, vec2(clamp(p.x / uSize.x, 0.0, 1.0), 1.0 - clamp(p.y / uSize.y, 0.0, 1.0)));
}

bool inside(vec2 p) { return p.x >= 0.0 && p.y >= 0.0 && p.x <= uSize.x && p.y <= uSize.y; }

vec2 moved(vec3 sx, vec3 sy) { vec3 h = vec3(vPx, 1.0); return vec2(dot(sx, h), dot(sy, h)); }

// one moment: color times coverage, coverage (a move: outside the frame is clear; a shake: the background)
vec4 taken(vec3 sx, vec3 sy) {
  vec2 p = moved(sx, sy);
  if (inside(p)) return vec4(at(p).rgb, 1.0);
  if (uMode > 1.5) return vec4(uBg, 1.0);
  return vec4(0.0);
}

float erf(float x) {
  float a = 0.147;
  float x2 = x * x;
  return sign(x) * sqrt(1.0 - exp(-x2 * (1.2732395 + a * x2) / (1.0 + a * x2)));
}

// a rectangle of light blurred by a gaussian of sigma s, at p
float box(vec2 p, vec4 r, float s) {
  float k = 0.70710678 / max(s, 0.5);
  float fx = 0.5 * (erf((p.x - r.x + r.z) * k) - erf((p.x - r.x - r.z) * k));
  float fy = 0.5 * (erf((p.y - r.y + r.w) * k) - erf((p.y - r.y - r.w) * k));
  return fx * fy;
}

// the glitch's blocks (the mean of a block on a grid from the bottom left, like CIPixellate) at x, y up
vec3 blocks(float x, float yUp) {
  float b = uG.x;
  vec2 c = (floor(vec2(x, yUp) / b) + 0.5) * b;
  float q = b * 0.25;
  vec2 d = vec2(c.x, uSize.y - c.y);
  return 0.25 * (at(d + vec2(-q, -q)).rgb + at(d + vec2(q, -q)).rgb + at(d + vec2(-q, q)).rgb + at(d + vec2(q, q)).rgb);
}

void main() {
  vec4 here = at(vPx);
  if (uMode < 0.5) { gl_FragColor = vec4(here.rgb, 1.0); return; }
  if (uMode < 2.5) {
    vec4 sum = taken(uS0x, uS0y);
${many(SAMPLES - 1) { "    if (uCount > ${it + 1}.5) sum += taken(uS${it + 1}x, uS${it + 1}y);" }}
    float n = max(uCount, 1.0);
    gl_FragColor = sum.a > 0.0 ? vec4(sum.rgb / sum.a, sum.a / n) : vec4(0.0);
    return;
  }
  if (uMode < 3.5) {
    vec3 c = here.rgb;
    float glow = uFlash.y;
    if (glow > 0.01) {
      float r = uFlash.z;
      vec3 b = here.rgb;
      b += at(vPx + vec2(r, 0.0)).rgb + at(vPx - vec2(r, 0.0)).rgb + at(vPx + vec2(0.0, r)).rgb + at(vPx - vec2(0.0, r)).rgb;
      b += at(vPx + vec2(0.7 * r, 0.7 * r)).rgb + at(vPx - vec2(0.7 * r, 0.7 * r)).rgb;
      b += at(vPx + vec2(0.7 * r, -0.7 * r)).rgb + at(vPx - vec2(0.7 * r, -0.7 * r)).rgb;
      b /= 9.0;
      c = 1.0 - (1.0 - c) * (1.0 - clamp(b * min(1.0, glow * 1.5) * 0.6, 0.0, 1.0));
    }
    float k = uFlash.x;
    c = min(c * pow(2.0, uFlash.w / 2.2), vec3(1.0));
    gl_FragColor = vec4(mix(c, uFlashColor, min(1.0, k)), 1.0);
    return;
  }
  if (uMode < 4.5) {
    vec3 light = uWash;
    float s = uLeak.x;
${many(PATCHES) { "    if (uLeak.y > $it.5) light += uC$it * box(vPx, uP$it, s);" }}
    gl_FragColor = vec4(1.0 - (1.0 - here.rgb) * (1.0 - clamp(light, 0.0, 1.0)), 1.0);
    return;
  }
  // glitch: which clip this row shows and how far it jumps
  float yUp = uSize.y - vPx.y;
  float shift = 0.0;
  float other = 0.0;
${many(STRIPS) { "  if (uRowCount > $it.5 && yUp >= uR$it.x && yUp < uR$it.x + uR$it.y) { shift = uR$it.z; other = uR$it.w; }" }}
  if (vPx.x - shift < 0.0 || vPx.x - shift > uSize.x) { shift = 0.0; other = 0.0; }
  // this clip shows here when the row is from the clip the rows come from and that is this one, or the other way
  bool mine = (other < 0.5) == (uG.w > 0.5);
  if (!mine) { gl_FragColor = vec4(0.0); return; }
  float x = vPx.x - shift;
  vec3 c = vec3(blocks(x - uG.y, yUp).r, blocks(x, yUp).g, blocks(x + uG.y, yUp).b);
  c = mix(c, vec3(1.0), uG.z);
  gl_FragColor = vec4(c, 1.0);
}
"""

    private class Program(private val fx: Pass, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private val program: GlProgram = try {
            GlProgram(ClipFXShader.VERTEX, FRAGMENT)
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

        private fun setSamples(maps: List<Affine>) {
            for (k in 0 until SAMPLES) {
                val m = maps.getOrNull(k) ?: maps.firstOrNull() ?: Affine.identity
                program.setFloatsUniform("uS${k}x", floatArrayOf(m.a.toFloat(), m.c.toFloat(), m.tx.toFloat()))
                program.setFloatsUniform("uS${k}y", floatArrayOf(m.b.toFloat(), m.d.toFloat(), m.ty.toFloat()))
            }
            program.setFloatUniform("uCount", maxOf(1, minOf(SAMPLES, maps.size)).toFloat())
        }

        /** Frame -> canvas of a roll moved by a transition pose (offset in canvas fractions, scale around the middle). */
        private fun poseMap(dx: Double, dy: Double, scale: Double): Affine =
            Affine.translation(-w / 2, -h / 2).then(Affine.scale(scale, scale)).then(Affine.translation(w / 2 + dx * w, h / 2 + dy * h))

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val t = presentationTimeUs / 1_000_000.0
            val side = fx.sides.firstOrNull { t >= it.start - 1e-6 && t < it.start + it.length }
            var mode = 0f
            try {
                program.use()
                program.setSamplerTexIdUniform("uTexSampler", inputTexId, 0)
                program.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
                program.setFloatsUniform("uFrameSize", floatArrayOf(w.toFloat(), h.toFloat()))
                program.setFloatsUniform("uBg", floatArrayOf(fx.background[0].toFloat(), fx.background[1].toFloat(), fx.background[2].toFloat()))
                setSamples(listOf(Affine.identity))
                if (side != null) mode = draw(side, t - side.start)
                program.setFloatUniform("uMode", mode)
                program.bindAttributesAndUniforms()
                GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e, presentationTimeUs)
            }
        }

        /** Sets the uniforms for this moment of the transition; the mode the shader draws. */
        private fun draw(s: Side, local: Double): Float {
            val len = maxOf(s.length, 1e-3)
            val p = (local / len).coerceIn(0.0, 1.0)
            val samples = if (fx.preview) 3 else SAMPLES
            val style = s.cut.style
            if (style == null) {
                // a move's motion blur: this clip at moments across the shutter, seen from where it is now
                val shutter = s.cut.shutterAngle
                fun pose(u: Double) = s.cut.poses(u.coerceIn(0.0, len), len).let { if (s.incoming) it.second else it.first }
                val now = pose(local)
                val nowMap = poseMap(now.dx, now.dy, now.scale)
                val maps = shutterTimes(local, shutter, samples).mapNotNull { u ->
                    val q = pose(u)
                    if (q.opacity <= 0.0) null else poseMap(q.dx, q.dy, q.scale).inverted().let { nowMap.then(it) }
                }
                if (maps.size < 2) return 0f
                setSamples(maps)
                return 1f
            }
            return when (style.kind) {
                CutStyleKind.shake -> {
                    val sh = style.shakeSettings
                    val aspect = w / h
                    fun map(u: Double): Affine {
                        val o = CutStyleMath.shakePose(sh, u, len, aspect)
                        // turned like Core Image (counter-clockwise for a positive turn, y up)
                        return Affine.translation(-w / 2, -h / 2).then(Affine.rotation(-o.turn)).then(Affine.scale(o.zoom, o.zoom))
                            .then(Affine.translation(w / 2 + o.dx * w, h / 2 + o.dy * h)).inverted()
                    }
                    val mine = { u: Double -> (u >= len / 2) == s.incoming }
                    val times = if (sh.shutter > 1 && sh.intensity > 0.001) shutterTimes(local, sh.shutter, samples) else listOf(local)
                    val maps = times.map { it.coerceIn(0.0, len) }.filter(mine).map(::map).ifEmpty { listOf(map(local)) }
                    setSamples(maps)
                    2f
                }
                CutStyleKind.flash -> {
                    val f = style.flashSettings
                    val pk = f.peak.coerceIn(0.1, 0.9)
                    val a = CutStyleCurve.flash(p, pk)
                    val glow = a * f.glow.coerceIn(0.0, 1.0)
                    val k = a * f.intensity.coerceIn(0.0, 1.0)
                    program.setFloatsUniform("uFlash", floatArrayOf(k.toFloat(), glow.toFloat(), (minOf(w, h) * 0.04).toFloat(),
                                                                    if (k > 0.001) (k * 2).toFloat() else 0f))
                    program.setFloatsUniform("uFlashColor", floatArrayOf(f.color.r.toFloat(), f.color.g.toFloat(), f.color.b.toFloat()))
                    3f
                }
                CutStyleKind.lightLeak -> {
                    val (patches, wash) = CutStyleMath.leakPatches(style.leakSettings, p, w, h)
                    if (patches.isEmpty()) return 0f
                    for (i in 0 until PATCHES) {
                        val q = patches.getOrNull(i)
                        // Core Image counts y from the bottom
                        program.setFloatsUniform("uP$i", if (q == null) FloatArray(4) else
                            floatArrayOf(q.cx.toFloat(), (h - q.cy).toFloat(), (q.w / 2).toFloat(), (q.h / 2).toFloat()))
                        program.setFloatsUniform("uC$i", if (q == null) FloatArray(3) else floatArrayOf(q.r.toFloat(), q.g.toFloat(), q.b.toFloat()))
                    }
                    program.setFloatsUniform("uWash", floatArrayOf(wash.r.toFloat(), wash.g.toFloat(), wash.b.toFloat()))
                    program.setFloatsUniform("uLeak", floatArrayOf((minOf(w, h) * 0.12).toFloat(), patches.size.toFloat()))
                    4f
                }
                CutStyleKind.glitch -> glitch(style.glitchSettings, s, p, local)
            }
        }

        private fun glitch(g: cz.krechler.bombocut.model.GlitchCut, s: Side, p: Double, local: Double): Float {
            val before = p < 0.5
            // the clip the picture is made of (going out before the switch, coming in after)
            val meIsSrc = before != s.incoming
            val chaos = CutStyleMath.glitchChaos(p)
            fun unit(x: Double) = x.coerceIn(0.0, 1.0)
            val frame = floor(local * 30).toInt()
            val maxBlock = w * (0.02 + 0.1 * unit(g.blockSize))
            val steps = 5.0
            val block = maxOf(2.0, maxBlock * ceil(chaos * steps) / steps)
            val rnd = unit(g.randomness)
            val rows = if (chaos > 0.02) minOf(STRIPS, (2 + 10 * rnd * chaos).toInt()) else 0
            for (r in 0 until STRIPS) {
                if (r >= rows) { program.setFloatsUniform("uR$r", FloatArray(4)); continue }
                fun rand(slot: Int) = CutStyleMath.rand(g.seed + frame, slot)
                val y = floor(rand(r * 4) * h / block) * block
                val tall = block * (1 + (rand(r * 4 + 1) * 3).toInt())
                val shift = ((rand(r * 4 + 2) - 0.5) * 12 * rnd).roundHalfAway() * block
                val fromOther = rand(r * 4 + 3) < 0.45 * chaos
                program.setFloatsUniform("uR$r", floatArrayOf(y.toFloat(), tall.toFloat(), shift.toFloat(), if (fromOther) 1f else 0f))
            }
            program.setFloatUniform("uRowCount", rows.toFloat())
            val split = if (chaos > 0.02) w * 0.025 * unit(g.rgbSplit) * chaos else 0.0
            val flash = if (g.flash && chaos > 0.02) maxOf(0.0, 1 - abs(p - 0.5) / 0.09) * 0.85 else 0.0
            // with no chaos the blocks are 1 px wide: the picture itself
            program.setFloatsUniform("uG", floatArrayOf((if (chaos > 0.02) block else 1.0).toFloat(), split.toFloat(), flash.toFloat(),
                                                        if (meIsSrc) 1f else 0f))
            return 5f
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

    /** Swift's rounded(): halves away from zero. */
    private fun Double.roundHalfAway(): Double = if (this >= 0) floor(this + 0.5) else -floor(-this + 0.5)
}
