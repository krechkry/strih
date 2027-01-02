// Ported from Bombocut/Editor/CopyAnywhere.swift (iOS 1.5 24, Krystof 2026-12-15: "mělo by jít kopírovat cokoliv
// kamkoliv pokud příjemce má možnost to aplikovat"): Apply to between clips, layers (texts, pictures, videos,
// adjustment layers) and Stacks. Each target takes what it can, the rest is skipped. Between items of the same type the
// panels keep their own, richer copies; this is the copy from one type to another (and between Stacks).
package cz.krechler.bombocut.model

import java.util.UUID

/** The whole effects stack for another clip or layer (iOS 1.5 13): a Censor's analyses only go with the same footage. */
fun fxCopy(all: List<ClipFX>, from: String?, to: String?): List<ClipFX> =
    if (from != null && from == to) all else all.map { f ->
        f.censor?.let { c -> f.copy(censor = c.copy(areaTrack = null, faceTrack = null, eyeTrack = null)) } ?: f
    }

enum class CopyProp { fx, adjust, filter, crop, transform, anim, mask, motionBlur, volume, autoZoom }

sealed class ItemRef(val id: UUID) {
    class OfClip(id: UUID) : ItemRef(id)
    class OfOverlay(id: UUID) : ItemRef(id)
    class OfStack(id: UUID) : ItemRef(id)
    /** Said out loud, not by comparing classes: R8 may put small classes together in the release build. */
    fun sameType(o: ItemRef) = when (this) { is OfClip -> o is OfClip; is OfOverlay -> o is OfOverlay; is OfStack -> o is OfStack }
}

/** What a source gives: its property as it is at the playhead (a keyframed look gives what you see now). */
data class CopyPayload(
    val prop: CopyProp, val fxs: List<ClipFX> = emptyList(), val effects: Effects = Effects(), val opacity: Double = 1.0,
    val filter: LookFilter? = null, val crop: CropRect? = null, val transform: ClipTransform = ClipTransform(),
    val anim: AnimPair = AnimPair(), val mask: SubjectMask? = null, val motionBlur: Double = 0.5, val motionBlurOn: Boolean = false,
    val blurDirection: BlurDirection = BlurDirection.both, val volume: Double = 1.0, val autoZoom: AutoZoom? = null,
    val maskMedia: String? = null,
)

object CrossCopy {
    fun ref(id: UUID, p: Project): ItemRef? = when {
        p.clips.any { it.id == id } -> ItemRef.OfClip(id)
        p.overlays.any { it.id == id } -> ItemRef.OfOverlay(id)
        p.stacks.any { it.id == id } -> ItemRef.OfStack(id)
        else -> null
    }

    fun all(p: Project): List<ItemRef> =
        p.clips.map { ItemRef.OfClip(it.id) } + p.overlays.map { ItemRef.OfOverlay(it.id) } + p.stacks.map { ItemRef.OfStack(it.id) }

    fun take(prop: CopyProp, from: ItemRef, p: Project, time: Double): CopyPayload? = when (from) {
        is ItemRef.OfClip -> {
            val i = p.clips.indexOfFirst { it.id == from.id }.takeIf { it >= 0 } ?: return null
            val c = p.clips[i]
            val src = c.retime.source((time - p.clipStarts[i]).coerceIn(0.0, c.duration))
            val look = c.look(src)
            CopyPayload(prop, c.fxs, look.effects, look.opacity, c.filter, c.cropAt(src), look.transform, c.anim, c.mask,
                        c.motionBlur, c.motionBlurOn, c.blurDirection, c.volume, c.autoZoom, c.mediaFile)
        }
        is ItemRef.OfOverlay -> {
            val o = p.overlays.firstOrNull { it.id == from.id } ?: return null
            val now = time.coerceIn(o.start, o.end)
            val (tr, op) = o.pose(now)
            CopyPayload(prop, o.fxs, o.effects, op, o.filter, o.cropAt(now), tr, o.anim, o.mask, volume = o.volume,
                        autoZoom = o.autoZoom, maskMedia = o.kind.mediaFile)
        }
        is ItemRef.OfStack -> {
            val s = p.stacks.firstOrNull { it.id == from.id } ?: return null
            val local = maxOf(0.0, time - (p.stackTime(s)?.first ?: 0.0))
            val look = s.look(local)
            CopyPayload(prop, s.fxs, look.effects, look.opacity, s.filter, s.cropAt(local), look.transform, s.anim, s.mask,
                        s.motionBlur, s.motionBlurOn, s.blurDirection, s.volume, s.autoZoom)
        }
    }

    private fun paintedElsewhere(x: CopyPayload, media: String?): Boolean {
        val m = x.mask ?: return false
        return m.kind == SubjectMask.Kind.custom && m.picks != null && media != x.maskMedia
    }

    /** Whether `ref` can take the payload at all (an effect list: at least one of them, or none to take them off). */
    fun canTake(x: CopyPayload, ref: ItemRef, p: Project): Boolean = when (ref) {
        is ItemRef.OfClip -> p.clips.firstOrNull { it.id == ref.id }?.let { c -> !(x.prop == CopyProp.mask && paintedElsewhere(x, c.mediaFile)) } ?: false
        is ItemRef.OfOverlay -> p.overlays.firstOrNull { it.id == ref.id }?.let { o ->
            when (x.prop) {
                CopyProp.fx -> x.fxs.isEmpty() || x.fxs.any { it.kind.fits(o) }
                CopyProp.adjust, CopyProp.anim -> true
                CopyProp.filter -> o.takesFilter
                CopyProp.crop -> o.isMedia
                CopyProp.transform, CopyProp.autoZoom -> !o.isAdjustment
                CopyProp.mask -> o.isMedia && !paintedElsewhere(x, o.kind.mediaFile)
                CopyProp.motionBlur -> false
                CopyProp.volume -> o.kind.isVideo
            }
        } ?: false
        is ItemRef.OfStack -> p.stacks.any { it.id == ref.id } && when (x.prop) {
            CopyProp.fx -> x.fxs.isEmpty() || x.fxs.any { it.kind.fitsStack }
            CopyProp.mask -> x.mask?.kind != SubjectMask.Kind.custom
            else -> true
        }
    }

    /** Puts the payload on `ref`; returns the project and how many effects it had to leave out. */
    fun give(x: CopyPayload, ref: ItemRef, p: Project): Pair<Project, Int> {
        if (!canTake(x, ref, p)) return p to 0
        var skipped = 0
        val out = when (ref) {
            is ItemRef.OfClip -> p.copy(clips = p.clips.map { c0 ->
                if (c0.id != ref.id) return@map c0
                when (x.prop) {
                    CopyProp.fx -> c0.withFXs(fxCopy(x.fxs, x.maskMedia, c0.mediaFile))
                    CopyProp.adjust -> c0.copy(effects = x.effects, opacity = x.opacity, filter = x.filter,
                        keyframes = c0.keyframes.map { it.copy(look = it.look.copy(effects = x.effects, opacity = x.opacity)) })
                    CopyProp.filter -> c0.copy(filter = x.filter)
                    CopyProp.crop -> c0.copy(crop = x.crop, keyframes = c0.keyframes.map { it.copy(crop = null) })
                    CopyProp.transform -> c0.copy(transform = x.transform, keyframes = c0.keyframes.map { it.copy(look = it.look.copy(transform = x.transform)) })
                    CopyProp.anim -> c0.copy(anim = x.anim)
                    CopyProp.mask -> c0.copy(mask = x.mask)
                    CopyProp.motionBlur -> c0.copy(motionBlur = x.motionBlur, motionBlurOn = x.motionBlurOn, blurDirection = x.blurDirection)
                    CopyProp.volume -> c0.copy(volume = x.volume)
                    CopyProp.autoZoom -> c0.copy(autoZoom = x.autoZoom)
                }
            })
            is ItemRef.OfOverlay -> p.copy(overlays = p.overlays.map { o ->
                if (o.id != ref.id) return@map o
                when (x.prop) {
                    CopyProp.fx -> { val fit = x.fxs.filter { it.kind.fits(o) }; skipped = x.fxs.size - fit.size; o.withFXs(fxCopy(fit, x.maskMedia, o.kind.mediaFile)) }
                    CopyProp.adjust -> o.copy(effects = x.effects, opacity = x.opacity, keys = o.keys.map { it.copy(opacity = x.opacity) },
                                              filter = if (o.takesFilter) x.filter else o.filter)
                    CopyProp.filter -> o.copy(filter = x.filter)
                    CopyProp.crop -> o.copy(crop = x.crop, keys = o.keys.map { it.copy(crop = null) })
                    CopyProp.transform -> o.copy(transform = x.transform, keys = o.keys.map { it.copy(transform = x.transform) })
                    CopyProp.anim -> o.copy(anim = x.anim)
                    CopyProp.mask -> o.copy(mask = x.mask)
                    CopyProp.motionBlur -> o
                    CopyProp.volume -> o.copy(volume = x.volume)
                    CopyProp.autoZoom -> o.copy(autoZoom = x.autoZoom)
                }
            })
            is ItemRef.OfStack -> p.copy(stacks = p.stacks.map { s ->
                if (s.id != ref.id) return@map s
                when (x.prop) {
                    CopyProp.fx -> { val fit = x.fxs.filter { it.kind.fitsStack }; skipped = x.fxs.size - fit.size; s.withFXs(fit) }
                    CopyProp.adjust -> s.copy(effects = x.effects, opacity = x.opacity, filter = x.filter,
                        keyframes = s.keyframes.map { it.copy(look = it.look.copy(effects = x.effects, opacity = x.opacity)) })
                    CopyProp.filter -> s.copy(filter = x.filter)
                    CopyProp.crop -> s.copy(crop = x.crop, keyframes = s.keyframes.map { it.copy(crop = null) })
                    CopyProp.transform -> s.copy(transform = x.transform, keyframes = s.keyframes.map { it.copy(look = it.look.copy(transform = x.transform)) })
                    CopyProp.anim -> s.copy(anim = x.anim)
                    CopyProp.mask -> s.copy(mask = x.mask)
                    CopyProp.motionBlur -> s.copy(motionBlur = x.motionBlur, motionBlurOn = x.motionBlurOn, blurDirection = x.blurDirection)
                    CopyProp.volume -> s.copy(volume = x.volume)
                    CopyProp.autoZoom -> s.copy(autoZoom = x.autoZoom)
                }
            })
        }
        return out to skipped
    }

    /** Whether the item `id` isn't the same in the two projects. */
    fun differs(id: UUID, a: Project, b: Project): Boolean =
        a.clips.firstOrNull { it.id == id } != b.clips.firstOrNull { it.id == id } || a.overlays.firstOrNull { it.id == id } != b.overlays.firstOrNull { it.id == id } ||
            a.stacks.firstOrNull { it.id == id } != b.stacks.firstOrNull { it.id == id }

    /** The items (of any type) that can take `source`'s property, the source itself left out. */
    fun takers(prop: CopyProp, source: UUID, p: Project, time: Double): List<ItemRef> {
        val src = ref(source, p) ?: return emptyList()
        val x = take(prop, src, p, time) ?: return emptyList()
        return all(p).filter { it.id != source && canTake(x, it, p) }
    }

    /** Copies `source`'s property to `targets`; the project and how many effects had to be left out. */
    fun copy(prop: CopyProp, source: UUID, targets: Set<UUID>, p0: Project, time: Double): Pair<Project, Int> {
        val src = ref(source, p0) ?: return p0 to 0
        val x = take(prop, src, p0, time) ?: return p0 to 0
        var p = p0; var skipped = 0
        for (r in all(p0)) if (r.id in targets && r.id != source) { val (n, s) = give(x, r, p); p = n; skipped += s }
        return p to skipped
    }
}
