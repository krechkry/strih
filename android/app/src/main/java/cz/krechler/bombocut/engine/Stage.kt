// The Stage: the whole picture put together the way the iPhone's compositor does it (iOS FrameCompositor). Every frame
// starts from the clips' and video layers' own frames (Taps) and goes through the same steps in the same order: a clip
// placed, its shadows, its Mask with what stands behind the subject, its film effects and looks, its Stack's layer with
// the Stack's own layers on it, the transition, the layers and the captions. One composition effect in GL, the same one
// in the preview and in the export.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import android.content.Context
import androidx.media3.common.util.Size
import androidx.media3.effect.BaseGlShaderProgram
import androidx.media3.effect.GlEffect
import androidx.media3.effect.GlShaderProgram
import cz.krechler.bombocut.model.BlurDirection
import cz.krechler.bombocut.model.ChromaKey
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.ClipStack
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.CutTransition
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.FilterEffects
import cz.krechler.bombocut.model.FrameSteps
import cz.krechler.bombocut.model.MaskMath
import cz.krechler.bombocut.model.MotionAnim
import cz.krechler.bombocut.model.Place
import cz.krechler.bombocut.model.Pose
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.ShakeMotion
import cz.krechler.bombocut.model.StabCurve
import cz.krechler.bombocut.model.SubjectMask
import cz.krechler.bombocut.model.TrackCurve
import cz.krechler.bombocut.model.WiggleFX
import cz.krechler.bombocut.model.first
import cz.krechler.bombocut.model.shake
import cz.krechler.bombocut.model.steps
import java.util.IdentityHashMap
import java.util.UUID
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.ln
import kotlin.math.max
import kotlin.math.min

internal typealias Tex = GlPasses.Target

class Stage(private val fixed: Project, private val placed: List<CompositionBuilder.Placed>, private val W: Int, private val H: Int,
            private val live: Boolean, private val mask: MaskOut, val store: StageStore, private val fps: Double? = null,
            /** Two rolls and video layers (one stream of frames), or the clips one after another (a stream each). */
            private val blends: Boolean = true) : GlEffect {
    /** The preview draws every frame that comes; an export draws its own even row of frames (FrameGrid). */
    override fun toGlShaderProgram(context: Context, useHdr: Boolean): GlShaderProgram =
        if (live || fps == null) Program(context, useHdr)
        else FrameGrid(W, H, useHdr, fps, store, { us -> endOf(us) }) { us -> draw(context, useHdr, us) }

    /** Where the frames that came by `us` run out: at the end of the video, on one roll at the end of the clip playing. */
    private fun endOf(us: Long): Double {
        val all = placed.maxOf { it.end }
        return if (blends) all else placed.firstOrNull { it.end > us / 1e6 + 0.001 }?.end ?: all
    }

    // the preview (PreviewGraph): the rows it has (the rolls, then the video layers), whose frames lead at a moment
    val width get() = W
    val height get() = H
    private val rolls = placed.map { it.roll }.distinct().sorted()
    val rows = rolls.size + if (blends) CompositionBuilder.videoLayers(fixed).size else 0
    /** How many of them are the rolls. */
    val clipRows get() = rolls.size
    fun leads(us: Long): Int = rolls.indexOf((placed.firstOrNull { it.end > us / 1e6 + CompositionBuilder.EARLY } ?: placed.last()).roll)

    /** The moment `us` onto the bound surface of w x h. */
    fun drawNow(context: Context, us: Long, w: Int, h: Int) = draw(context, false, us, w, h)

    /** One frame into whatever framebuffer is bound. */
    private fun draw(context: Context, hdr: Boolean, us: Long, w: Int = W, h: Int = H) {
        val out = IntArray(1).also { android.opengl.GLES20.glGetIntegerv(android.opengl.GLES20.GL_FRAMEBUFFER_BINDING, it, 0) }[0]
        // a 4K frame of half floats takes 66 MB, a phone with little memory keeps to plain ones
        val tools = store.tools(context, hdr || W * H < 5_000_000 || PowerSaver.memory > 7_000_000_000, hdr)
        val r = tools.renderer(W, H, live) { StageRenderer(tools, store.taps, W, H, live, context) }
        r.frameTime = 1 / (fps ?: 30.0).coerceAtLeast(1.0)
        val (now, clips) = if (live) LiveLayers.on(fixed, placed) else fixed to placed
        val img = r.frame(fixed, now, clips, us, mask)
        tools.gl.focus(out, w, h)
        tools.gl.pass(if (hdr) Ink.TO_LIGHT else GlPasses.COPY, img.tex, null)
        r.frameDone()
    }

    private inner class Program(private val context: Context, private val hdr: Boolean) : BaseGlShaderProgram(hdr, 1) {
        init { store.enter() }
        override fun configure(inputWidth: Int, inputHeight: Int) = Size(W, H)
        override fun drawFrame(inputTexId: Int, presentationTimeUs: Long) = draw(context, hdr, presentationTimeUs)
        override fun release() { super.release(); store.leave() }
    }
}

/** Draws frames; keeps what a frame can use from the one before (finished layers, held frames, found faces). */
class StageRenderer(val tools: StageStore.Tools, val taps: Taps, val W: Int, val H: Int, val live: Boolean, val context: Context) {
    val d = StageDraw(tools, W, H)
    val gl get() = tools.gl
    val aspect = W.toDouble() / H
    private val layers = StageLayers(this)
    private val cuts = StageCuts(this)

    /** How far apart the video's frames are (a look that lasts exactly one). */
    var frameTime = 1.0 / 30

    // the frame being drawn
    var t = 0.0; private set
    var us = 0L; private set
    lateinit var p: Project; private set
    private var masked = false
    /** The color behind the picture, in the Stage's numbers. */
    val bg: List<Double> get() = p.background?.takeIf { it.size == 3 }?.let { c -> Ink.rgb(c[0], c[1], c[2], tools.hdr).map { it.toDouble() } } ?: listOf(0.0, 0.0, 0.0)

    /** A clip as it was just placed: where its picture went, for a Stack's Mask found on the clip's own footage. */
    private class Shown(val c: Clip, val srcT: Double, val pic: Pic, val map: DoubleArray?)
    private val shown = ArrayList<Shown>()
    private var maskOut = MaskOut.none
    private var last: Project? = null

    /** The iPhone's clock: times are whole 600ths of a second, and so are the ends of the clips. The very same number
     *  decides the same way at an exact moment (the middle of a cut, the frame of a glitch). */
    private fun tick(x: Double): Double { val k = Math.round(x * 600); return if (abs(x * 600 - k) < 0.02) k / 600.0 else x }

    fun frame(fixed: Project, now: Project, placed: List<CompositionBuilder.Placed>, us: Long, out: MaskOut): Tex {
        this.us = us; t = tick(us / 1_000_000.0); p = now; maskOut = out
        // the preview's cuts are up to a millisecond early (onWholeMs): a clip's first frame is at its start
        if (live) placed.firstOrNull { it.start > t && it.start - t < CompositionBuilder.EARLY }?.let { t = it.start }
        if (last !== now) { layers.projectChanged(); last = now }
        shown.clear(); masked = false
        var img = clips(placed)
        img = layers.draw(img, behindOnly = if (masked) false else null)
        if (out == MaskOut.none) img = layers.captions(img, behindOnly = if (masked) false else null)
        taps.drawn(us)
        val over = HashSet<Any>()
        for (q in placed) if (q.end < t - 0.3) over.add(q.clip.id)
        for (o in now.overlays) if (o.end < t - 0.3) over.add(o.id)
        if (over.isNotEmpty()) taps.keepOnly { it !in over }
        return img
    }

    fun frameDone() {
        d.frameDone(); layers.frameDone(); tools.bitmaps.frameDone(); tools.host.frameDone(); tools.pool.frameDone()
    }

    fun release() { layers.release(); d.release() }

    fun background(): Tex = d.clear(r = bg[0], g = bg[1], b = bg[2], a = 1.0)

    // MARK: Clips and transitions

    private fun clips(placed: List<CompositionBuilder.Placed>): Tex {
        val into = placed.firstOrNull { it.window > 0.001 && it.k > 0 && t >= it.start - 1e-6 && t < it.start + it.window }
        val cut = into?.clip?.cut
        if (into == null || cut == null) {
            val q = placed.lastOrNull { t >= it.start - 1e-6 } ?: placed.first()
            return clip(q)
        }
        val out = placed[into.k - 1]
        // both in the same Stack: the transition plays inside it, the Stack's layer goes on the result
        val shared = p.stack(into.clip.id)?.takeIf { it.id == p.stack(out.clip.id)?.id }
        var bothMasked = false
        val a = clip(out, withStack = shared == null); bothMasked = bothMasked || masked; masked = false
        val b = clip(into, withStack = shared == null); masked = masked || bothMasked
        val img = transition(cut, a, b, into)
        d.done(a, b)
        val st = shared?.takeIf { it.hasLayer } ?: return img
        return stackLayer(img, st, transparent = false)
    }

    private fun transition(cut: CutTransition, out: Tex, into: Tex, q: CompositionBuilder.Placed): Tex {
        val from = Math.round(q.start * 600)
        val local = t - from / 600.0; val length = (Math.round((q.start + q.window) * 600) - from) / 600.0
        cut.style?.let { return cuts.draw(it, out, into, local, length, q) }
        if (cut.moves && cut.shutterAngle > 1) {
            val times = Place.shutterTimes(local, cut.shutterAngle, live) { a, b ->
                val (o0, i0) = cut.poses(a, length); val (o1, i1) = cut.poses(b, length)
                max(posePixels(o0, o1), posePixels(i0, i1))
            }
            return both(out, into, times.map { cut.poses(it, length) })
        }
        return both(out, into, listOf(cut.poses(local, length)))
    }

    private fun posePixels(a: Pose, b: Pose): Double =
        if (a.opacity <= 0 || b.opacity <= 0) 0.0
        else hypot((b.dx - a.dx) * W, (b.dy - a.dy) * H) + abs(ln(max(b.scale, 1e-4) / max(a.scale, 1e-4))) * hypot(W.toDouble(), H.toDouble()) / 2

    /** Both clips in their poses over the background, the one coming in on top; several moments: averaged. */
    fun both(out: Tex, into: Tex, poses: List<Pair<Pose, Pose>>): Tex {
        val parts = poses.chunked(StageShaders.MAPS)
        return d.average(parts.size, { parts[it].size }, d.canvas()) { k, to ->
            val part = parts[k]
            val o = FloatArray(StageShaders.MAPS * 4); val i = FloatArray(StageShaders.MAPS * 4)
            part.forEachIndexed { n, (a, b) ->
                for ((v, x) in listOf(o to a, i to b)) { v[4 * n] = x.dx.toFloat(); v[4 * n + 1] = x.dy.toFloat(); v[4 * n + 2] = x.scale.toFloat(); v[4 * n + 3] = x.opacity.toFloat() }
            }
            gl.pass(StageShaders.BOTH, out.tex, to, late = { g ->
                android.opengl.GLES20.glUniform4fv(g.getUniformLocation("uOut[0]"), StageShaders.MAPS, o, 0)
                android.opengl.GLES20.glUniform4fv(g.getUniformLocation("uIn[0]"), StageShaders.MAPS, i, 0)
            }) { g ->
                g.setSamplerTexIdUniform("uB", into.tex, 1); g.setFloatUniform("uN", part.size.toFloat())
                g.setFloatsUniform("uBg", floatArrayOf(bg[0].toFloat(), bg[1].toFloat(), bg[2].toFloat()))
                g.setFloatsUniform("uSize", floatArrayOf(W.toFloat(), H.toFloat()))
            }
        }
    }

    // curves worked out once for each measured path
    private val stabs = IdentityHashMap<Any, StabCurve?>()
    private val tracks = IdentityHashMap<Any, TrackCurve?>()
    fun stab(s: cz.krechler.bombocut.model.Stabilization?, aspect: Double): StabCurve? {
        s ?: return null
        if (stabs.size > 64) stabs.clear()
        return stabs.getOrPut(s) { s.curve(aspect) }
    }
    fun track(k: cz.krechler.bombocut.model.Tracking?): TrackCurve? {
        k ?: return null
        if (tracks.size > 64) tracks.clear()
        return tracks.getOrPut(k) { k.curve() }
    }

    /** Where a clip's picture (w x h pixels) goes at a moment. */
    private inner class ClipPlace(val q: CompositionBuilder.Placed, val w: Double, val h: Double) {
        val c = q.clip
        val length = max(c.duration - q.head - q.tail, 0.01)
        val shake = c.fxs.shake?.takeIf { it.intensity > 0.001 }
        val editing = live && KeyView.cropping == c.id
        val desqueeze = c.desqueeze ?: 1.0
        val fit = Place.fit(w, h, W.toDouble(), H.toDouble(), c.fill, desqueeze)
        private val stabCurve = stab(c.stabilization, w / h)
        private val trackCurve = track(c.tracking)
        fun src(u: Double) = c.retime.source(u.coerceIn(0.0, c.duration))
        /** Its Stabilize at a source second, on its own picture; null without a measured path. */
        fun steady(srcT: Double): DoubleArray? = stabCurve?.pose(srcT)?.let { Place.stab(it, w, h) }

        /** Its placement `u` seconds after its first frame (the handle of a transition counted). */
        fun transform(u: Double, shaken: Boolean = true): ClipTransform {
            if (editing) return ClipTransform()
            var tr = c.look(src(u)).transform
            val l = u - q.head
            if (c.duration > 0.01 && !(live && KeyView.framing == c.id)) c.autoZoom?.let { tr = it.apply(tr, (l / length).coerceIn(0.0, 1.0)) }
            c.spinPlan?.let { tr = it.apply(tr, l) }
            if (shaken && shake != null) tr = ShakeMotion.shaken(tr, shake, l, aspect)
            return tr
        }

        fun map(u: Double, tr: ClipTransform = transform(u)): DoubleArray? {
            val s = src(u)
            val crop = c.cropAt(s)
            return Place.placed(w, h, fit, tr, W.toDouble(), H.toDouble(), crop?.flipX == true, crop?.flipY == true, desqueeze,
                                stab = stabCurve?.pose(s), follow = if (editing) null else trackCurve?.follow(s),
                                anim = if (c.anim.isNone || editing) null else c.anim.pose(u - q.head, length))?.map
        }
    }

    /** One clip on the full frame over the background: iOS clipImage. */
    private fun clip(q: CompositionBuilder.Placed, withStack: Boolean = true): Tex {
        val c = q.clip
        val stack = p.stack(c.id)?.takeIf { it.hasLayer }
        // disabled: its place on the timeline shows the background, nothing of the clip
        val slot = if (c.isOff) null else taps.at(c.id, us)
        if (slot == null) { val b = background(); return if (withStack && stack != null && !c.isOff) stackLayer(b, stack, false) else b }
        val steps = c.fxs.steps
        val u = (steps?.held(t - q.start) ?: (t - q.start)).coerceIn(0.0, c.duration)
        val at = ClipPlace(q, slot.srcW.toDouble(), slot.srcH.toDouble())
        val srcT = at.src(u); val local = u - q.head
        val look = c.look(srcT)
        val steady = at.steady(srcT)
        val pic = Pic(footage(c, slot.target, look, srcT, at, steady), at.w, at.h)
        val shake = at.shake
        val now = at.map(u)
        val maps: List<DoubleArray?> = when {
            shake != null && shake.shutter > 1 && !at.editing ->
                Place.shutterTimes(u, shake.shutter, live) { a, b -> Place.moved(at.transform(a), at.transform(b), W.toDouble(), H.toDouble()) }.map { at.map(it) }
            steps != null && steps.open > 0.0001 && !at.editing -> {
                // Slow Shutter: the clip's own moves smeared across the exposure (only when something moves)
                val all = steps.shutterTimes(t - q.start, FrameSteps.samples(live)).map { it.coerceIn(0.0, c.duration) }.map { at.map(it) }
                if (all.all { m -> m != null && all[0] != null && m.indices.all { abs(m[it] - all[0]!![it]) < 1e-7 } }) listOf(now) else all
            }
            else -> listOf(now)
        }
        // (a mask is found on the footage as it was shot: steadied first, then placed)
        shown.add(Shown(c, srcT, pic, now?.let { if (steady == null) it else Place.then(steady, it) }))
        fun steadied(mask: Tex): Tex = if (steady == null) mask else d.place(Pic(mask, pic.w, pic.h), listOf(steady), to = tools.pool.get(mask.w, mask.h), aw = pic.w, ah = pic.h)
        val drawn = maps.filterNotNull()
        val matte = KeyView.showMatte(c.id, live)
        val m = c.mask; val track = m?.let { SubjectMasks.track(c) }
        var img = if (drawn.isEmpty()) d.clear() else d.place(pic, drawn, alpha = drawn.size.toDouble() / maps.size)
        val contact = c.fxs.first(FXKind.contactShadow)?.contactSettings
        if (!matte && drawn.isNotEmpty()) for (f in c.fxs) when (f.kind) {
            FXKind.dropShadow -> img = d.dropShadow(img, pic, drawn, f.shadowSettings, look.transform.scale)
            FXKind.contactShadow -> if (track == null && now != null)
                d.contact(pic, now, f.contactSettings, still = if (c.key == null && !c.cropMoves) "c${c.id}${c.crop.hashCode()}" else null)?.let { sh ->
                    val out = d.over(sh, img); d.done(img, sh); img = out }
            else -> {}
        }
        d.done(pic.t)
        val shape = if (track != null) img else null
        val alpha = look.opacity * (if (c.anim.isNone) 1.0 else c.anim.pose(local, at.length).opacity)
        img = d.onto(bg, img, alpha)
        if (track != null && now != null) {
            // Mask: the subject over its treated background, with what stands behind the subject between them
            val maskPic = Pic(steadied(maskTexture(track, srcT, m.copy(invert = false))), pic.w, pic.h)
            val found = d.place(maskPic, drawn.ifEmpty { listOf(now) })
            var cutout = d.cut(found, shape!!)
            d.done(found, shape)
            if (m.invert) { val white = d.clear(r = 1.0, g = 1.0, b = 1.0, a = 1.0); val inv = d.cut(white, cutout, invert = true); d.done(white, cutout); cutout = inv }
            when (maskOut) {
                MaskOut.matte -> return d.cut(img, cutout, matte = true)
                MaskOut.cutout -> { val b = background(); return d.masked(b, img, cutout) }
                MaskOut.none -> {}
            }
            var back = d.behind(img, m)
            if (contact != null && !m.invert && !matte) d.contact(maskPic, now, contact)?.let { sh -> val o = d.over(back, sh); d.done(back, sh); back = o }
            back = layers.draw(back, behindOnly = true, alsoUnder = p.stack(c.id)?.id)
            back = layers.captions(back, behindOnly = true)
            val both = d.masked(back, img, cutout)
            d.done(back, img, cutout)
            img = both
            masked = true
        }
        // lens and film effects of Adjust and the filter on the finished frame
        img = canvasFX(img, FilterEffects.effects(look.effects, c.filter), "clip${c.id}")
        if (!matte) img = looks(img, c.fxs, local, "clip${c.id}", WiggleFX.key("clip", c.id), clock = RecordedDate.clock(c, { srcT }), lead = q.head) { kind ->
            now?.let { map -> FXChain.clipMask(c, kind)?.let { tr -> d.place(Pic(steadied(maskTexture(tr, srcT, SubjectMask(kind, feather = 0.15))), pic.w, pic.h), listOf(map)) } }
        }
        return if (withStack && stack != null) stackLayer(img, stack, transparent = false) else img
    }

    private val censorNow = HashMap<UUID, Double>()

    /** The clip's own picture finished, before it is placed (iOS clipImage's first steps, in its order): its key on the
     *  untouched footage, Adjust and the filter (keyframed colors move), its censors, its crop, the shake undone. */
    private fun footage(c: Clip, src: Tex, look: cz.krechler.bombocut.model.Look, srcT: Double, at: ClipPlace, steady: DoubleArray?): Tex {
        var img = key(src, c.key, c.id)
        if (!KeyView.showMatte(c.id, live)) {
            img = grade(img, look.effects, c.filter, "clip${c.id}")
            censorNow[c.id] = srcT
            c.fxs.mapNotNull { it.censorRendered }.filter { !it.coversNothing || it.eyes }.forEachIndexed { i, x ->
                val people = if (x.people) FXChain.clipPeople(c) else null
                img = host(img, "clipCensor${c.id}|$i", Triple(x, c.mediaFile, people?.let { System.identityHashCode(it) }), us) {
                    CensorEffect(x, c.mediaFile, { censorNow[c.id] ?: 0.0 }, people) }
            }
        }
        img = crop(img, c.cropAt(srcT), "clip${c.id}", KeyView.ghost(c.id, live))
        if (steady != null) {
            val n = d.place(Pic(img, at.w, at.h), listOf(steady), to = tools.pool.get(img.w, img.h), aw = at.w, ah = at.h); d.done(img); img = n
        }
        return img
    }

    /** A stored mask as a texture at a source time, refined. */
    fun maskTexture(track: MaskTrack, at: Double, m: SubjectMask): Tex {
        // painted parts don't change how it is refined
        val how = m.copy(picks = null, magic = null, blur = 0.0, dim = 0.0, desaturate = 0.0)
        return tools.bitmaps.mask(Triple(System.identityHashCode(track), Math.round(at * 1000), how), track.w, track.h) {
            MaskMath.refine(track.at(at), track.w, track.h, how)
        }
    }

    // MARK: Effects hosted from the older chain

    private val canvasNow = HashMap<Any, Effects>()

    /** Lens and film effects (texture, clarity, fringes, vignette, halation, bloom, grain) on a finished picture. */
    fun canvasFX(img: Tex, e: Effects, who: String): Tex {
        if (!e.hasCanvasFX) return img
        val key = "canvas|$who"
        if (canvasNow.size > 64) canvasNow.keys.retainAll(setOf(key))
        canvasNow[key] = e
        return host(img, key, "canvas", us) { CanvasFX(e) { canvasNow[key] ?: e } }
    }

    fun host(img: Tex, key: Any, what: Any?, us: Long, make: () -> GlEffect): Tex {
        val to = tools.pool.get(img.w, img.h)
        tools.host.run(gl, key, what, img.tex, img.w, img.h, us, to, make)
        d.done(img)
        return to
    }

    private val found = HashMap<String, Int>()
    private val clocks = HashMap<String, (Long) -> Long>()

    /** The looks of a whole frame in their order (iOS frameLooks), `local` seconds into what they are on. */
    fun looks(img0: Tex, fxs: List<ClipFX>, local: Double, who: String, wiggle: String, clock: ((Long) -> Long)? = null, lead: Double = 0.0,
              subject: (SubjectMask.Kind) -> Tex? = { null }): Tex {
        var img = img0
        val at = (local * 1_000_000).toLong()
        for (f in fxs) {
            val key = "look|$who|${f.kind}"
            when (f.kind) {
                FXKind.vhs -> {
                    if (clock != null) clocks[key] = clock else clocks.remove(key)
                    img = host(img, key, f.vhsSettings to (clock != null), at) { VhsEffect(f.vhsSettings, 0.0, clock = if (clock == null) null else { x -> clocks[key]?.invoke(x) ?: 0L }) }
                }
                FXKind.dadcam -> img = host(img, key, f.dadcamSettings, at) { DadcamEffect(f.dadcamSettings) }
                FXKind.lowQuality -> if (!f.lowQualitySettings.isOff) img = host(img, key, f.lowQualitySettings, at) { LowQualityEffect(f.lowQualitySettings) }
                FXKind.gaussianBlur -> img = host(img, key, f.gaussianSettings, at) { GaussianBlurEffect(f.gaussianSettings) }
                FXKind.invertColor -> img = host(img, key, f.invertSettings, at) { InvertColorEffect(f.invertSettings) }
                FXKind.wiggle -> img = host(img, key, listOf(f.wiggleSettings, wiggle, fxs.steps, lead), at) { WiggleEffect(f.wiggleSettings, 0.0, wiggle, steps = fxs.steps, lead = lead) }
                FXKind.lensBlur, FXKind.helios -> f.bokeh?.takeIf { !it.isOff }?.let { b ->
                    val m = b.subject?.let { subject(it.maskKind) }?.let { s -> tools.pool.get(s.w, s.h).also { gl.pass(StageShaders.FLIP, s.tex, it) } }
                    if (m != null) found[key] = m.tex
                    img = host(img, key, b to (m != null), at) { BokehEffect(b, live, found = if (m == null) null else { -> found[key]!! }) }
                }
                else -> {}
            }
        }
        return img
    }

    private val crops = HashMap<Any, CropRect>()

    /** A crop on a picture (its mirror is done where the picture is placed). */
    fun crop(img: Tex, c: CropRect?, who: Any, ghost: Float): Tex {
        val keep = (c ?: CropRect()).copy(flipX = false, flipY = false)
        if (keep.keepsAll) return img
        val key = "crop$who"
        if (crops.size > 64) crops.clear()
        crops[key] = keep
        return host(img, key, ghost, us) { CropMask(ghost) { crops[key] ?: keep } }
    }

    fun key(img: Tex, k0: ChromaKey?, id: UUID): Tex {
        val k = KeyView.key(k0, live) ?: return img
        val matte = KeyView.showMatte(id, live)
        if (!tools.hdr) return host(img, "key$id", k to matte, us) { ChromaKeyEffect(k, matte) }
        val plain = tools.pool.get(img.w, img.h).also { gl.pass(Ink.AS_709, img.tex, it); d.done(img) }
        val keyed = host(plain, "key$id", k to matte, us) { ChromaKeyEffect(k, matte) }
        return tools.pool.get(img.w, img.h).also { gl.pass(Ink.AS_HLG, keyed.tex, it); d.done(keyed) }
    }

    fun grade(img: Tex, e: Effects, f: cz.krechler.bombocut.model.LookFilter?, who: Any): Tex {
        val out = d.grade(img, e, f, who) ?: return img
        d.done(img)
        return out
    }

    /** Adds the camera's own motion blur of a move `m` (canvas fractions a second, zoom a second): iOS transitionBlur. */
    private fun moveBlur(img: Tex, dx: Double, dy: Double, zoom: Double): Tex {
        val shutter = 1.0 / 60
        val rx = dx * W * shutter; val ry = dy * H * shutter
        val r = hypot(rx, ry); val z = abs(zoom) * shutter * hypot(W.toDouble(), H.toDouble()) / 2
        var out = img
        if (r > 0.75) {
            val k = min(r, 140.0) / r
            val to = d.canvas()
            gl.pass(StageShaders.SMEAR, out.tex, to) { it.setFloatsUniform("uSigma", floatArrayOf((rx * k / W).toFloat(), (-ry * k / H).toFloat())) }
            d.done(out); out = to
        }
        if (z > 0.75) {
            val to = d.canvas()
            gl.pass(StageShaders.ZOOM_SMEAR, out.tex, to) { it.setFloatUniform("uReach", (1 - kotlin.math.exp(-0.02 * min(z, 120.0))).toFloat()) }
            d.done(out); out = to
        }
        return out
    }

    // MARK: Stacks

    /** How fast the Stack moves at `local` (iOS stackMotion): canvas fractions and zoom, `amount` strong. */
    private fun stackMotion(s: ClipStack, transform: (Double) -> ClipTransform, local: Double, length: Double, amount: Double): Triple<Double, Double, Double> {
        val dt = 1.0 / 60
        val a0 = if (s.blurDirection == BlurDirection.forward) local else local - dt
        val a1 = if (s.blurDirection == BlurDirection.backward) local else local + dt
        val from = transform(a0.coerceIn(0.0, length)); val to = transform(a1.coerceIn(0.0, length))
        fun way(x: Double) = if (s.anim.isNone) Pose() else s.anim.pose(x, length)
        val ap = way(a0); val aq = way(a1)
        val k = amount * 2 / max(a1 - a0, 1e-6)
        return Triple((to.x - from.x + aq.dx - ap.dx) * k, (to.y - from.y + aq.dy - ap.dy) * k,
                      (ln(max(to.scale * aq.scale, 1e-6)) - ln(max(from.scale * ap.scale, 1e-6))) * k)
    }

    /**
     * A Stack's own layer (iOS stackLayer) on the picture of its clips (`transparent`: on its layers alone, over a
     * see-through canvas): the layers in it, its key, colors, crop, placement, shadows, motion blur, Mask, film effects
     * and looks.
     */
    fun stackLayer(img0: Tex, s: ClipStack, transparent: Boolean): Tex {
        val (start, end) = p.stackTime(s) ?: return img0
        val local = t - start; val length = max(end - start, 0.01)
        var img = if (transparent) img0 else layers.draw(img0, behindOnly = if (masked) false else null, under = s.id)
        val who = "stack${s.id}"
        val look = s.look(local)
        val matte = KeyView.showMatte(s.id, live)
        val editing = live && KeyView.cropping == s.id
        val shake = s.shownFXs.shake?.takeIf { it.intensity > 0.001 }
        fun transform(x: Double, shaken: Boolean = false): ClipTransform {
            if (editing) return ClipTransform()
            var tr = s.look(x).transform
            if (!(live && KeyView.framing == s.id)) s.autoZoom?.let { tr = it.apply(tr, (x / length).coerceIn(0.0, 1.0)) }
            s.spinPlan?.let { tr = it.apply(tr, x) }
            if (shaken && shake != null) tr = ShakeMotion.shaken(tr, shake, x, aspect)
            return tr
        }
        img = key(img, s.key, s.id)
        img = grade(img, look.effects, s.filter, who)
        val rect = s.cropAt(local)
        img = crop(img, if (editing) rect ?: CropRect() else rect, who, KeyView.ghost(s.id, live))
        val w = W.toDouble(); val h = H.toDouble()
        val stabPose = stab(s.stabilization, aspect)?.pose(local)
        if (stabPose != null) { val o = d.place(Pic(img, w, h), listOf(Place.stab(stabPose, w, h))); d.done(img); img = o }
        val follow = if (editing) null else track(s.tracking)?.follow(local)
        val way = if (s.anim.isNone || editing) null else s.anim.pose(local, length)
        fun map(tr: ClipTransform) = Place.placed(w, h, 1.0, tr, w, h, rect?.flipX == true, rect?.flipY == true, 1.0, stabPose, follow, way)?.map
        val now = transform(local, shaken = true)
        val maps = if (shake != null && shake.shutter > 1 && !editing)
            Place.shutterTimes(local, shake.shutter, live) { a, b -> Place.moved(transform(a, true), transform(b, true), w, h) }.map { map(transform(it, true)) }
        else listOf(map(now))
        val drawn = maps.filterNotNull()
        val pic = Pic(img, w, h)
        val still = drawn.size == 1 && maps.size == 1 && drawn[0].contentEquals(Place.identity)
        var out = if (still) img else if (drawn.isEmpty()) d.clear() else d.place(pic, drawn, alpha = drawn.size.toDouble() / maps.size)
        val mask = s.mask?.takeIf { !transparent && it.kind != SubjectMask.Kind.custom && it.kind != SubjectMask.Kind.magic }
        if (!matte && drawn.isNotEmpty()) for (f in s.shownFXs) when (f.kind) {
            FXKind.dropShadow -> { if (out === img) out = d.copy(img); out = d.dropShadow(out, pic, drawn, f.shadowSettings, now.scale) }
            FXKind.contactShadow -> if (mask == null) d.contact(pic, drawn[drawn.size / 2], f.contactSettings)?.let { sh ->
                val o = d.over(sh, out); d.done(sh); if (out !== img) d.done(out); out = o }
            else -> {}
        }
        val alpha = look.opacity * (way?.opacity ?: 1.0)
        val res = if (!transparent) { if (still && alpha > 0.9995 && s.key == null && rect?.keepsAll != false && stabPose == null) out else d.onto(bg, out, alpha) }
                  else if (alpha > 0.9995) out else { val c = d.clear(); d.over(c, out, alpha) }
        if (out !== res && out !== img) d.done(out)
        if (img !== res) d.done(img)
        out = res
        if (s.blurAmount > 0.001) { val (x, y, z) = stackMotion(s, { transform(it) }, local, length, s.blurAmount); out = moveBlur(out, x, y, z) }
        if (mask != null) drawn.getOrNull(drawn.size / 2)?.let { out = stackMask(out, s, mask, it, matte) }
        out = canvasFX(out, FilterEffects.effects(look.effects, s.filter), who)
        if (!matte) {
            val shape = if (transparent && s.shownFXs.any { it.kind.onWholeFrame && it.kind != FXKind.cameraShake }) d.copy(out) else null
            out = looks(out, s.shownFXs, local, who, WiggleFX.key("stack", s.id))
            // see-through layers: the look stays where the layers are
            if (shape != null) { val o = d.cut(d.unpremultiplied(out), shape); d.done(out, shape); out = o }
        }
        return out
    }

    /** A Stack's Mask: the subject found in the footage of its clip, placed with the clip and with the Stack. */
    private fun stackMask(img: Tex, s: ClipStack, m: SubjectMask, map: DoubleArray, matte: Boolean): Tex {
        val on = shown.lastOrNull { it.c.id in s.clipIDs && it.map != null && SubjectMasks.track(it.c.maskSource(m)) != null } ?: return img
        val track = SubjectMasks.track(on.c.maskSource(m)) ?: return img
        val pic = Pic(maskTexture(track, on.srcT, m.copy(invert = false)), on.pic.w, on.pic.h)
        // the clip's picture first onto its canvas, that canvas then placed with the Stack
        val whole = Place.then(on.map!!, map)
        var cutout = d.place(pic, listOf(whole))
        if (m.invert) { val white = d.clear(r = 1.0, g = 1.0, b = 1.0, a = 1.0); val inv = d.cut(white, cutout, invert = true); d.done(white, cutout); cutout = inv }
        var back = d.behind(img, m)
        val contact = s.shownFXs.first(FXKind.contactShadow)?.contactSettings
        if (contact != null && !m.invert && !matte) d.contact(pic, whole, contact)?.let { sh -> val o = d.over(back, sh); d.done(back, sh); back = o }
        if (!masked) {
            back = layers.draw(back, behindOnly = true, alsoUnder = s.id)
            back = layers.captions(back, behindOnly = true)
            masked = true
        }
        val both = d.masked(back, img, cutout)
        d.done(back, img, cutout)
        return both
    }

    /** What a cut style needs from the clip coming in: the subject on the canvas in its footage at `srcT` (`frozen`: the
     *  clip as its first frame shows it). Null: nobody found. */
    fun subjectOf(q: CompositionBuilder.Placed, track: MaskTrack?, srcT: Double, u: Double): Tex? {
        track ?: return null
        val raw = track.at(srcT)
        // somebody is there when the mask covers more than half a percent of the picture
        if (raw.sum() / raw.size <= 0.005f) return null
        val c = q.clip
        val a = (c.aspect ?: (16.0 / 9)) / (c.desqueeze ?: 1.0)
        val slot = taps.at(c.id, us)
        val w = slot?.srcW?.toDouble() ?: (1000 * a); val h = slot?.srcH?.toDouble() ?: 1000.0
        val map = ClipPlace(q, w, h).map(u) ?: return null
        val kind = SubjectMask(feather = 0.15)
        return d.place(Pic(maskTexture(track, srcT, kind), w, h), listOf(map))
    }
}
