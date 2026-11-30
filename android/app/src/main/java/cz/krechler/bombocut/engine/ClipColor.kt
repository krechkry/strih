// A clip's colors on the GPU: Adjust (LookMath) and its filter (FilterRenderer) baked into one 33-point 3D LUT, the
// same in the preview and the export (iOS FrameCompositor: FilterRenderer.apply(EffectsRenderer.color(...))).
// Nothing changes over time: Media3's own LUT shader with one LUT (LazyLut). Keyframes change the colors: the LUT
// follows the playhead (KeyframedLut: two LUTs around the frame, mixed in the shader, see ColorTimeline).
// The LUTs are made off the main thread (the GL thread, or a worker ahead of time) and kept between rebuilds.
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
import androidx.media3.effect.ColorLut
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FilterLibrary
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.keysHaveEffects
import java.util.concurrent.Executors

object ClipColor {
    const val N = 33

    /** LUT pixels by (colors, filter), shared by every build (the preview rebuilds on every edit). */
    private val cache = object : LinkedHashMap<Pair<Effects, LookFilter?>, IntArray>(32, 0.75f, true) {
        override fun removeEldestEntry(eldest: MutableMap.MutableEntry<Pair<Effects, LookFilter?>, IntArray>?): Boolean = size > 64
    }
    private val worker = Executors.newSingleThreadExecutor { r -> Thread(r, "bombocut-luts").apply { isDaemon = true } }

    /**
     * The clip's colors as one Media3 effect, null when they change nothing. `zero`: the timeline second where the
     * clip's own output time 0 sits (CompositionBuilder: the clip's start in the timeline, or on its roll).
     */
    fun effect(c: Clip, zero: Double = 0.0): GlEffect? {
        val f = LookColor.colorFilter(c.filter)
        val tl = ColorTimeline(c, zero)
        if (tl.isStatic) return if (LookColor.changes(tl.fixed, f)) LazyLut(tl.fixed, f) else null
        return KeyframedLut(tl, f, c.id.toString())
    }

    /** A Stack's Adjust and filter on one of its clips (keyframed on Stack time), null when they change nothing. */
    fun stack(sp: StackSpan): GlEffect? {
        if (!sp.changesColor) return null
        return if (sp.colors.isStatic) LazyLut(sp.colors.fixed, sp.filter) else KeyframedLut(sp.colors, sp.filter, "stack ${sp.stack.id}")
    }

    /**
     * A video layer's Adjust and filter. With Adjust on its keyframes (iOS 1.4) the colors follow them like a clip's:
     * the layer as a clip with the same timing (LayerEdits.clipFromOverlay), its output time 0 at the layer's start.
     */
    fun layer(o: Overlay, canvasAspect: Double = 9.0 / 16): GlEffect? {
        if (o.keysHaveEffects) cz.krechler.bombocut.model.LayerEdits.clipFromOverlay(o, canvasAspect)?.let { return effect(it, o.start) }
        val f = LookColor.colorFilter(o.filter)
        val e = LookColor.colorPart(o.effects)
        return if (LookColor.changes(e, f)) LazyLut(e, f) else null
    }

    /** Bundled LUTs (the Apple Log looks) are read from the app's assets. */
    fun attach(context: Context) {
        if (FilterRenderer.bundled != null) return
        val app = context.applicationContext ?: context
        FilterRenderer.bundled = { name ->
            runCatching { app.assets.open("luts/$name.cube").bufferedReader().use { it.readText() } }.getOrNull()
        }
    }

    private fun waitsForAssets(f: LookFilter?) = f != null && FilterRenderer.bundled == null && FilterLibrary.appleLog.any { it.id == f.id }

    /** The cube for these colors and filter, made once. */
    fun pixels(e: Effects, f: LookFilter?): IntArray {
        val key = e to f
        synchronized(cache) { cache[key] }?.let { return it }
        val made = LookColor.cube(e, f, N)
        if (!waitsForAssets(f)) synchronized(cache) { cache[key] = made }
        return made
    }

    fun bitmap(e: Effects, f: LookFilter?): Bitmap = Bitmap.createBitmap(pixels(e, f), N, N * N, Bitmap.Config.ARGB_8888)

    /** Makes these LUTs ahead of time, in play order. */
    fun prefetch(list: List<Effects>, f: LookFilter?) {
        worker.execute { for (e in list) runCatching { pixels(e, f) } }
    }
}

/**
 * Colors that stay the same for the whole clip: Media3's LUT shader, the LUT made the first time a frame needs it.
 * Every shader program gets its own LUT (OneLut): the player makes a new program for an item while the old one is
 * still alive, and a texture shared between them was deleted under the new one (or on the wrong GL context).
 */
private class LazyLut(private val e: Effects, private val f: LookFilter?) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram {
        ClipColor.attach(context)
        return OneLut(e, f).toGlShaderProgram(context, useHdr)
    }
}

private class OneLut(private val e: Effects, private val f: LookFilter?) : ColorLut {
    private var tex = -1

    override fun getLutTextureId(presentationTimeUs: Long): Int {
        if (tex == -1) tex = GlUtil.createTexture(ClipColor.bitmap(e, f))
        return tex
    }

    override fun getLength(presentationTimeUs: Long): Int = ClipColor.N

    override fun release() {
        if (tex != -1) GlUtil.deleteTexture(tex)
        tex = -1
    }
}

/** Colors with keyframes: the shader below, fed the two LUTs around each frame's moment. */
private class KeyframedLut(private val tl: ColorTimeline, private val f: LookFilter?, private val name: String) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram {
        ClipColor.attach(context)
        ClipColor.prefetch(tl.all(), f)
        return LutMixProgram(tl, f, name, useHdr)
    }
}

private class LutMixProgram(private val tl: ColorTimeline, private val f: LookFilter?, private val name: String, useHdr: Boolean) :
    BaseGlShaderProgram(/* useHighPrecisionColorComponents = */ useHdr, /* texturePoolCapacity = */ 1) {

    private val program: GlProgram
    private val textures = LinkedHashMap<Effects, Int>()
    private var logged = 0

    init {
        if (useHdr) throw VideoFrameProcessingException("Keyframed colors don't support HDR yet")
        program = try { GlProgram(VERTEX, FRAGMENT) } catch (e: GlUtil.GlException) { throw VideoFrameProcessingException(e) }
        // the frame on the whole normalized device space, -1...1 for x and y
        program.setBufferAttribute("aFramePosition", GlUtil.getNormalizedCoordinateBounds(), GlUtil.HOMOGENEOUS_COORDINATE_VECTOR_SIZE)
    }

    override fun configure(inputWidth: Int, inputHeight: Int): Size = Size(inputWidth, inputHeight)

    private fun texture(e: Effects): Int {
        textures[e]?.let { return it }
        if (textures.size >= 24) {
            // a long clip with many keyframes: keep the GPU memory small, the pixels stay cached
            for (t in textures.values) GlUtil.deleteTexture(t)
            textures.clear()
        }
        val t = GlUtil.createTexture(ClipColor.bitmap(e, f))
        textures[e] = t
        return t
    }

    override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
        try {
            val s = tl.at(presentationTimeUs / 1_000_000.0)
            if (logged < 3) {
                logged++
                android.util.Log.i("Bombocut", "keyframed colors $name: frame at $presentationTimeUs us is source ${tl.source(presentationTimeUs / 1_000_000.0)} s, mix ${s.mix}")
            }
            val a = texture(s.a)
            val b = if (s.b == s.a) a else texture(s.b)
            program.use()
            program.setSamplerTexIdUniform("uTexSampler", inputTexId, /* texUnitIndex = */ 0)
            program.setSamplerTexIdUniform("uLutA", a, /* texUnitIndex = */ 1)
            program.setSamplerTexIdUniform("uLutB", b, /* texUnitIndex = */ 2)
            program.setFloatUniform("uLength", ClipColor.N.toFloat())
            program.setFloatUniform("uMix", s.mix.toFloat())
            program.bindAttributesAndUniforms()
            // the four-vertex triangle strip forms a quad
            GLES20.glDrawArrays(GLES20.GL_TRIANGLE_STRIP, /* first = */ 0, /* count = */ 4)
        } catch (e: GlUtil.GlException) {
            throw VideoFrameProcessingException(e)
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

    companion object {
        private const val VERTEX = """#version 100
attribute vec4 aFramePosition;
varying vec2 vTexSamplingCoord;
void main() {
  gl_Position = aFramePosition;
  vTexSamplingCoord = vec2(aFramePosition.x * 0.5 + 0.5, aFramePosition.y * 0.5 + 0.5);
}
"""

        // Media3's fragment_shader_lut_es2 lookup (the N x N² LUT bitmap, red picks the plane), twice, mixed
        private const val FRAGMENT = """#version 100
precision highp float;
uniform sampler2D uTexSampler;
uniform sampler2D uLutA;
uniform sampler2D uLutB;
uniform float uLength;
uniform float uMix;
varying vec2 vTexSamplingCoord;

vec3 lookup(sampler2D lut, vec3 color) {
  float redCoord = color.r * (uLength - 1.0);
  float redCoordLow = clamp(floor(redCoord), 0.0, uLength - 2.0);
  float lowerY = (0.5 + redCoordLow * uLength + color.g * (uLength - 1.0)) / (uLength * uLength);
  float upperY = lowerY + 1.0 / uLength;
  float x = (0.5 + color.b * (uLength - 1.0)) / uLength;
  vec3 lowerRgb = texture2D(lut, vec2(x, lowerY)).rgb;
  vec3 upperRgb = texture2D(lut, vec2(x, upperY)).rgb;
  return mix(lowerRgb, upperRgb, redCoord - redCoordLow);
}

void main() {
  vec4 inputColor = texture2D(uTexSampler, vTexSamplingCoord);
  vec3 c = clamp(inputColor.rgb, 0.0, 1.0);
  gl_FragColor.rgb = mix(lookup(uLutA, c), lookup(uLutB, c), uMix);
  gl_FragColor.a = inputColor.a;
}
"""
    }
}
