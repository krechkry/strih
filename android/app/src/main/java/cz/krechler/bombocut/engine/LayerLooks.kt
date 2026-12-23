// The looks made for whole pictures (VHS, Dadcam, Low Quality, Lens Blur, Helios, Gaussian Blur, Invert Color, Wiggle) on a
// layer with see-through parts (iOS 1.5.2 LayerAlpha and OverlayRenderer.layer): a GIF, a cut-out, a text, a video layer.
// The look works on the layer's colors alone, opaque and bled out past the edge (so no black comes in from the see-through
// parts), and the shape goes through the look's own blurs and moves (the alpha as a gray picture): the colors are cut to
// that new shape once. The edge blurs, shifts and goes blocky with the rest and gets no dark or bright rim.
// The same passes for a video layer (with room around it) and for a text or a
// picture (GpuFX runs them on its bitmap).
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.FrameSteps
import cz.krechler.bombocut.model.LowQualityLook
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.SubjectMask
import cz.krechler.bombocut.model.WiggleFX
import kotlin.math.ceil

/** One look on a layer's picture. `pad`: the room (pixels) it needs past the picture's edge on each side. `shape`: the
 *  look's blurs and moves alone, for the layer's alpha; null: `color` takes care of the alpha itself. */
class LayerLook(val pad: Int, val color: GlEffect, val shape: GlEffect?)

object LayerLooks {
    /** The effects that are looks of the whole picture. */
    fun isLook(k: FXKind): Boolean = k.onWholeFrame && k != FXKind.cameraShake

    /** How far past the picture's edge this look reaches, in pixels, on a picture `bw` x `bh` (iOS OverlayRenderer.layer).
     *  `canvasShort`: the canvas's short side in the picture's own pixels (at its smallest zoom). */
    fun pad(fx: ClipFX, bw: Double, bh: Double, canvasShort: Double): Int {
        val short = minOf(bw, bh)
        val p = when (fx.kind) {
            FXKind.lowQuality -> {
                val q = fx.lowQualitySettings
                if (q.isOff) return 0
                // a block and the softening past the edge
                val s = LowQualityLook.workScale(q.pixelation, canvasShort)
                minOf(2 / maxOf(s, 0.001) + 3 * LowQualityLook.blurRadius(q.blur, canvasShort) + 4, short * 0.25)
            }
            FXKind.vhs -> bw * 0.05 + 4
            FXKind.dadcam -> short * 0.03 + 4
            FXKind.gaussianBlur -> minOf(fx.gaussianSettings.sigma(short), 300.0).let { if (it <= 0.3) 0.0 else it * 3 + 2 }
            FXKind.wiggle -> fx.wiggleSettings.reach(canvasShort).let { if (it <= 0.05) 0.0 else minOf(it, maxOf(bw, bh)) + 2 }
            FXKind.lensBlur, FXKind.helios -> fx.bokeh?.takeIf { !it.isOff }?.let { b ->
                // the discs reach their radius (plus the fringe and Helios's stretch) past the edge
                minOf(b.radius * short * (1 + b.fringe) * (1 + maxOf(b.stretch, 0.0)) * 1.25 + 4, short)
            } ?: 0.0
            else -> 0.0
        }
        return ceil(p.coerceIn(0.0, maxOf(bw, bh))).toInt()
    }

    /** All the looks in their order: each works on the picture with the room the ones before it added. */
    fun pads(fxs: List<ClipFX>, bw: Double, bh: Double, canvasShort: Double): List<Pair<ClipFX, Int>> {
        var w = bw; var h = bh
        return fxs.filter { isLook(it.kind) }.map { fx ->
            val p = pad(fx, w, h, canvasShort)
            w += 2 * p; h += 2 * p
            fx to p
        }
    }

    /** Where a layer's looks count from and what they need to know about it. */
    class Info(val start: Double, val key: String, val preview: Boolean,
               /** The canvas's short side in the picture's own pixels at an output time. */
               val canvasShort: (Long) -> Double,
               /** The tape's clock (VhsEffect). */
               val clock: ((Long) -> Long)? = null,
               /** Stop Motion or Slow Shutter on the layer: Wiggle jumps with it. */
               val steps: FrameSteps? = null,
               /** The subject to keep sharp (Lens Blur, Helios), its mask covering the picture without the room. */
               val mask: (SubjectMask.Kind) -> Pair<MaskTrack, (Long) -> Double>? = { null })

    /** The looks as passes. `box`: the picture without room, in pixels. */
    fun make(fxs: List<ClipFX>, bw: Double, bh: Double, short0: Double, i: Info): List<LayerLook> {
        var w = bw; var h = bh
        return pads(fxs, bw, bh, short0).mapNotNull { (fx, p) ->
            val short = minOf(w, h)
            w += 2 * p; h += 2 * p
            val look = when (fx.kind) {
                FXKind.lowQuality -> fx.lowQualitySettings.takeIf { !it.isOff }?.let { q ->
                    // blocks measured on the canvas, so a text over a clip with the same Pixelation gets blocks alike
                    LayerLook(p, LowQualityEffect(q, i.start, i.canvasShort),
                              LowQualityEffect(q.copy(colorLoss = 0.0, sharpen = 0.0, noise = 0.0), i.start, i.canvasShort))
                }
                FXKind.vhs -> LayerLook(p, VhsEffect(fx.vhsSettings, i.start, whole = false, clock = i.clock),
                                        VhsEffect(fx.vhsSettings, i.start, shapeOnly = true, whole = false))
                FXKind.dadcam -> LayerLook(p, DadcamEffect(fx.dadcamSettings, i.start), DadcamEffect(fx.dadcamSettings, i.start, shapeOnly = true))
                FXKind.gaussianBlur -> minOf(fx.gaussianSettings.sigma(short), 300.0).takeIf { it > 0.3 }?.let { s ->
                    LayerLook(p, GaussianBlurEffect(fx.gaussianSettings, s), GaussianBlurEffect(fx.gaussianSettings, s)) }
                FXKind.invertColor -> LayerLook(p, InvertColorEffect(fx.invertSettings), null)
                FXKind.wiggle -> LayerLook(p, WiggleEffect(fx.wiggleSettings, i.start, i.key, free = true, short = i.canvasShort, steps = i.steps), null)
                FXKind.lensBlur, FXKind.helios -> fx.bokeh?.takeIf { !it.isOff }?.let { b ->
                    // the radius is a part of the short side: given for the bigger room the same in pixels
                    val r = b.copy(radius = b.radius * short / (short + 2 * p))
                    val m = b.subject?.let { i.mask(it.maskKind) }
                    val fit = bw / w to bh / h
                    LayerLook(p, BokehEffect(r, i.preview, m, fit), BokehEffect(r, i.preview, m, fit, shape = true))
                }
                else -> null
            }
            look
        }
    }

    /** The smallest zoom the layer is ever at (its keyframes and its own), for the room its looks need. */
    fun smallestZoom(o: Overlay): Double =
        (o.keys.map { kotlin.math.abs(it.transform.scale) } + kotlin.math.abs(o.transform.scale)).filter { it > 0.01 }.minOrNull() ?: 1.0

    fun wiggleKey(o: Overlay): String = WiggleFX.key("layer", o.id)
}

/** One look on the middle `roomW` x `roomH` of the frame (the layer's picture with its room), the rest stays empty. */
class LayerLookEffect(private val look: LayerLook, private val roomW: Int, private val roomH: Int) : GlEffect {
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram =
        Program(useHdr, look.color.toGlShaderProgram(context, useHdr) as BaseGlShaderProgram,
                look.shape?.toGlShaderProgram(context, useHdr) as BaseGlShaderProgram?)

    private inner class Program(useHdr: Boolean, val color: BaseGlShaderProgram, val shape: BaseGlShaderProgram?) : BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private var w = 0; private var h = 0; private var rw = 0; private var rh = 0

        override fun configure(inputWidth: Int, inputHeight: Int): Size {
            w = inputWidth; h = inputHeight
            // the same middle, whole pixels
            rw = maxOf(2, w - 2 * maxOf(0, (w - roomW) / 2)); rh = maxOf(2, h - 2 * maxOf(0, (h - roomH) / 2))
            color.configure(rw, rh); shape?.configure(rw, rh)
            return Size(w, h)
        }

        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val out = gl.bound()
            val room = floatArrayOf(rw.toFloat() / w, rh.toFloat() / h)
            var own = inputTexId
            if (rw != w || rh != h) {
                val cut = gl.target("ll.room", rw, rh)
                gl.pass(CUT, inputTexId, cut) { it.setFloatsUniform("uRoom", room) }
                own = cut.tex
            }
            fun run(p: BaseGlShaderProgram, src: Int, name: String): Int {
                val t = gl.target(name, rw, rh)
                gl.focus(t.fbo, rw, rh)
                p.drawFrame(src, presentationTimeUs)
                return t.tex
            }
            if (shape == null) {
                val done = run(color, own, "ll.color")
                gl.focus(out, w, h)
                gl.pass(PUT, done, null) { it.setFloatsUniform("uRoom", room) }
                return
            }
            // the colors carried out past the edge: a near reach over a wide one, black past both
            val reach = maxOf(look.pad, 4)
            val near = gl.wideBlur(own, rw, rh, reach * 0.35, "ll.near") ?: own
            val wide = gl.wideBlur(own, rw, rh, reach * 1.5, "ll.wide") ?: own
            val bled = gl.target("ll.bled", rw, rh)
            gl.pass(BLED, own, bled) { it.setSamplerTexIdUniform("uNear", near, 1); it.setSamplerTexIdUniform("uWide", wide, 2) }
            clear()
            val matte = gl.target("ll.matte", rw, rh)
            gl.pass(MATTE, own, matte)
            val c = run(color, bled.tex, "ll.color")
            val m = run(shape, matte.tex, "ll.shape")
            gl.focus(out, w, h)
            gl.pass(JOIN, c, null) { it.setSamplerTexIdUniform("uShape", m, 1); it.setFloatsUniform("uRoom", room) }
            clear()
        }

        private fun clear() {
            android.opengl.GLES20.glActiveTexture(android.opengl.GLES20.GL_TEXTURE2)
            android.opengl.GLES20.glBindTexture(android.opengl.GLES20.GL_TEXTURE_2D, 0)
            GlTidy.secondTexture()
        }

        override fun release() { super.release(); gl.release(); color.release(); shape?.release() }
    }

    private companion object {
        const val CUT = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uRoom;
            varying vec2 vUv;
            void main() { gl_FragColor = texture2D(uTex, (vUv - 0.5) * uRoom + 0.5); }"""
        const val PUT = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uRoom;
            varying vec2 vUv;
            void main() {
              vec2 p = (vUv - 0.5) / uRoom + 0.5;
              gl_FragColor = (p.x < 0.0 || p.y < 0.0 || p.x > 1.0 || p.y > 1.0) ? vec4(0.0) : texture2D(uTex, p);
            }"""
        const val BLED = """
            precision highp float;
            uniform sampler2D uTex, uNear, uWide;
            varying vec2 vUv;
            vec4 own(vec4 c) { return vec4(c.rgb / max(c.a, 0.004), smoothstep(0.004, 0.02, c.a)); }
            void main() {
              vec4 c = texture2D(uTex, vUv);
              vec4 n = own(texture2D(uNear, vUv)), w = own(texture2D(uWide, vUv));
              vec3 past = mix(w.rgb * w.a, n.rgb, n.a);
              gl_FragColor = vec4(clamp(c.rgb + past * (1.0 - c.a), 0.0, 1.0), 1.0);
            }"""
        const val MATTE = """
            precision highp float;
            uniform sampler2D uTex;
            varying vec2 vUv;
            void main() { gl_FragColor = vec4(vec3(texture2D(uTex, vUv).a), 1.0); }"""
        // (a look that moves red and blue apart: the edge of all three)
        const val JOIN = """
            precision highp float;
            uniform sampler2D uTex, uShape;
            uniform vec2 uRoom;
            varying vec2 vUv;
            void main() {
              vec2 p = (vUv - 0.5) / uRoom + 0.5;
              if (p.x < 0.0 || p.y < 0.0 || p.x > 1.0 || p.y > 1.0) { gl_FragColor = vec4(0.0); return; }
              vec3 m = texture2D(uShape, p).rgb;
              float a = clamp(max(m.r, max(m.g, m.b)), 0.0, 1.0);
              gl_FragColor = vec4(clamp(texture2D(uTex, p).rgb, 0.0, 1.0) * a, a);
            }"""
    }
}
