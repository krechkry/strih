// Ported from Bombocut/Model/Stack.swift (iOS ad3827a).
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import java.util.UUID
import kotlin.math.abs

/** A Stack: neighbouring clips held together and treated as one, with a layer of its own on top (Stack time). */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
@kotlinx.serialization.KeepGeneratedSerializer
@Serializable(with = StackSerializer::class)
data class ClipStack(
    @Serializable(with = UUIDSerializer::class) val id: UUID = UUID.randomUUID(),
    val clipIDs: List<@Serializable(with = UUIDSerializer::class) UUID> = emptyList(),
    /** Texts, pictures and videos over its clips that belong to it (iOS 1.4): they move, duplicate and delete with
     *  it and sit under its layer (its placement and opacity go over them too, like a compound clip). Written only
     *  when there are some, like iOS. */
    @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
    @kotlinx.serialization.EncodeDefault(kotlinx.serialization.EncodeDefault.Mode.NEVER)
    val layerIDs: List<@Serializable(with = UUIDSerializer::class) UUID> = emptyList(),
    val open: Boolean = false,
    val transform: ClipTransform = ClipTransform(),
    val opacity: Double = 1.0,
    val effects: Effects = Effects(),
    val keyframes: List<Keyframe> = emptyList(),
    val crop: CropRect? = null,
    val autoZoom: AutoZoom? = null,
    val volume: Double = 1.0,
    val filter: LookFilter? = null,
    val anim: AnimPair = AnimPair(),
    val speed: Double = 1.0,
    val mask: SubjectMask? = null,
    val motionBlur: Double = 0.5,
    val motionBlurOn: Boolean = false,
    val blurDirection: BlurDirection = BlurDirection.both,
    val stabilization: Stabilization? = null,
    val tracking: Tracking? = null,
    val fadeIn: Double = 0.0,
    val fadeOut: Double = 0.0,
    val key: ChromaKey? = null,
    /** Spin-That-Shit trigger (Stack seconds). */
    @Serializable(with = SpinSerializer::class) val spinTrigger: SpinTrigger? = null,
    /** Effects on the Stack's picture (iOS 1.5 24), saved like on a clip: the first in `fx`, the rest in `moreFX`. */
    @Serializable(with = LayerFXSerializer::class) val fx: ClipFX? = null,
    @Serializable(with = MoreFXSerializer::class) val moreFX: List<ClipFX>? = null,
    /** What a newer iPhone app stored on it (JsonExtra): copies and halves keep it too. */
    val extra: kotlinx.serialization.json.JsonObject? = null,
) {
    val spinPlan: SpinPlan? get() = spinTrigger?.let { SpinPlan(it) }
    val fxs: List<ClipFX> get() = FXStack.joined(fx, moreFX)
    /** Only the kinds that fit a Stack play. */
    val shownFXs: List<ClipFX> get() = fxs.filter { it.kind.fitsStack }
    fun withFXs(all: List<ClipFX>): ClipStack { val (a, b) = FXStack.split(all); return copy(fx = a, moreFX = b) }
    /** A Stack of texts, pictures, videos and adjustment layers only, no clips (iOS 1.5 24): its time is the span of
     *  its layers, its placement and look go on them. */
    val isLayersOnly: Boolean get() = clipIDs.isEmpty() && layerIDs.isNotEmpty()
    val look: Look get() = Look(transform, opacity, effects)
    fun withLook(l: Look) = copy(transform = l.transform, opacity = l.opacity, effects = l.effects)
    fun look(local: Double): Look = lookAt(look, keyframes, local)
    val blurAmount: Double get() = if (motionBlurOn) motionBlur else 0.0

    /** The crop at Stack time `local` and its changes, like a clip's (iOS ClipStack.crop(at:) / editCrop). */
    fun cropAt(local: Double): CropRect? = cropAt(crop, keyframes, local)
    val cropMoves: Boolean get() = keyframes.any { it.crop != null }
    /** It crops (or mirrors) at some moment. */
    val crops: Boolean get() = crop?.isEmpty == false || keyframes.any { it.crop?.isEmpty == false }
    fun editCrop(local: Double, change: (CropRect) -> CropRect): ClipStack {
        if (keyframes.isEmpty()) return copy(crop = change(crop ?: CropRect()).takeIf { it != CropRect() })
        return copy(keyframes = cropEdited(keyframes, cropAt(local), local, look(local), { abs(it.t - local) < 0.025 }, change))
    }
    fun keyAt(local: Double): Keyframe = Keyframe(t = local, look = look(local), crop = if (cropMoves) cropAt(local) ?: CropRect() else null)

    val hasLayer: Boolean
        get() = !transform.isIdentity || opacity < 0.999 || effects.hasColor || effects.hasCanvasFX ||
            !(crop?.isEmpty ?: true) || autoZoom != null || filter != null || keyframes.isNotEmpty() || !anim.isNone ||
            mask != null || key != null || spinTrigger != null || blurAmount > 0.001 || stabilization != null || (tracking?.let { it.mode != FollowMode.off } ?: false) ||
            shownFXs.isNotEmpty()

    /** Speed as Swift reads it: clamped to 0.05...15. */
    fun normalized() = copy(speed = speed.coerceIn(0.05, 15.0))

    /** Changes the look at Stack time `local`: the fixed look, the keyframe there, or a new keyframe. */
    fun applyLook(local: Double, change: (Look) -> Look): ClipStack {
        if (keyframes.isEmpty()) return withLook(change(look))
        val k = keyframes.indexOfFirst { abs(it.t - local) < 0.025 }
        if (k >= 0) return copy(keyframes = keyframes.toMutableList().also { it[k] = it[k].copy(look = change(it[k].look)) })
        return copy(keyframes = (keyframes + keyAt(local).let { it.copy(look = change(it.look)) }).sortedBy { it.t })
    }

    fun shiftTime(dt: Double): ClipStack {
        if (abs(dt) <= 1e-9) return this
        return copy(
            keyframes = keyframes.map { it.copy(t = it.t + dt) },
            stabilization = stabilization?.let { st -> st.copy(path = st.path.map { it.copy(t = it.t + dt) }) },
            tracking = tracking?.let { tr -> tr.copy(samples = tr.samples.map { it.copy(t = it.t + dt) },
                anchor = tr.anchor?.plus(dt), retain = tr.retain?.plus(dt)) },
        )
    }

    fun insertTime(local: Double, dt: Double): ClipStack {
        if (dt <= 1e-6) return this
        return copy(keyframes = keyframes.map { if (it.t > local + 1e-4) it.copy(t = it.t + dt) else it })
    }

    fun scaleTime(k: Double): ClipStack {
        if (abs(k - 1) <= 1e-9) return this
        return copy(
            keyframes = keyframes.map { it.copy(t = it.t * k) },
            stabilization = stabilization?.let { st -> st.copy(path = st.path.map { it.copy(t = it.t * k) }) },
            tracking = tracking?.let { tr -> tr.copy(samples = tr.samples.map { it.copy(t = it.t * k) },
                anchor = tr.anchor?.times(k), retain = tr.retain?.times(k)) },
        )
    }

    /** The Stack cut at Stack time `local` (its clips split there). */
    fun halves(local: Double, length: Double, firstIDs: List<UUID>, secondIDs: List<UUID>): Pair<ClipStack, ClipStack> {
        var a = copy(clipIDs = firstIDs)
        var b = copy(id = UUID.randomUUID(), clipIDs = secondIDs)
        if (keyframes.isNotEmpty()) {
            // both halves get one at the cut (its crop too), so nothing jumps
            a = a.copy(keyframes = keyframes.filter { it.t < local - 0.001 } + keyAt(local))
            b = b.copy(keyframes = listOf(keyAt(local)) + keyframes.filter { it.t > local + 0.001 })
        }
        val z = autoZoom
        if (z != null && length > 0.01) {
            val (za, zb) = z.halves((local / length).coerceIn(0.0, 1.0))
            a = a.copy(autoZoom = za); b = b.copy(autoZoom = zb)
        }
        a = a.copy(anim = a.anim.copy(outAnim = MotionAnim.none), fadeOut = 0.0)
        b = b.copy(anim = b.anim.copy(inAnim = MotionAnim.none), fadeIn = 0.0)
        return a to b.shiftTime(-local)
    }
}

// MARK: A Stack's own layers (iOS Stack.swift layerFits / stack(ofLayer:) / pruneStackLayers / followStacks)

/** One frame: a layer joins a Stack only when it overlaps the Stack's clips at least this long. */
const val STACK_JOIN_OVERLAP = 1.0 / 30

/** The layer overlaps the Stack's clips by at least a frame. */
fun Project.layerFits(o: Overlay, s: ClipStack): Boolean {
    val (a, b) = stackTime(s) ?: return false
    return minOf(o.end, b) - maxOf(o.start, a) >= STACK_JOIN_OVERLAP - 1e-6
}

/** The Stack a text, picture, video or adjustment layer belongs to, if any. */
fun Project.stack(ofLayer: UUID): ClipStack? = stacks.firstOrNull { ofLayer in it.layerIDs }

/** Layers stay in a Stack only while they exist, overlap its clips by a frame and aren't in another Stack. */
fun Project.pruneStackLayers(): Project {
    if (stacks.none { it.layerIDs.isNotEmpty() }) return this
    val byID = overlays.associateBy { it.id }
    val taken = HashSet<UUID>()
    var changed = false
    val next = stacks.map { s ->
        if (s.layerIDs.isEmpty()) return@map s
        // a Stack of layers only is made of them: they always fit
        if (s.isLayersOnly) { val kept = s.layerIDs.filter { id -> byID[id] != null && taken.add(id) }
            if (kept != s.layerIDs) changed = true
            return@map s.copy(layerIDs = kept) }
        val kept = s.layerIDs.filter { id -> val o = byID[id]; o != null && id !in taken && layerFits(o, s) && taken.add(id) }
        if (kept != s.layerIDs) { changed = true; s.copy(layerIDs = kept) } else s
    }
    return if (changed) copy(stacks = next) else this
}

/** The layers of a Stack keep their place against it when the Stack only moved (the same length, somewhere else). */
fun Project.followStacks(old: Project): Project {
    if (stacks.none { it.layerIDs.isNotEmpty() }) return this
    val oldStart = old.overlays.associate { it.id to it.start }
    var out = overlays
    for (s in stacks) {
        if (s.layerIDs.isEmpty()) continue
        val before = old.stacks.firstOrNull { it.id == s.id } ?: continue
        val a = old.stackTime(before) ?: continue
        val b = stackTime(s) ?: continue
        if (abs((a.second - a.first) - (b.second - b.first)) >= 1e-3) continue
        val dt = b.first - a.first
        if (abs(dt) < 1e-9) continue
        out = out.map { o -> if (o.id in s.layerIDs) oldStart[o.id]?.let { o.copy(start = maxOf(0.0, it + dt)) } ?: o else o }
    }
    return if (out === overlays) this else copy(overlays = out)
}

/**
 * A trim (or roll) that made a Stack longer or shorter: its layers stay on the frames they sit over, like the parts
 * of a compound clip (iOS pinStackLayers). A layer over footage that was trimmed away is cut with it, one that sat
 * only over cut footage goes. `old` is the project before the trim.
 */
fun Project.pinStackLayers(old: Project): Project {
    if (stacks.none { it.layerIDs.isNotEmpty() }) return this
    val was = old.overlays.associateBy { it.id }
    val out = overlays.toMutableList()
    val gone = mutableSetOf<java.util.UUID>()
    for (s in stacks) {
        if (s.layerIDs.isEmpty()) continue
        val before = old.stacks.firstOrNull { it.id == s.id } ?: continue
        val a = old.stackTime(before) ?: continue
        val b = stackTime(s) ?: continue
        if (abs((a.second - a.first) - (b.second - b.first)) < 1e-3) continue
        for (id in s.layerIDs) {
            val o = was[id] ?: continue
            val k = out.indexOfFirst { it.id == id }.takeIf { it >= 0 } ?: continue
            // the part of the layer whose footage is still there (a trim cuts one stretch off an edge)
            val n = minOf(2400, maxOf(2, Math.ceil(o.duration * 60).toInt()))
            var first: Pair<Double, Double>? = null
            var last: Double? = null
            for (j in 0..n) {
                val off = o.duration * j / n
                val t = (o.start + off).coerceIn(o.start + 0.001, o.end - 0.001)
                val loc = old.locate(t) ?: continue
                val m = timeline(loc.id, loc.media, loc.src, loc.index) ?: continue
                if (first == null) first = off to (m.first - (t - o.start - off))
                last = off
            }
            val f = first; val l = last
            val m = if (f != null && l != null) o.trimmed(f.first, o.duration - l) else null
            if (m == null) { gone += id; continue }
            out[k] = m.copy(start = maxOf(0.0, f!!.second))
        }
    }
    return copy(overlays = out.filter { it.id !in gone })
}

/**
 * Where a layer is drawn at timeline time t: its own pose (`shownPose`), then, while its Stack plays, the Stack's
 * placement (keyframes and AutoZoom) and opacity on top, like a compound clip (iOS draws it under the Stack's layer).
 */
fun Project.drawnPose(o: Overlay, t: Double): Pair<ClipTransform, Double> {
    val (tr, op) = shownPose(o, t)
    val s = stack(ofLayer = o.id) ?: return tr to op
    val (st, sop) = stackPlacement(s, t) ?: return tr to op
    val (fx, fy) = stackFlip(o, t)
    return StackLayers.place(st, StackLayers.mirror(tr, fx, fy), canvas.aspect) to op * sop
}

/** The Stack's crop mirror (flip across, flip up and down) on its layer `o` while the Stack plays at time t. iOS
 *  draws a Stack's layers on its picture and mirrors that, so they turn round with it (text reads backwards). */
fun Project.stackFlip(o: Overlay, t: Double): Pair<Boolean, Boolean> {
    val s = stack(ofLayer = o.id) ?: return false to false
    if (!s.crops || stackPlacement(s, t) == null) return false to false
    val c = s.cropAt(t - (stackTime(s)?.first ?: 0.0))?.takeIf { it.mirrored } ?: return false to false
    return c.flipX to c.flipY
}

/** A layer's way in / out (slide, pop, fade) at timeline time t; in a mirrored Stack the slide is mirrored with it
 *  (iOS animates the layer on the Stack's picture, then mirrors the picture). */
fun Project.layerAnim(o: Overlay, t: Double): Pose {
    val a = o.anim.pose(t - o.start, o.duration)
    val (fx, fy) = stackFlip(o, t)
    if (!fx && !fy) return a
    return a.copy(dx = if (fx) -a.dx else a.dx, dy = if (fy) -a.dy else a.dy)
}

/** The Stack's placement (Stabilize, then keyframes and AutoZoom) and opacity at timeline time t; null while it
 *  doesn't play. iOS draws a Stack's layers on its clips' picture and places that, so they shake out with it too. */
fun Project.stackPlacement(s: ClipStack, t: Double): Pair<ClipTransform, Double>? {
    val (a, b) = stackTime(s) ?: return null
    if (t < a - 1e-6 || t >= b) return null
    val local = t - a
    val look = s.look(local)
    var st = look.transform
    s.autoZoom?.let { z -> st = z.apply(st, local / maxOf(b - a, 0.01)) }
    s.stabilization?.curve(canvas.aspect)?.let { c -> st = StackLayers.place(st, StackLayers.stab(c.pose(local)), canvas.aspect) }
    return st to look.opacity
}

/** A Stack layer's share of the Stack's crop at timeline time t (the crop and where the Stack sits); null: none. */
fun Project.stackCut(o: Overlay, t: Double): Pair<CropRect, ClipTransform>? {
    val s = stack(ofLayer = o.id) ?: return null
    if (!s.crops) return null
    val (st, _) = stackPlacement(s, t) ?: return null
    val c = s.cropAt(t - (stackTime(s)?.first ?: 0.0))?.takeIf { !it.keepsAll } ?: return null
    return c to st
}

object StackLayers {
    /** Stabilize's pose on the canvas as a placement (ClipPlacement.stabValues in this transform's terms: zoom, a turn
     *  the other way round, the shift in frame fractions with y down). */
    fun stab(p: StabPose): ClipTransform =
        ClipTransform(x = p.crop * p.x, y = -p.crop * p.y, scale = p.crop * kotlin.math.exp(p.z), rotation = -p.a)

    /** Layer transform `l` in a Stack mirrored across (`fx`) and / or up and down (`fy`) about the canvas middle:
     *  its spot flips and, flipped once, it turns the other way (the renderers flip the picture itself). */
    fun mirror(l: ClipTransform, fx: Boolean, fy: Boolean): ClipTransform {
        if (!fx && !fy) return l
        return l.copy(x = if (fx) -l.x else l.x, y = if (fy) -l.y else l.y, rotation = if (fx != fy) -l.rotation else l.rotation)
    }

    /** Layer transform `l` seen through the Stack's transform `s` on a canvas of aspect w / h (stretch left aside). */
    fun place(s: ClipTransform, l: ClipTransform, aspect: Double): ClipTransform {
        if (s.isIdentity) return l
        val c = kotlin.math.cos(s.rotation); val n = kotlin.math.sin(s.rotation)
        // in canvas heights, so the turn is a true turn
        val px = l.x * aspect; val py = l.y
        val qx = s.scale * (c * px - n * py); val qy = s.scale * (n * px + c * py)
        return l.copy(x = s.x + qx / aspect, y = s.y + qy, scale = l.scale * s.scale, rotation = l.rotation + s.rotation)
    }

    /**
     * The Stack's crop on the canvas, w x h (row by row from the top-left): how much of each pixel of its layers
     * stays. iOS crops the Stack's picture with its layers drawn on it, then places it; here the crop, worked out on
     * the Stack's own frame, is carried through its placement `s`; a mirrored crop (iOS flips after cropping) keeps
     * the mirrored part.
     */
    fun cutMask(c: CropRect, s: ClipTransform, w: Int, h: Int): FloatArray {
        val keep = CropMath.keep(c, w, h)
        if (s.isIdentity && !c.mirrored) return keep
        val cs = kotlin.math.cos(-s.rotation); val sn = kotlin.math.sin(-s.rotation)
        val sc = maxOf(s.scale, 1e-4)
        val cx = w / 2.0; val cy = h / 2.0
        val tx = s.x * w; val ty = s.y * h
        val out = FloatArray(w * h)
        for (y in 0 until h) for (x in 0 until w) {
            val dx = (x + 0.5 - cx - tx) / sc; val dy = (y + 0.5 - cy - ty) / sc
            val lx = (cx + cs * dx - sn * dy).toInt(); val ly = (cy + sn * dx + cs * dy).toInt()
            val mx = if (c.flipX) w - 1 - lx else lx; val my = if (c.flipY) h - 1 - ly else ly
            if (lx in 0 until w && ly in 0 until h) out[y * w + x] = keep[my * w + mx]
        }
        return out
    }
}

/** For drawing: a Stack of layers only runs its effects on its layers drawn together (iOS draws them on one picture);
 *  its texts, pictures and stickers are drawn that way (TextLayer), but its video layers play as their own inputs,
 *  so each of them takes the Stack's effects after its own, the ones it can take and doesn't have already. */
fun Project.withStackFXOnLayers(): Project {
    val byLayer = HashMap<java.util.UUID, List<ClipFX>>()
    for (st in stacks) if (st.isLayersOnly) st.shownFXs.takeIf { it.isNotEmpty() }?.let { f -> st.layerIDs.forEach { byLayer[it] = f } }
    if (byLayer.isEmpty()) return this
    return copy(overlays = overlays.map { o ->
        // an adjustment layer in it still changes everything under it, without the Stack's effects (iOS a2e4d2c6):
        // they are for the Stack's own picture, not the whole frame
        val f = byLayer[o.id]?.takeIf { !o.isAdjustment && o.kind.isVideo } ?: return@map o
        val own = o.fxs
        val add = f.filter { x -> x.kind.fits(o) && own.none { it.kind == x.kind } }
        if (add.isEmpty()) o else o.withFXs(own + add)
    })
}
