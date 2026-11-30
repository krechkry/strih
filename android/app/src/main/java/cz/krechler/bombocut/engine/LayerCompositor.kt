// The layers mixed onto the clips with their blend modes (iOS OverlayRenderer.draw: each layer is blended with
// everything under it by a Core Image blend filter, in the project's order, captions last). Media3's compositor can
// only lay one input over another, so it just packs the inputs into tiles of one big frame (CompositionBuilder:
// tile 0 the clips, then one tile per video layer, already placed). This last GPU pass takes that frame and mixes,
// bottom to top: the clips, then each step of LayerPainter (a video layer's tile, or a bitmap of texts and
// pictures), with the step's blend mode and opacity, the colors in linear light like Core Image's working space.
// Pictures' Adjust and filter are the same 33-point LUT as the clips' (ClipColor), applied here before the blend.
// Without layers the pass just takes tile 0.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import android.graphics.Bitmap
import android.opengl.GLES20
import androidx.media3.common.VideoFrameProcessingException
import androidx.media3.common.util.GlProgram
import androidx.media3.common.util.GlUtil
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.Project
import java.nio.ByteBuffer
import java.nio.ByteOrder
import java.util.UUID
import kotlin.math.ceil
import kotlin.math.sqrt

/**
 * `count` canvas-size tiles in a grid as square as it gets (the compositor's output frame). Tile 0 is the clips,
 * tile i the i-th video layer. Anchors are the tile middles in the compositor's coordinates (-1..1, y up).
 */
class Tiles(val count: Int, val w: Int, val h: Int) {
    val cols: Int = ceil(sqrt(maxOf(1, count).toDouble())).toInt()
    val rows: Int = (maxOf(1, count) + cols - 1) / cols
    val width: Int get() = cols * w
    val height: Int get() = rows * h

    fun anchor(i: Int): Pair<Float, Float> {
        val c = i % cols; val r = i / cols
        return (-1f + (2f * c + 1f) / cols) to (1f - (2f * r + 1f) / rows)
    }

    /** Tile i in texture coordinates (v up): u, v, width, height. */
    fun rect(i: Int): FloatArray {
        val c = i % cols; val r = i / cols
        return floatArrayOf(c.toFloat() / cols, 1f - (r + 1f) / rows, 1f / cols, 1f / rows)
    }
}

object LayerCompositor {
    /** Blend modes as the shader numbers them (BlendMode's order). */
    fun modeNumber(m: BlendMode): Float = m.ordinal.toFloat()

    /**
     * The pass, or null when there is nothing over the clips and nothing to unpack (one tile). `live`: the preview,
     * reading LiveLayers; export takes the project as it is.
     */
    fun effect(project: Project, w: Int, h: Int, live: Boolean, tiles: Tiles, tileOf: Map<UUID, Int>): GlEffect? {
        if (tiles.count <= 1 && !LayerPainter.hasAny(project)) return null
        return GlEffect { _, useHdr -> Program(LayerPainter(project, w, h, live), tiles, tileOf, w, h, useHdr) }
    }

    /** Whether a project needs the pass at all (the preview rebuilds when this changes). */
    fun needed(project: Project): Boolean = LayerPainter.hasAny(project) || CompositionBuilder.videoLayers(project).isNotEmpty()

    private const val VERTEX = """
attribute vec4 aFramePosition;
varying vec2 vUv;
void main() {
  gl_Position = aFramePosition;
  vUv = (aFramePosition.xy + 1.0) * 0.5;
}
"""

    // modes: 0 normal, 1 screen, 2 multiply, 3 overlay, 4 soft light, 5 add, 6 lighten, 7 darken, 8 difference
    // (W3C / PDF formulas, the ones Core Image's CI...BlendMode filters use); -1: just the clips
    private const val FRAGMENT = """
#ifdef GL_FRAGMENT_PRECISION_HIGH
precision highp float;
#else
precision mediump float;
#endif
uniform sampler2D uBack;
uniform vec4 uBackRect;
uniform sampler2D uTop;
uniform vec4 uTopRect;
uniform sampler2D uLut;
// mode, opacity, look on, LUT size
uniform vec4 uP;
varying vec2 vUv;

vec3 lin(vec3 c) { return mix(c / 12.92, pow((c + 0.055) / 1.055, vec3(2.4)), step(0.04045, c)); }
vec3 enc(vec3 c) { return mix(c * 12.92, 1.055 * pow(c, vec3(1.0 / 2.4)) - 0.055, step(0.0031308, c)); }

vec3 look(vec3 c) {
  float n = uP.w;
  vec3 s = clamp(c, 0.0, 1.0) * (n - 1.0);
  float r0 = floor(s.r);
  float r1 = min(r0 + 1.0, n - 1.0);
  float u = (s.b + 0.5) / n;
  vec3 a = texture2D(uLut, vec2(u, (s.g + n * r0 + 0.5) / (n * n))).rgb;
  vec3 b = texture2D(uLut, vec2(u, (s.g + n * r1 + 0.5) / (n * n))).rgb;
  return mix(a, b, s.r - r0);
}

float softD(float b) { return b <= 0.25 ? ((16.0 * b - 12.0) * b + 4.0) * b : sqrt(b); }
float soft(float b, float s) { return s <= 0.5 ? b - (1.0 - 2.0 * s) * b * (1.0 - b) : b + (2.0 * s - 1.0) * (softD(b) - b); }
float over(float b, float s) { return b <= 0.5 ? 2.0 * b * s : 1.0 - 2.0 * (1.0 - b) * (1.0 - s); }

void main() {
  vec3 back = texture2D(uBack, uBackRect.xy + vUv * uBackRect.zw).rgb;
  float mode = uP.x;
  if (mode < -0.5) { gl_FragColor = vec4(back, 1.0); return; }
  vec4 top = texture2D(uTop, uTopRect.xy + vUv * uTopRect.zw);
  float a = clamp(top.a * uP.y, 0.0, 1.0);
  vec3 s0 = clamp(top.rgb / max(top.a, 0.0001), 0.0, 1.0);
  if (uP.z > 0.5) s0 = look(s0);
  vec3 b = lin(back);
  vec3 s = lin(s0);
  vec3 m = s;
  if (mode > 7.5) m = abs(b - s);
  else if (mode > 6.5) m = min(b, s);
  else if (mode > 5.5) m = max(b, s);
  else if (mode > 3.5 && mode < 4.5) m = vec3(soft(b.r, s.r), soft(b.g, s.g), soft(b.b, s.b));
  else if (mode > 2.5 && mode < 3.5) m = vec3(over(b.r, s.r), over(b.g, s.g), over(b.b, s.b));
  else if (mode > 1.5 && mode < 2.5) m = b * s;
  else if (mode > 0.5 && mode < 1.5) m = b + s - b * s;
  vec3 r = (mode > 4.5 && mode < 5.5) ? b + s * a : mix(b, m, a);
  gl_FragColor = vec4(enc(clamp(r, 0.0, 1.0)), 1.0);
}
"""

    private val FULL = floatArrayOf(0f, 0f, 1f, 1f)
    /** A bitmap's first row is the top of the picture, at v = 0: read it upside down. */
    private val BITMAP = floatArrayOf(0f, 1f, 1f, -1f)

    private class Program(private val painter: LayerPainter, private val tiles: Tiles, private val tileOf: Map<UUID, Int>,
                          private val w: Int, private val h: Int, useHdr: Boolean) : BaseGlShaderProgram(useHdr, 1) {
        private val program: GlProgram = try {
            GlProgram(VERTEX, FRAGMENT)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
        }
        /** Two textures to mix from one into the other. */
        private val pingTex = IntArray(2) { -1 }
        private val pingFbo = IntArray(2) { -1 }
        /** Bitmap steps: their canvas-size bitmaps, textures and what is on them now. */
        private val slotBitmaps = ArrayList<Bitmap>()
        private val slotTex = ArrayList<Int>()
        private val slotSig = ArrayList<String?>()
        private val luts = LinkedHashMap<Pair<Effects, LookFilter?>, Int>()
        private var buffer: ByteBuffer? = null
        private var logged = 0

        init {
            program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
        }

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            if (inputWidth != tiles.width || inputHeight != tiles.height)
                android.util.Log.w("Bombocut", "layers: frame ${inputWidth}x$inputHeight, tiles ${tiles.width}x${tiles.height}")
            return Size(w, h)
        }

        private fun slot(k: Int): Int {
            while (slotTex.size <= k) {
                slotBitmaps.add(Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888))
                slotTex.add(GlUtil.createTexture(w, h, false))
                slotSig.add(null)
            }
            return slotTex[k]
        }

        /** The bitmap's pixels as they are in memory (premultiplied RGBA) into its texture. */
        private fun upload(tex: Int, b: Bitmap) {
            val buf = buffer?.takeIf { it.capacity() >= b.byteCount }
                ?: ByteBuffer.allocateDirect(b.byteCount).order(ByteOrder.nativeOrder()).also { buffer = it }
            buf.clear()
            b.copyPixelsToBuffer(buf)
            buf.position(0)
            GLES20.glBindTexture(GLES20.GL_TEXTURE_2D, tex)
            GLES20.glTexSubImage2D(GLES20.GL_TEXTURE_2D, 0, 0, 0, b.width, b.height, GLES20.GL_RGBA, GLES20.GL_UNSIGNED_BYTE, buf)
            GlUtil.checkGlError()
        }

        private fun lut(key: Pair<Effects, LookFilter?>): Int {
            luts[key]?.let { return it }
            if (luts.size > 8) { luts.values.forEach { runCatching { GlUtil.deleteTexture(it) } }; luts.clear() }
            val tex = GlUtil.createTexture(ClipColor.bitmap(key.first, key.second))
            luts[key] = tex
            return tex
        }

        private fun ensurePing() {
            for (i in 0..1) if (pingTex[i] == -1) {
                pingTex[i] = GlUtil.createTexture(w, h, false)
                pingFbo[i] = GlUtil.createFboForTexture(pingTex[i])
            }
        }

        private fun pass(target: Int, back: Int, backRect: FloatArray, top: Int, topRect: FloatArray, mode: Float,
                         opacity: Float, lutTex: Int) {
            GlUtil.focusFramebufferUsingCurrentContext(target, w, h)
            program.use()
            program.setSamplerTexIdUniform("uBack", back, 0)
            program.setSamplerTexIdUniform("uTop", top, 1)
            program.setSamplerTexIdUniform("uLut", if (lutTex >= 0) lutTex else top, 2)
            program.setFloatsUniform("uBackRect", backRect)
            program.setFloatsUniform("uTopRect", topRect)
            program.setFloatsUniform("uP", floatArrayOf(mode, opacity, if (lutTex >= 0) 1f else 0f, ClipColor.N.toFloat()))
            program.bindAttributesAndUniforms()
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, 0, 4)
            GlUtil.checkGlError()
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            try {
                val bound = IntArray(1)
                GLES20.glGetIntegerv(GLES20.GL_FRAMEBUFFER_BINDING, bound, 0)
                val out = bound[0]
                val steps = painter.plan(presentationTimeUs / 1_000_000.0, tileOf)
                if (logged < 4 && steps.isNotEmpty()) {
                    logged++
                    android.util.Log.i("Bombocut", "layers at $presentationTimeUs us: " + steps.joinToString { s -> if (s.tile >= 0) "tile ${s.tile} ${s.mode}" else "${s.pieces.size} on a bitmap ${s.mode}" })
                }
                // the bitmaps first, drawn again only when what's on them changed
                var k = 0
                val tops = IntArray(steps.size)
                for ((i, s) in steps.withIndex()) {
                    if (s.tile >= 0) { tops[i] = inputTexId; continue }
                    val tex = slot(k)
                    val sig = s.sig
                    if (slotSig[k] != sig) {
                        painter.paint(s, slotBitmaps[k])
                        upload(tex, slotBitmaps[k])
                        slotSig[k] = sig
                    }
                    tops[i] = tex
                    k++
                }
                if (steps.isEmpty()) {
                    pass(out, inputTexId, tiles.rect(0), inputTexId, FULL, -1f, 1f, -1)
                    return
                }
                if (steps.size > 1) ensurePing()
                var back = inputTexId
                var backRect = tiles.rect(0)
                for ((i, s) in steps.withIndex()) {
                    val last = i == steps.lastIndex
                    val target = if (last) out else pingFbo[i % 2]
                    val topRect = if (s.tile >= 0) tiles.rect(s.tile) else BITMAP
                    pass(target, back, backRect, tops[i], topRect, modeNumber(s.mode), s.opacity.toFloat(),
                         s.look?.let { lut(it) } ?: -1)
                    back = pingTex[i % 2]
                    backRect = FULL
                }
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e, presentationTimeUs)
            }
        }

        override fun release() {
            super.release()
            try {
                painter.release()
                program.delete()
                for (i in 0..1) {
                    if (pingFbo[i] != -1) GlUtil.deleteFbo(pingFbo[i])
                    if (pingTex[i] != -1) GlUtil.deleteTexture(pingTex[i])
                }
                slotTex.forEach { GlUtil.deleteTexture(it) }
                luts.values.forEach { GlUtil.deleteTexture(it) }
            } catch (e: GlUtil.GlException) {
                throw VideoFrameProcessingException(e)
            }
            slotBitmaps.forEach { it.recycle() }
        }
    }
}
