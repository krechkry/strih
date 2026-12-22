// The effects of a clip or video layer as GL passes, in their order (iOS 1.5 13: effects stack). Censor on the upright
// footage; Dadcam, Low Quality and the lens blurs on the picture; the shadows and VHS are placed by CompositionBuilder.
// Also the subject masks the effects need (Use subject, Cenzurovat lidi), worked out by SubjectMasks like a Mask's.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import androidx.media3.common.Effect
import androidx.media3.effect.GlEffect
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SubjectMask
import cz.krechler.bombocut.model.WiggleFX

object FXChain {
    /** A clip's source time at an output time (microseconds). */
    fun clipSource(c: Clip, start: Double): (Long) -> Double {
        val rt = c.retime
        return { us -> rt.source((us / 1_000_000.0 - start).coerceIn(0.0, c.duration)) }
    }

    fun layerSource(o: Overlay): (Long) -> Double = { us -> o.sourceTime(us / 1_000_000.0) }

    fun censors(fxs: List<ClipFX>, file: String?, source: (Long) -> Double, people: MaskTrack?): Array<Effect?> =
        fxs.mapNotNull { it.censorRendered }.filter { !it.coversNothing || it.eyes }
            .map { CensorEffect(it, file, source, if (it.people) people else null) }.toTypedArray()

    /** Dadcam, Low Quality, Lens Blur and Helios in their order. */
    fun pictures(fxs: List<ClipFX>, start: Double, preview: Boolean, source: (Long) -> Double,
                 mask: (SubjectMask.Kind) -> MaskTrack?, owner: java.util.UUID = java.util.UUID(0, 0)): Array<Effect?> = fxs.mapNotNull { f ->
        when (f.kind) {
            FXKind.dadcam -> DadcamEffect(f.dadcamSettings, start)
            FXKind.gaussianBlur -> GaussianBlurEffect(f.gaussianSettings)
            FXKind.invertColor -> InvertColorEffect(f.invertSettings)
            FXKind.wiggle -> WiggleEffect(f.wiggleSettings, start, WiggleFX.key("clip", owner))
            FXKind.lowQuality -> f.lowQualitySettings.takeIf { !it.isOff }?.let { LowQualityEffect(it, start) }
            FXKind.lensBlur, FXKind.helios -> f.bokeh?.takeIf { !it.isOff }?.let { b ->
                BokehEffect(b, preview, b.subject?.let { k -> mask(k.maskKind)?.let { it to source } })
            }
            else -> null
        }
    }.toTypedArray()

    /** What a clip's effects need masked: the kinds of subject (Use subject, Cenzurovat lidi). */
    fun maskKinds(fxs: List<ClipFX>): Set<SubjectMask.Kind> = fxs.mapNotNull { f ->
        f.bokeh?.subject?.maskKind ?: f.censorRendered?.takeIf { it.people && !it.coversWhole }?.let { SubjectMask.Kind.person }
    }.toSet()

    fun clipMaskSource(c: Clip, kind: SubjectMask.Kind): MaskSource? =
        if (c.still) maskSourceOf(c.mediaFile, SubjectMask(kind), 0.0, 0.0, false) else MaskSource(c.mediaFile, kind, c.inPoint, c.outPoint)

    fun layerMaskSource(o: Overlay, kind: SubjectMask.Kind): MaskSource? = when (val k = o.kind) {
        is OverlayKind.Image -> SubjectMasks.pictureSource(k.file, SubjectMask(kind))
        is OverlayKind.Video -> { val a = o.sourceTime(o.start); val b = o.sourceTime(o.end); MaskSource(k.file, kind, minOf(a, b), maxOf(a, b)) }
        else -> null
    }

    fun clipMask(c: Clip, kind: SubjectMask.Kind): MaskTrack? = SubjectMasks.track(clipMaskSource(c, kind))
    fun clipPeople(c: Clip): MaskTrack? = if (kind(c.fxs)) clipMask(c, SubjectMask.Kind.person) else null
    fun layerMask(o: Overlay, kind: SubjectMask.Kind): MaskTrack? = SubjectMasks.track(layerMaskSource(o, kind))
    fun layerPeople(o: Overlay): MaskTrack? = if (kind(o.shownFXs)) layerMask(o, SubjectMask.Kind.person) else null
    private fun kind(fxs: List<ClipFX>) = fxs.any { it.censorRendered?.people == true }

    /** Every mask the project's effects need. */
    fun maskSources(p: Project): List<MaskSource> =
        p.clips.flatMap { listOf(it) + (it.stack ?: emptyList()) }.filter { !it.isOff }.flatMap { c -> maskKinds(c.fxs).mapNotNull { clipMaskSource(c, it) } } +
            p.overlays.filter { !it.isOff }.flatMap { o -> maskKinds(o.shownFXs).mapNotNull { layerMaskSource(o, it) } }
}

/** An effect that plays only while `amount` (0...1 at an output time) is above 0, mixed by it (an adjustment layer's
 *  effects follow the layer's time, opacity and way in / out, iOS 1.5 24). */
class TimedFX(private val inner: GlEffect, private val amount: (Long) -> Double) : GlEffect {
    override fun toGlShaderProgram(context: android.content.Context, useHdr: Boolean): androidx.media3.effect.GlShaderProgram =
        Program(useHdr, inner.toGlShaderProgram(context, useHdr) as androidx.media3.effect.BaseGlShaderProgram, amount)

    private class Program(useHdr: Boolean, val inner: androidx.media3.effect.BaseGlShaderProgram, val amount: (Long) -> Double) :
        androidx.media3.effect.BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private var w = 0; private var h = 0
        override fun configure(inputWidth: Int, inputHeight: Int): androidx.media3.common.util.Size {
            w = inputWidth; h = inputHeight
            inner.configure(inputWidth, inputHeight)
            return androidx.media3.common.util.Size(w, h)
        }
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val a = amount(presentationTimeUs).coerceIn(0.0, 1.0)
            when {
                a <= 0.001 -> gl.pass(COPY, inputTexId, null)
                a >= 0.999 -> inner.drawFrame(inputTexId, presentationTimeUs)
                else -> {
                    val out = gl.bound()
                    val t = gl.target("timed", w, h)
                    gl.focus(t.fbo, w, h)
                    inner.drawFrame(inputTexId, presentationTimeUs)
                    gl.focus(out, w, h)
                    gl.pass(MIX, inputTexId, null) { g -> g.setSamplerTexIdUniform("uFx", t.tex, 1); g.setFloatUniform("uAmount", a.toFloat()) }
                    GlTidy.secondTexture()
                }
            }
        }
        override fun release() { super.release(); inner.release(); gl.release() }
    }

    companion object {
        private const val COPY = """
            precision highp float;
            uniform sampler2D uTex;
            varying vec2 vUv;
            void main() { gl_FragColor = texture2D(uTex, vUv); }"""
        private const val MIX = """
            precision highp float;
            uniform sampler2D uTex, uFx;
            uniform float uAmount;
            varying vec2 vUv;
            void main() { gl_FragColor = mix(texture2D(uTex, vUv), texture2D(uFx, vUv), uAmount); }"""
    }
}

/** Camera Shake on a finished frame (an adjustment layer or a Stack, iOS 1.5 24 FXRenderer.wholeFrame): the whole
 *  picture moved, turned and (Hide edges) zoomed the way ShakeMotion says, counted from `start`. */
class ShakeFrame(private val s: cz.krechler.bombocut.model.CameraShakeFX, private val start: Double) : GlEffect {
    override fun toGlShaderProgram(context: android.content.Context, useHdr: Boolean): androidx.media3.effect.GlShaderProgram = Program(useHdr, s, start)

    private class Program(useHdr: Boolean, val s: cz.krechler.bombocut.model.CameraShakeFX, val start: Double) :
        androidx.media3.effect.BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private var w = 0; private var h = 0
        override fun configure(inputWidth: Int, inputHeight: Int): androidx.media3.common.util.Size {
            w = inputWidth; h = inputHeight; return androidx.media3.common.util.Size(w, h)
        }
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val o = cz.krechler.bombocut.model.ShakeMotion.offset(s, maxOf(0.0, presentationTimeUs / 1e6 - start))
            val z = cz.krechler.bombocut.model.ShakeMotion.zoom(s, w.toDouble() / maxOf(h, 1))
            gl.pass(SHAKE, inputTexId, null) { g ->
                g.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
                g.setFloatsUniform("uMove", floatArrayOf((o.x * w).toFloat(), (-o.y * h).toFloat(), o.rotation.toFloat(), z.toFloat()))
            }
        }
        override fun release() { super.release(); gl.release() }
    }

    companion object {
        private const val SHAKE = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uSize;
            uniform vec4 uMove;
            varying vec2 vUv;
            void main() {
              vec2 c = uSize * 0.5;
              vec2 p = vUv * uSize - c - uMove.xy;
              float r = uMove.z;
              vec2 q = vec2(p.x * cos(r) - p.y * sin(r), p.x * sin(r) + p.y * cos(r)) / uMove.w + c;
              vec2 uv = q / uSize;
              gl_FragColor = (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) ? vec4(0.0) : texture2D(uTex, uv);
            }"""
    }
}

/** The effects that work on a finished frame, in their order (iOS 1.5 24): an adjustment layer's or a Stack's. */
object WholeFrame {
    fun effects(fxs: List<ClipFX>, start: Double, preview: Boolean, w: Int, h: Int, withText: Boolean): List<androidx.media3.common.Effect> =
        fxs.filter { it.kind.onWholeFrame }.flatMap<ClipFX, androidx.media3.common.Effect> { f ->
            when (f.kind) {
                FXKind.cameraShake -> listOf(ShakeFrame(f.shakeSettings, start))
                FXKind.vhs -> listOf(VhsEffect(f.vhsSettings, start))
                FXKind.dadcam -> listOf(DadcamEffect(f.dadcamSettings, start))
                FXKind.gaussianBlur -> listOf(GaussianBlurEffect(f.gaussianSettings))
                FXKind.invertColor -> listOf(InvertColorEffect(f.invertSettings))
                FXKind.lowQuality -> f.lowQualitySettings.takeIf { !it.isOff }?.let { listOf(LowQualityEffect(it, start)) } ?: emptyList()
                FXKind.lensBlur, FXKind.helios -> f.bokeh?.takeIf { !it.isOff }?.let { listOf(BokehEffect(it, preview)) } ?: emptyList()
                else -> emptyList()
            }
        }

    /** Every adjustment layer's effects, each playing only under the layer (its opacity and way in / out). */
    fun adjustment(p: Project, preview: Boolean, w: Int, h: Int): List<androidx.media3.common.Effect> =
        p.overlays.filter { it.kind is OverlayKind.Adjustment && !it.isOff && it.shownFXs.isNotEmpty() }.flatMap { o ->
            effects(o.shownFXs, o.start, preview, w, h, withText = false).mapNotNull { e ->
                (e as? GlEffect)?.let { TimedFX(it) { us -> AdjustmentLayer.amount(o, us / 1e6) } }
            }
        }
}

/** Camera Shake's own motion blur (iOS FXRenderer shutterTimes, the Motion blur slider): the placed, shaken picture
 *  averaged with itself where the shake puts it across the open shutter (shutter angle of a 30 fps frame). Runs after
 *  the placement; `start`: the clip's or layer's start on the timeline. */
class ShakeBlur(private val s: cz.krechler.bombocut.model.CameraShakeFX, private val start: Double, private val preview: Boolean) : GlEffect {
    override fun toGlShaderProgram(context: android.content.Context, useHdr: Boolean): androidx.media3.effect.GlShaderProgram = Program(useHdr, s, start, preview)

    private class Program(useHdr: Boolean, val s: cz.krechler.bombocut.model.CameraShakeFX, val start: Double, val preview: Boolean) :
        androidx.media3.effect.BaseGlShaderProgram(useHdr, 1) {
        private val gl = GlPasses(useHdr)
        private var w = 0; private var h = 0
        override fun configure(inputWidth: Int, inputHeight: Int): androidx.media3.common.util.Size {
            w = inputWidth; h = inputHeight; return androidx.media3.common.util.Size(w, h)
        }
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) {
            val local = maxOf(0.0, presentationTimeUs / 1e6 - start)
            val open = (1.0 / 30) * s.shutter.coerceIn(0.0, 360.0) / 360
            val now = cz.krechler.bombocut.model.ShakeMotion.offset(s, local)
            val n = if (open < 0.0001) 1 else if (preview) 8 else 16
            // each sample's move from where the picture is now (canvas pixels, y up; radians)
            val moves = FloatArray(4 * 16)
            for (k in 0 until n) {
                val tk = if (n == 1) local else local - open / 2 + open * k / (n - 1)
                val o = cz.krechler.bombocut.model.ShakeMotion.offset(s, maxOf(0.0, tk))
                moves[4 * k] = ((o.x - now.x) * w).toFloat(); moves[4 * k + 1] = (-(o.y - now.y) * h).toFloat()
                moves[4 * k + 2] = (o.rotation - now.rotation).toFloat()
            }
            gl.pass(BLUR, inputTexId, null, late = { g ->
                android.opengl.GLES20.glUniform4fv(g.getUniformLocation("uMove[0]"), 16, moves, 0)
            }) { g ->
                g.setFloatsUniform("uSize", floatArrayOf(w.toFloat(), h.toFloat()))
                g.setFloatUniform("uN", n.toFloat())
            }
        }
        override fun release() { super.release(); gl.release() }
    }

    companion object {
        private const val BLUR = """
            precision highp float;
            uniform sampler2D uTex;
            uniform vec2 uSize;
            uniform vec4 uMove[16];
            uniform float uN;
            varying vec2 vUv;
            void main() {
              vec2 c = uSize * 0.5;
              vec2 p = vUv * uSize;
              vec4 acc = vec4(0.0);
              for (int k = 0; k < 16; k++) {
                if (float(k) >= uN) break;
                vec4 m = uMove[k];
                vec2 q = p - c - m.xy;
                float r = m.z;
                q = vec2(q.x * cos(r) - q.y * sin(r), q.x * sin(r) + q.y * cos(r)) + c;
                vec2 uv = q / uSize;
                acc += (uv.x < 0.0 || uv.y < 0.0 || uv.x > 1.0 || uv.y > 1.0) ? vec4(0.0) : texture2D(uTex, uv);
              }
              gl_FragColor = acc / uN;
            }"""
    }
}
