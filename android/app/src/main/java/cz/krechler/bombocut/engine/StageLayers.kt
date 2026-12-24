// The layers over the clips and the captions, as the Stage draws them (iOS OverlayRenderer): texts, pictures, GIFs,
// stickers and videos all go the same way (censor, key, reframe, crop, cut-out, look, effects, placement, shadows,
// blend), adjustment layers change what is under them, a Stack of layers only is drawn as one picture.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.AdjustArea
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.CensorFX
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.FilterEffects
import cz.krechler.bombocut.model.FrameSteps
import cz.krechler.bombocut.model.MaskMath
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.Place
import cz.krechler.bombocut.model.ShakeMotion
import cz.krechler.bombocut.model.SubjectMask
import cz.krechler.bombocut.model.WiggleFX
import cz.krechler.bombocut.model.liveBars
import cz.krechler.bombocut.model.liveRegions
import cz.krechler.bombocut.model.looksForEyes
import cz.krechler.bombocut.model.looksForFaces
import cz.krechler.bombocut.model.shake
import cz.krechler.bombocut.model.shownPose
import cz.krechler.bombocut.model.stack
import cz.krechler.bombocut.model.steps
import java.util.UUID
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

class StageLayers(private val r: StageRenderer) {
    private val d get() = r.d
    private val pool get() = r.tools.pool
    private val W get() = r.W
    private val H get() = r.H
    private val sights = LiveSights(r.context, r.live)
    private var frame = 0L

    fun projectChanged() {
        // held frames and faces found before may show what changed
        for (h in holds.values) h.clear()
        holds.clear()
        sights.reset()
    }

    /** The Stack a layer plays in at the moment (its Stack draws it, under its own layer). */
    private fun member(o: Overlay): UUID? {
        val s = r.p.stack(ofLayer = o.id)?.takeIf { it.hasLayer } ?: return null
        val (a, b) = r.p.stackTime(s) ?: return null
        return if (covers(r.t, a, b)) s.id else null
    }

    /** iOS TimelineSnap.covers: on the composition's ticks (600 a second), so a layer shows on its first frame. */
    private fun covers(t: Double, a: Double, b: Double): Boolean {
        val k = Math.round(t * 600)
        return k >= Math.round(a * 600) && k < Math.round(b * 600)
    }

    /**
     * The layers active now on `base`. `behindOnly`: only the ones behind the subject (true) or not (false). `under`: the
     * picture is a Stack's clips before its layer goes on: only that Stack's own layers. `alsoUnder`: that Stack's layers
     * as well as the usual ones (a clip's own Mask inside the Stack).
     */
    fun draw(base: Tex, behindOnly: Boolean? = null, under: UUID? = null, alsoUnder: UUID? = null, skipAdjustments: Boolean = false): Tex {
        val p = r.p; val t = r.t
        var out = base
        val groups = HashSet<UUID>()
        for (o in p.overlays) {
            if (o.isOff || !covers(t, o.start, o.end)) continue
            if (behindOnly != null && o.behindSubject != behindOnly) continue
            val owner = member(o)
            if (under != null) { if (owner != under) continue }
            else if (owner != null && owner != alsoUnder) {
                val g = p.stack(ofLayer = o.id)!!
                if (!g.isLayersOnly) continue
                if (!groups.add(owner)) continue
                // a Stack of layers only: all its layers on a see-through canvas, its layer on them, at the place of its lowest
                val mine = draw(d.clear(), behindOnly, under = owner, skipAdjustments = true)
                val placed = r.stackLayer(mine, g, transparent = true)
                val next = d.over(out, placed); d.done(out, placed); out = next
                for (a in p.overlays) if (a.isAdjustment && !a.isOff && a.id in g.layerIDs && covers(t, a.start, a.end)) out = adjusted(out, a)
                continue
            }
            if (o.isAdjustment) { if (!skipAdjustments) out = adjusted(out, o); continue }
            val img = layer(o) ?: continue
            val th = LayerFX.held(o, t)
            val alpha = (p.shownPose(o, th).second * o.anim.pose(th - o.start, o.duration).opacity).coerceIn(0.0, 1.0)
            if (alpha > 0.002) { val next = d.over(out, img, alpha, o.blend); d.done(out); out = next }
            d.done(img)
        }
        return out
    }

    fun captions(base: Tex, behindOnly: Boolean? = null): Tex {
        var out = base
        for (c in CaptionPieces.at(r.p, r.t, W, H)) {
            if (behindOnly != null && c.behind != behindOnly) continue
            val b = r.tools.bitmaps.of("caption" to c.drawing) { c.bitmap(W, H) } ?: continue
            val at = Place.placed(b.w.toDouble(), b.h.toDouble(), 1.0, ClipTransform(x = c.cx / W - 0.5, y = c.cy / H - 0.5, scale = c.scale, rotation = c.rotation),
                                  W.toDouble(), H.toDouble()) ?: continue
            val img = d.place(Pic(b, b.w.toDouble(), b.h.toDouble()), listOf(at.map))
            val next = d.over(out, img, c.alpha); d.done(out, img); out = next
        }
        return out
    }

    // MARK: One layer

    /** A layer's picture before it is placed: its size in its own pixels, fitted like a picture or at its own size (text). */
    private class Source(val t: Tex, val w: Double, val h: Double, val natural: Boolean, /** What it is, null: it changes by itself. */ val still: Any?,
                         val opaque: Boolean)

    private val pictures = HashMap<String, Int>()   // GIF or not, asked once

    private fun source(o: Overlay): Source? {
        val maps = r.tools.bitmaps
        return when (val k = o.kind) {
            is OverlayKind.Text -> {
                if (k.text.isBlank()) return null
                val what = Triple("text", k.text, o.style)
                val b = maps.of(what) { TextRenderer.render(k.text, o.style, W, H, true) } ?: return null
                Source(b, b.w.toDouble(), b.h.toDouble(), true, what, false)
            }
            is OverlayKind.Image -> {
                val gif = pictures.getOrPut(k.file) { if (Gifs.animated(k.file)) 1 else 0 } == 1
                if (gif) {
                    // its frame at the layer's own time, 30 steps a second
                    val ms = (Math.floor(max(0.0, r.t - o.start) * o.speed * 30 + 0.01) * 1000 / 30).toInt()
                    val b = maps.of(listOf("gif", k.file, ms, o.loop)) { Gifs.frame(k.file, ms, o.loop) }
                    if (b != null) return Source(b, b.w.toDouble(), b.h.toDouble(), false, null, false)
                }
                val b = maps.of("picture" to k.file) { Pictures.load(Paths.mediaFile(k.file), 2400) } ?: return null
                Source(b, b.w.toDouble(), b.h.toDouble(), false, "picture" to k.file, false)
            }
            is OverlayKind.Video -> {
                val s = r.taps.at(o.id, r.us) ?: return null
                Source(s.target, s.srcW.toDouble(), s.srcH.toDouble(), false, null, true)
            }
            is OverlayKind.Unknown -> {
                val (id, color) = Stickers.parse(k.raw) ?: return null
                val step = Stickers.step(id, r.t - o.start)
                val b = maps.of(listOf("sticker", id, color, step)) { Stickers.bitmap(id, color, Stickers.moment(id, step), min(1080, (max(W, H) * 0.75).toInt())) } ?: return null
                Source(b, b.w.toDouble(), b.h.toDouble(), false, null, false)
            }
            OverlayKind.Adjustment -> null
        }
    }

    private class Kept(val what: Any, val pic: Pic, var last: Long)
    private val kept = HashMap<UUID, Kept>()
    private val sourceNow = HashMap<UUID, Double>()
    private val shortNow = HashMap<UUID, Double>()
    private val glowNow = HashMap<UUID, Effects>()

    /** The layer's own picture finished, before it is placed. `short`: the canvas's short side in the picture's pixels. */
    private fun finished(o: Overlay, src: Source, short: Double, smallShort: Double): Pic {
        val media = o.isMedia
        val fxs = o.shownFXs
        val editing = r.live && media && KeyView.cropping == o.id
        val rect = if (media) o.cropAt(r.t) else null
        val filter = if (media) o.filter else null
        val fx = FilterEffects.effects(o.effects, filter)
        val looks = fxs.filter { LayerLooks.isLook(it.kind) }
        val track = if (media) o.mask?.let { SubjectMasks.track(o.maskSource) } else null
        val censors = fxs.mapNotNull { it.censorRendered }.filter { !it.coversNothing }
        val key = if (media) KeyView.key(o.key, r.live) else null
        if (censors.isEmpty() && key == null && (rect == null || rect.keepsAll) && !editing && track == null && !fx.hasColor && !fx.hasCanvasFX && filter == null &&
            looks.isEmpty() && o.stabilization == null && o.tracking == null) return Pic(src.t, src.w, src.h)
        // a still picture whose look stands still is worked out once
        val moves = src.still == null || fx.grain > 0 || looks.any { it.kind == FXKind.vhs || it.kind == FXKind.dadcam || it.kind == FXKind.wiggle || it.kind == FXKind.lowQuality && it.lowQualitySettings.noise > 0 }
        val what = listOf(src.still, fx, o.effects, filter, looks, censors, key, KeyView.showMatte(o.id, r.live), rect, editing, o.mask, track?.let { System.identityHashCode(it) },
                          if (looks.any { it.kind == FXKind.lowQuality }) (short * 4).roundToInt() else 0)
        if (!moves) kept[o.id]?.let { if (it.what == what) { it.last = frame; return it.pic } }

        val at = o.sourceTime(r.t)
        sourceNow[o.id] = at
        var img = src.t
        censors.forEachIndexed { i, c ->
            val people = if (c.people) FXChain.layerPeople(o) else null
            img = r.host(img, "censor${o.id}|$i", Triple(c, o.kind.mediaFile, people?.let { System.identityHashCode(it) }), r.us) {
                CensorEffect(c, o.kind.mediaFile, { sourceNow[o.id] ?: 0.0 }, people) }
        }
        if (media) img = r.key(img, o.key, o.id)
        var mask = track?.let { r.maskTexture(it, if (o.kind.isVideo) at else 0.0, o.mask!!) }
        // its stabilization and subject tracking reframe its own picture, crop and cut-out go on that
        if (o.kind.isVideo && (o.stabilization != null || o.tracking != null)) {
            val stab = r.stab(o.stabilization, src.w / src.h)?.pose(at)
            val follow = r.track(o.tracking)?.follow(at)
            val placed = Place.placed(src.w, src.h, 1.0, ClipTransform(), src.w, src.h, stab = stab, follow = follow)
            if (placed != null && (stab != null || follow != null)) {
                val m = listOf(if (stab != null) Place.then(Place.stab(stab, src.w, src.h), placed.map) else placed.map)
                val n = d.place(Pic(img, src.w, src.h), m, to = pool.get(img.w, img.h), aw = src.w, ah = src.h); d.done(img); img = n
                mask = mask?.let { d.place(Pic(it, src.w, src.h), m, to = pool.get(it.w, it.h), aw = src.w, ah = src.h) }
            }
        }
        if (media) img = r.crop(img, if (editing) rect ?: CropRect() else rect, o.id, KeyView.ghost(o.id, r.live))
        // cut-out first (found on the untouched picture): the effects then work on the subject, its glow spills around it
        if (mask != null) { val n = d.cut(img, mask); d.done(img); img = n }
        img = r.grade(img, o.effects, filter, o.id)

        // the room around it for what spills out (glow, blur, a moving edge), in the texture's own pixels
        var k = src.t.w / src.w
        val spill = fx.bloom > 0 || fx.halation > 0 || fx.aberration > 0
        fun canvasPad(k: Double) = if (fx.hasCanvasFX && spill) (min(src.w, src.h) * k * 0.15).roundToInt() else 0
        fun lookPads(k: Double): List<Pair<ClipFX, Int>> { val c = canvasPad(k); return LayerLooks.pads(looks, src.w * k + 2 * c, src.h * k + 2 * c, smallShort * k) }
        var room = canvasPad(k) + lookPads(k).sumOf { it.second }
        val big = max(src.w, src.h) * k + 2 * room
        if (big > MAX_ROOM) { k *= MAX_ROOM / big; room = canvasPad(k) + lookPads(k).sumOf { it.second } }
        var pad = 0.0
        if (room > 0 || k < src.t.w / src.w * 0.999) {
            val tw = (src.w * k).roundToInt() + 2 * room; val th = (src.h * k).roundToInt() + 2 * room
            pad = room / k
            val n = d.place(Pic(img, src.w, src.h), listOf(Place.identity), to = pool.get(tw, th), x = -pad, y = -pad, aw = src.w + 2 * pad, ah = src.h + 2 * pad)
            d.done(img); img = n
        }
        var rw = src.w * k; var rh = src.h * k
        if (fx.hasCanvasFX) {
            glowNow[o.id] = fx
            val c = canvasPad(k); rw += 2 * c; rh += 2 * c
            val solid = src.opaque && c == 0 && key == null && track == null && (rect == null || rect.keepsAll)
            // its shape: only the glow makes it bigger
            fun glow(e: Effects) = Effects(bloom = e.bloom, bloomSize = e.bloomSize, bloomThreshold = e.bloomThreshold, halation = e.halation,
                                           halationSize = e.halationSize, halationThreshold = e.halationThreshold)
            val w = rw.roundToInt(); val h = rh.roundToInt()
            img = r.host(img, "layerFX${o.id}", listOf(c, solid, w, h), r.us) {
                LayerLookEffect(LayerLook(c, CanvasFX(fx) { glowNow[o.id] ?: fx }, if (solid) null else CanvasFX(glow(fx)) { glow(glowNow[o.id] ?: fx) }), w, h) }
        }
        if (looks.isNotEmpty()) {
            shortNow[o.id] = short * k
            val local = ((r.t - o.start) * 1_000_000).toLong()
            val clock = RecordedDate.clock(o)
            val info = LayerLooks.Info(0.0, WiggleFX.key("layer", o.id), r.live, { shortNow[o.id] ?: short }, clock?.let { c -> { _: Long -> c(r.us) } }, fxs.steps) { kind ->
                FXChain.layerMask(o, kind)?.let { tr -> tr to { _: Long -> sourceNow[o.id] ?: 0.0 } } }
            for ((i, look) in LayerLooks.make(looks, rw, rh, smallShort * k, info).withIndex()) {
                rw += 2 * look.pad; rh += 2 * look.pad
                val w = rw.roundToInt(); val h = rh.roundToInt()
                img = r.host(img, "layerLook${o.id}|$i", listOf(looks, w, h, look.pad), local) { LayerLookEffect(look, w, h) }
            }
        }
        val pic = Pic(img, src.w, src.h, pad)
        if (!moves && pool.owns(img)) {
            kept.remove(o.id)?.let { pool.giveBack(it.pic.t) }
            pool.keep(img)
            kept[o.id] = Kept(what, pic, frame)
        }
        return pic
    }

    /** One layer placed on the canvas, null when there is nothing to draw. */
    private fun layer(o: Overlay): Tex? {
        val src = source(o) ?: return null
        val t = r.t; val w = W.toDouble(); val h = H.toDouble()
        // an anamorphic picture is drawn `desqueeze` times wider than its pixels (its aspect already says so)
        val dsq = if (src.natural) 1.0 else max(o.desqueeze ?: 1.0, 0.01)
        val s = if (src.natural) 1.0 else o.baseFraction(r.aspect).let { (bw, bh) -> min(bw * w / (src.w * dsq), bh * h / src.h) }
        val fxs = o.shownFXs
        val editing = r.live && o.isMedia && KeyView.cropping == o.id
        val plain = if (r.live && KeyView.framing == o.id) o.copy(autoZoom = null) else o
        fun pose(u: Double): ClipTransform {
            var tr = r.p.shownPose(plain, u).first
            val a = o.anim.pose(u - o.start, o.duration)
            tr = tr.copy(x = tr.x + a.dx, y = tr.y + a.dy, scale = tr.scale * a.scale)
            o.spinPlan?.let { tr = it.apply(tr, u - o.start) }
            return if (editing) tr.flat else tr
        }
        val crop = if (o.isMedia) o.cropAt(t) else null
        fun map(tr: ClipTransform) = Place.placed(src.w, src.h, s, tr, w, h, crop?.flipX == true, crop?.flipY == true, dsq)?.map
        val now = pose(LayerFX.held(o, t))
        val zoom = max(abs(r.p.shownPose(o, t).first.scale), 0.01)
        val short = min(w, h) / max(s * zoom, 0.0001)
        val pic = finished(o, src, short, min(w, h) / max(s * LayerLooks.smallestZoom(o), 0.0001))
        val local = t - o.start
        val shake = fxs.shake?.takeIf { it.intensity > 0.001 }
        val steps = fxs.steps
        val maps: List<DoubleArray?> = if (shake != null) {
            // Camera Shake: the layer shakes where it is (no zoom: its edges show anyway), with its own motion blur
            fun shaken(u: Double): ClipTransform { val k = ShakeMotion.offset(shake, u); return now.copy(x = now.x + k.x, y = now.y + k.y, rotation = now.rotation + k.rotation) }
            if (shake.shutter > 1) Place.shutterTimes(local, shake.shutter, r.live) { a, b -> Place.moved(shaken(a), shaken(b), w, h) }.map { map(shaken(it)) }
            else listOf(map(shaken(local)))
        } else if (steps != null && steps.open > 0.0001 && !editing) {
            val moves = steps.shutterTimes(local, FrameSteps.samples(r.live)).map { pose(o.start + it) }
            if (moves.all { it == moves[0] }) listOf(map(moves[0])) else moves.map(::map)
        } else listOf(map(now))
        val drawn = maps.filterNotNull()
        if (drawn.isEmpty()) return null
        var img = d.place(pic, drawn, alpha = drawn.size.toDouble() / maps.size)
        val side = min(src.w * s * dsq, src.h * s) / max(min(w, h), 1.0)
        for (f in fxs) when (f.kind) {
            FXKind.dropShadow -> img = d.dropShadow(img, pic, drawn, f.shadowSettings, now.scale * side)
            FXKind.contactShadow -> d.contact(pic, drawn[drawn.size / 2], f.contactSettings)?.let { sh -> val n = d.over(sh, img); d.done(img, sh); img = n }
            else -> {}
        }
        return img
    }

    // MARK: Adjustment layers

    /** An adjustment layer on what is under it (iOS adjusted). */
    private fun adjusted(under: Tex, o: Overlay): Tex {
        val t = r.t; val local = t - o.start
        val k = (r.p.shownPose(o, t).second * o.anim.fadesOnly.pose(local, o.duration).opacity).coerceIn(0.0, 1.0)
        if (k <= 0.001) return under
        val fx = FilterEffects.effects(o.effects, o.filter)
        val fxs = o.shownFXs
        if (!fx.hasColor && !fx.hasCanvasFX && o.filter == null && fxs.isEmpty()) return under
        val area = o.area
        val mask = area?.let { areaMask(o, it, under) }
        val who = "adjust${o.id}"
        // every step gives back what it was drawn from: the frame under it stays for the mix
        var img = d.copy(under)
        var seen = local
        fxs.steps?.let { steps -> img = held(img, o.id, local, steps); seen = steps.start(steps.index(local)) }
        fxs.mapNotNull { it.censorRendered }.forEachIndexed { i, c -> img = censored(img, c, "$who|$i", seen) }
        img = r.grade(img, o.effects, o.filter, who)
        img = r.canvasFX(img, fx, who)
        fxs.shake?.takeIf { it.intensity > 0.001 }?.let { s ->
            val w = W.toDouble(); val h = H.toDouble()
            fun tr(u: Double) = ShakeMotion.shaken(ClipTransform(), s, u, r.aspect)
            val times = if (s.shutter > 1) Place.shutterTimes(local, s.shutter, r.live) { a, b -> Place.moved(tr(a), tr(b), w, h) } else listOf(local)
            val placed = d.place(Pic(img, w, h), times.mapNotNull { Place.placed(w, h, 1.0, tr(it), w, h)?.map })
            val full = d.onto(r.bg, placed); d.done(img, placed); img = full
        }
        img = r.looks(img, fxs, local, who, WiggleFX.key("adjust", o.id))
        if (mask != null) { val n = d.masked(under, img, mask); d.done(img, mask); img = n }
        if (k < 0.999) { val n = d.mix(under, img, k); d.done(img); img = n }
        d.done(under)
        return img
    }

    /** White where the adjustment layer works. */
    private fun areaMask(o: Overlay, a: AdjustArea, under: Tex): Tex {
        if (a.shape.drawn) {
            val b = AdjustArea.box(r.p.shownPose(o, r.t).first, W.toDouble(), H.toDouble())
            val to = d.canvas()
            r.gl.pass(StageShaders.AREA, null, to) { g ->
                g.setFloatsUniform("uSize", floatArrayOf(W.toFloat(), H.toFloat()))
                g.setFloatsUniform("uBox", floatArrayOf(b[0].toFloat(), b[1].toFloat(), (b[2] / 2).toFloat(), (b[3] / 2).toFloat()))
                g.setFloatsUniform("uHow", floatArrayOf(kotlin.math.cos(b[4]).toFloat(), kotlin.math.sin(b[4]).toFloat(), (2 * a.softness(d.short)).toFloat(),
                                                        if (a.shape == AdjustArea.Shape.ellipse) 1f else 0f))
                g.setFloatUniform("uInvert", if (a.invert) 1f else 0f)
            }
            return to
        }
        val m = a.subjectMask
        val f = sights.mask("area${o.id}", m.kind, r.t - o.start) { d.read(under, Matter.SIDE) }
        // nothing found in this frame: the area is empty (inverted: everything)
        if (f == null || f.m.sum() / f.m.size <= 0.002f) { val v = if (a.invert) 1.0 else 0.0; return d.clear(r = v, g = v, b = v, a = v) }
        val tex = r.tools.bitmaps.mask(Triple("area", o.id to f.n, m), f.w, f.h) { MaskMath.refine(f.m, f.w, f.h, m) }
        return d.copy(tex, d.canvas())
    }

    private val censorNow = HashMap<String, CensorEffect.Now>()

    private fun censored(img: Tex, c: CensorFX, key: String, at: Double): Tex {
        if (c.coversNothing) return img
        val w = W.toDouble(); val h = H.toDouble()
        val s = if (c.looksForFaces || c.looksForEyes) sights.sight(key, at) { d.read(img, 480) } else cz.krechler.bombocut.model.CensorSight()
        val people = if (c.people && !c.coversWhole) sights.mask(key, SubjectMask.Kind.person, at) { d.read(img, Matter.SIDE) }?.let { f ->
            val how = SubjectMask(feather = 0.15 + 0.5 * c.feather)
            val t = r.tools.bitmaps.mask(Triple("censor", key to f.n, how), f.w, f.h) { MaskMath.refine(f.m, f.w, f.h, how) }
            // the censor reads masks with their top row first
            pool.get(t.w, t.h).also { r.gl.pass(StageShaders.FLIP, t.tex, it) }
        } else null
        censorNow[key] = CensorEffect.Now(c.liveRegions(s, w, h), c.liveBars(s, w, h), people?.tex)
        val out = r.host(img, "censor$key", c, r.us) { CensorEffect(c, null, { 0.0 }, now = { censorNow[key]!! }) }
        if (people != null) d.done(people)
        return out
    }

    // Stop Motion and Slow Shutter hold the whole finished frame (iOS FrameHold): the picture of each step is kept from the
    // frame that starts it, a long exposure is the frames just before the step averaged

    private inner class Hold {
        /** By step: the frame (since the layer starts) the picture was taken at, and the picture. */
        val held = HashMap<Int, Pair<Int, Tex>>()
        val exposure = HashMap<Int, Pair<Tex, MutableSet<Int>>>()
        fun clear() { for ((_, t) in held.values) pool.giveBack(t); for ((t, _) in exposure.values) pool.giveBack(t); held.clear(); exposure.clear() }
    }
    private val holds = HashMap<UUID, Hold>()

    private fun held(under: Tex, id: UUID, local: Double, steps: FrameSteps): Tex {
        val f = Math.round(local * 30).toInt()
        val k = steps.index(local)
        val st = holds.getOrPut(id) { Hold() }
        if (steps.open > 0.0001) {
            val next = k + 1
            // a frame in the open shutter before the next step adds to its exposure
            if (local >= steps.start(next) - steps.open - 0.5 / 30 && local < steps.start(next) - 1e-6) {
                val e = st.exposure[next]
                if (e == null) st.exposure[next] = pool.keep(d.copy(under)) to mutableSetOf(f)
                else if (e.second.add(f)) {
                    val n = d.mix(e.first, under, 1.0 / e.second.size)
                    pool.giveBack(e.first)
                    st.exposure[next] = pool.keep(n) to e.second
                }
            }
        }
        val old = st.held[k]
        if (old == null || old.first > f) {
            val e = st.exposure[k]
            val n = if (e != null) d.mix(e.first, under, 1.0 / (e.second.size + 1)) else d.copy(under)
            old?.let { pool.giveBack(it.second) }
            st.held[k] = f to pool.keep(n)
        }
        // only the steps around this one stay in memory
        st.held.keys.filter { abs(it - k) > 1 }.forEach { i -> st.held.remove(i)?.let { pool.giveBack(it.second) } }
        st.exposure.keys.filter { it != k && it != k + 1 }.forEach { i -> st.exposure.remove(i)?.let { pool.giveBack(it.first) } }
        d.done(under)
        return d.copy(st.held[k]!!.second)
    }

    fun frameDone() {
        frame++
        for (id in kept.filterValues { frame - it.last > 12 }.keys) kept.remove(id)?.let { pool.giveBack(it.pic.t) }
        if (sourceNow.size > 64) { sourceNow.clear(); shortNow.clear(); glowNow.clear() }
    }

    fun release() { projectChanged(); for (k in kept.values) pool.giveBack(k.pic.t); kept.clear(); sights.release() }

    private companion object { const val MAX_ROOM = 3000.0 }
}
