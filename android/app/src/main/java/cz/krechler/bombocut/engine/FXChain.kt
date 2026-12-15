// The effects of a clip or video layer as GL passes, in their order (iOS 1.5 13: effects stack). Censor on the upright
// footage; Dadcam, Low Quality and the lens blurs on the picture; the shadows and VHS are placed by CompositionBuilder.
// Also the subject masks the effects need (Use subject, Cenzurovat lidi), worked out by SubjectMasks like a Mask's.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import androidx.media3.common.Effect
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.SubjectMask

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
                 mask: (SubjectMask.Kind) -> MaskTrack?): Array<Effect?> = fxs.mapNotNull { f ->
        when (f.kind) {
            FXKind.dadcam -> DadcamEffect(f.dadcamSettings)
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
