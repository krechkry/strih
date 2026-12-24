// "Apply to all" for more panels (iOS ApplyRow / EditorModel.copy): the picked clip's speed, volume, way in / out,
// crop, filter, mask, motion blur, AutoZoom or speech on every clip or the clips you pick, a layer's filter, mask,
// speed, placement, font, text style, Adjust or look on every layer or the layers you pick, a sound's speech or fades
// on every sound or the sounds you pick.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.TouchApp
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.app.locf
import cz.krechler.bombocut.model.footage
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.CopyProp
import cz.krechler.bombocut.model.CrossCopy
import cz.krechler.bombocut.model.ItemRef
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.fxCopy

enum class ApplyKind { speed, volume, animation, crop, filter, mask, motionBlur, autoZoom, speech, fx }

/** Layer settings that go to other layers (iOS ApplyKind .overlayMask / .overlaySpeed / .overlayTransform / .textFont /
 *  .textStyle / .overlayAdjust / .overlayFilter / .overlayStyle). */
enum class LayerApply { mask, speed, transform, font, textStyle, adjust, filter, style, crop, fx, autoZoom;
    /** Only texts take it (iOS textsOnly). */
    val textsOnly: Boolean get() = this == font || this == textStyle
}

/** Sound settings that go to other sounds (iOS ApplyKind .soundSpeech / .soundFade). */
enum class SoundApply { speech, fade;
    fun copy(s: AudioItem, a: AudioItem): AudioItem = when (this) {
        speech -> a.copy(speech = cz.krechler.bombocut.model.SpeechFX.voiceCopy(s.speech, a.speech))
        // the same seconds (a short sound gets at most half its length each, as always)
        fade -> a.copy(fadeIn = s.fadeIn, fadeOut = s.fadeOut)
    }
}

object ApplyCopy {
    /**
     * Crop > Apply to (iOS copyCrop): the whole crop (shape, edges, ellipse, curve, soft edge, mirror). A keyframed crop
     * comes with its keyframes, put at the same part of each clip (halfway through the source lands halfway through the
     * target); the target's own keyframes show the source's crop there, its own crop is gone.
     */
    fun cropCopy(s: Clip, c: Clip): Clip {
        if (!s.cropMoves) return c.copy(crop = s.crop, keyframes = c.keyframes.map { it.copy(crop = null) })
        val srt = s.retime; val crt = c.retime
        val sl = maxOf(s.duration, 1e-6); val cl = maxOf(c.duration, 1e-6)
        fun at(f: Double) = s.cropAt(srt.source(f.coerceIn(0.0, 1.0) * sl)) ?: cz.krechler.bombocut.model.CropRect()
        var keys = c.keyframes.map { it.copy(crop = at(crt.local(it.t) / cl)) }
        for (kf in s.keyframes) {
            val r = kf.crop ?: continue
            val ts = crt.source((srt.local(kf.t) / sl).coerceIn(0.0, 1.0) * cl)
            val here = crt.local(ts)
            keys = cz.krechler.bombocut.model.cropEdited(keys, null, ts, c.look(ts), { kotlin.math.abs(crt.local(it.t) - here) < 0.025 }) { r }
        }
        return c.copy(crop = s.crop, keyframes = keys)
    }

    /** The same for picture and video layers (keyframes at the same part of the layer). */
    fun cropCopy(s: Overlay, o: Overlay): Overlay {
        if (!s.cropMoves) return o.copy(crop = s.crop, keys = o.keys.map { it.copy(crop = null) })
        val sl = maxOf(s.duration, 1e-6); val ol = maxOf(o.duration, 1e-6)
        fun at(f: Double) = s.cropAt(s.start + f.coerceIn(0.0, 1.0) * sl) ?: cz.krechler.bombocut.model.CropRect()
        var n = o.copy(crop = s.crop, keys = o.keys.map { it.copy(crop = at(it.t / ol)) })
        for (key in s.keys) {
            val r = key.crop ?: continue
            val now = o.start + (key.t / sl).coerceIn(0.0, 1.0) * ol
            val k = n.keyIndex(now)
            n = if (k != null) n.copy(keys = n.keys.toMutableList().also { it[k] = it[k].copy(crop = r) })
                else n.copy(keys = (n.keys + n.cutKey(now).copy(crop = r)).sortedBy { it.t })
        }
        return n
    }

    /** What `kind` copies from `s` onto `c` (iOS EditorModel.copy). */
    fun clip(kind: ApplyKind, s: Clip, c: Clip): Clip = when (kind) {
        ApplyKind.speed -> if (c.still) c else c.copy(speed = s.speed, speedCurve = s.speedCurve, pitchCorrect = s.pitchCorrect, smoothSlowMo = s.smoothSlowMo)
        ApplyKind.volume -> c.copy(volume = s.volume)
        ApplyKind.animation -> c.copy(anim = s.anim)
        ApplyKind.crop -> cropCopy(s, c)
        ApplyKind.filter -> c.copy(filter = s.filter)
        ApplyKind.fx -> c.withFXs(fxCopy(s.fxs, s.mediaFile, c.mediaFile))
        // a picture has no subject to follow and no sound to clean
        ApplyKind.mask -> if (c.still) c else c.copy(mask = s.mask)
        ApplyKind.motionBlur -> c.copy(motionBlurOn = s.motionBlurOn, motionBlur = s.motionBlur, blurDirection = s.blurDirection)
        ApplyKind.autoZoom -> c.copy(autoZoom = s.autoZoom)
        ApplyKind.speech -> if (c.still) c else c.copy(speech = cz.krechler.bombocut.model.SpeechFX.voiceCopy(s.speech, c.speech))
    }

    /**
     * What `kind` copies from the layer `s` onto `o` (iOS EditorModel.copyOverlay). `now`: where the playhead is, to
     * read a keyframed placement; `timeline`: the project's length (a slower video layer stops at its end).
     */
    fun overlay(kind: LayerApply, s: Overlay, o: Overlay, now: Double, timeline: Double): Overlay = when (kind) {
        LayerApply.mask -> when {
            !o.isMedia -> o
            // custom picks belong to the picture they were painted on
            s.mask?.kind == cz.krechler.bombocut.model.SubjectMask.Kind.custom && s.mask.picks != null && s.kind.mediaFile != o.kind.mediaFile -> o
            else -> o.copy(mask = s.mask)
        }
        LayerApply.speed -> if (o.kind.isVideo) o.withSpeed(s.speed, timeline) else o
        // a text skips the effects it doesn't take (VHS, Dadcam); no effect takes it off
        LayerApply.fx -> if (!o.isAdjustment) o.withFXs(fxCopy(s.fxs.filter { it.kind.fits(o) }, s.kind.mediaFile, o.kind.mediaFile)) else o
        LayerApply.crop -> if (o.isMedia && s.isMedia) cropCopy(s, o) else o
        LayerApply.autoZoom -> if (o.isAdjustment) o else o.copy(autoZoom = s.autoZoom)
        LayerApply.font -> if (!o.isText || !s.isText) o else o.copy(style = o.style.copy(
            font = s.style.font, fontName = s.style.fontName, fontWeight = s.style.fontWeight,
            // the Font tab also holds size and spacing
            size = s.style.size, tracking = s.style.tracking, lineSpacing = s.style.lineSpacing))
        LayerApply.textStyle -> if (!o.isText || !s.isText) o else o.copy(style = s.style.copy(x = o.style.x, y = o.style.y, rotation = o.style.rotation))
        LayerApply.adjust -> o.copy(effects = s.effects, filter = if (o.takesFilter && s.takesFilter) s.filter else o.filter)
        LayerApply.filter -> if (o.takesFilter) o.copy(filter = s.filter) else o
        // the look of the layer (iOS .overlayStyle): a text's look, blend, opacity (keyframes too), behind subject, way in / out
        LayerApply.style -> {
            var n = o
            if (s.isText && o.isText) n = n.copy(style = s.style.copy(x = o.style.x, y = o.style.y, rotation = o.style.rotation))
            if (!o.isAdjustment) n = n.copy(blend = s.blend, behindSubject = s.behindSubject)
            n.copy(opacity = s.opacity, keys = n.keys.map { it.copy(opacity = s.opacity) },
                   anim = if (o.isAdjustment) s.anim.fadesOnly else s.anim)
        }
        LayerApply.transform -> if (o.isAdjustment) o else {
            // the placement as it is at the playhead; keyframed moves come along (same times from the layer's start),
            // each keeping the target's own opacity
            val at = if (now >= s.start && now < s.end) now else s.start
            val pose = s.pose(at).first
            var n = if (s.keys.isEmpty()) o.copy(transform = pose, keys = o.keys.map { it.copy(transform = pose) })
                    else o.copy(transform = pose, keys = s.keys.map { k ->
                        // the layer keeps its own opacity and crop
                        k.copy(opacity = o.pose(o.start + k.t).second, crop = if (o.cropMoves) o.cropAt(o.start + k.t) ?: cz.krechler.bombocut.model.CropRect() else null) })
            if (s.isText && o.isText) n = n.copy(style = n.style.copy(x = s.style.x, y = s.style.y, rotation = s.style.rotation))
            n
        }
    }
}

/** Whether `c` can take clip setting `kind` from `s` (iOS 1.4.1 pickable): the toast counts and taps pick only these. */
fun ApplyKind.takes(s: Clip, c: Clip): Boolean = when (this) {
    ApplyKind.speed, ApplyKind.speech -> !c.still
    // a painted cut-out only fits the same footage
    ApplyKind.mask -> !c.still && !(s.mask?.kind == cz.krechler.bombocut.model.SubjectMask.Kind.custom && s.mask.picks != null && s.mediaFile != c.mediaFile)
    else -> true
}

/** Whether `o` can take layer setting `kind` from `s` (who takes it at all, and a painted cut-out only its own footage). */
fun LayerApply.takes(s: Overlay, o: Overlay): Boolean = takes(o) && !(this == LayerApply.fx && s.fxs.none { it.kind.fits(o) }) &&
    !(this == LayerApply.mask && s.mask?.kind == cz.krechler.bombocut.model.SubjectMask.Kind.custom && s.mask.picks != null && s.kind.mediaFile != o.kind.mediaFile)

/** Who takes a layer setting: texts for the font and text style, pictures and videos for the mask, videos for the
 *  speed, everything but texts for filters, texts too for Adjust (iOS 1.5). */
fun LayerApply.takes(o: Overlay): Boolean = when (this) {
    LayerApply.mask, LayerApply.crop -> o.isMedia
    LayerApply.speed -> o.kind.isVideo
    LayerApply.font, LayerApply.textStyle -> o.isText
    LayerApply.transform, LayerApply.fx, LayerApply.autoZoom -> !o.isAdjustment
    LayerApply.adjust -> o.takesFilter || o.isText
    LayerApply.filter -> o.takesFilter
    LayerApply.style -> true
}

/** What the picked layer's `kind` does to another layer, read now (the playhead for a keyframed placement). */
fun EditorModel.layerCopier(kind: LayerApply): ((Overlay) -> Overlay)? {
    val s = selectedOverlay ?: return null
    val now = currentTime
    val total = duration
    return { o -> ApplyCopy.overlay(kind, s, o, now, total) }
}

/** The picked layer's setting on every layer that takes it; one undo step. */
fun EditorModel.applyLayerAll(kind: LayerApply): ApplyOutcome? = layerPick(kind)?.let { runApply(everyone(it)) }

/** The picked sound's setting on every sound (iOS ApplyRow .soundSpeech / .soundFade). One undo step. */
fun EditorModel.applySoundAll(kind: SoundApply): ApplyOutcome? = soundPick(kind)?.let { runApply(everyone(it)) }

/** The picked sound's Remove noise on every sound (iOS ApplyRow .soundSpeech). One undo step. */
fun EditorModel.applySoundSpeechAll() = applySoundAll(SoundApply.speech)

private fun EditorModel.layerPick(kind: LayerApply): ApplyPick? {
    val s = selectedOverlay ?: return null
    val copy = layerCopier(kind) ?: return null
    return ApplyPick(s.id, emptySet(), target = if (kind.textsOnly) PickTarget.texts else PickTarget.layers,
                     layer = copy, can = { id -> project.overlays.firstOrNull { it.id == id }?.let { kind.takes(s, it) } == true })
}

private fun EditorModel.soundPick(kind: SoundApply): ApplyPick? {
    val s = selectedAudio ?: return null
    return ApplyPick(s.id, emptySet(), target = PickTarget.sounds, sound = { a -> kind.copy(s, a) })
}

/** The picked clip's `kind`, ready to pick clips for. */
fun EditorModel.clipPick(kind: ApplyKind): ApplyPick? {
    val s = selectedIndex?.let { project.clips[it] } ?: return null
    val copy = copier(kind) ?: return null
    return ApplyPick(s.id, emptySet(), copy, can = { id -> project.clips.firstOrNull { it.id == id }?.let { kind.takes(s, it) } == true })
}

/** Apply to > Pick overlays / Pick texts: taps on layers choose them, ✓ applies (iOS startPick for forOverlays). */
fun EditorModel.startLayerPick(kind: LayerApply) { layerPick(kind)?.let { applyPick = it } }

/** Apply to > Pick sounds (iOS startPick for forSounds). */
fun EditorModel.startSoundPick(kind: SoundApply) { soundPick(kind)?.let { applyPick = it } }

/** What one "Apply to" did (iOS 1.4.1): how many of the targets really changed and how many could take it. */
data class ApplyOutcome(val changed: Int, val eligible: Int) {
    /** What the toast says (the count only when something changed). */
    fun message(target: PickTarget): String =
        if (changed > 0) locf(when (target) {
            PickTarget.clips -> "Applied to %lld clips"
            PickTarget.layers -> "Applied to %lld overlays"
            PickTarget.texts -> "Applied to %lld texts"
            PickTarget.sounds -> "Applied to %lld sounds"
            PickTarget.any -> "Applied to %lld"
        }, changed)
        else loc(if (eligible > 0) "Nothing changed, they already have it" else "None of them can take it")
}

/** `a` with everything that can take it picked (the All button). */
internal fun EditorModel.everyone(a: ApplyPick): ApplyPick {
    val ids = when (a.target) {
        PickTarget.clips -> project.footage.map { it.id }
        PickTarget.layers, PickTarget.texts -> project.overlays.map { it.id }
        PickTarget.sounds -> project.audio.map { it.id }
        PickTarget.any -> cz.krechler.bombocut.model.CrossCopy.all(project).map { it.id }
    }
    return a.copy(picked = ids.filter { it != a.source && a.can(it) }.toSet())
}

/**
 * "Apply to" (All or the picked ones), one shared way for every panel (iOS 1.4.1 runApply). The change is worked out
 * first; only a real change is an undo step, and the toast says how many really took it.
 */
fun EditorModel.runApply(a: ApplyPick): ApplyOutcome {
    val ids = a.picked.filter { it != a.source && a.can(it) }.toSet()
    var changed = 0
    fun <T> give(x: T, id: java.util.UUID, f: (T) -> T): T = if (id !in ids) x else f(x).also { if (it != x) changed++ }
    if (a.target == PickTarget.any && a.cross != null) {
        val (n, skipped) = CrossCopy.copy(a.cross, a.source, ids, project, currentTime)
        val out = ApplyOutcome(ids.count { CrossCopy.differs(it, project, n) }, ids.size)
        val refs = ids.mapNotNull { CrossCopy.ref(it, project) }
        if (out.changed > 0) mutate { n.cleanStacks() }
        val done = if (out.changed == 0) out.message(a.target) else locf(when {
            refs.any { !it.sameType(refs[0]) } -> "Applied to %lld items"
            refs[0] is ItemRef.OfStack -> "Applied to %lld stacks"
            refs[0] is ItemRef.OfOverlay -> "Applied to %lld overlays"
            else -> "Applied to %lld clips"
        }, out.changed)
        toast(if (skipped > 0 && out.changed > 0) done + ". " + loc("Effects that don't fit there were left out.") else done)
        return out
    }
    val n = when (a.target) {
        PickTarget.any -> project
        PickTarget.clips -> project.copy(clips = project.clips.map { give(it, it.id, a.copy) })
        PickTarget.layers, PickTarget.texts -> project.copy(overlays = project.overlays.map { give(it, it.id, a.layer) })
        PickTarget.sounds -> project.copy(audio = project.audio.map { give(it, it.id, a.sound) })
    }
    if (changed > 0) mutate { n }
    return ApplyOutcome(changed, ids.size).also { toast(it.message(a.target)) }
}

/** The layer Apply to row (iOS ApplyRow for overlays): All overlays / texts and Pick overlays / texts, shown when
 *  another layer takes it. */
@Composable
fun LayerApplyRow(model: EditorModel, kind: LayerApply) {
    val o = model.selectedOverlay ?: return
    if (BasicMode.hides(kind) || model.project.overlays.none { it.id != o.id && kind.takes(o, it) }) return
    PickRow(if (kind.textsOnly) "All texts" else "All overlays", if (kind.textsOnly) "Pick texts" else "Pick overlays",
            { model.applyLayerAll(kind) }) { model.startLayerPick(kind) }
}

/** The sound Apply to row (iOS ApplyRow .soundSpeech / .soundFade): All sounds and Pick sounds. */
@Composable
fun SoundApplyRow(model: EditorModel, kind: SoundApply) {
    if (model.selectedAudio == null || model.project.audio.size < 2) return
    PickRow("All sounds", "Pick sounds", { model.applySoundAll(kind) }) { model.startSoundPick(kind) }
}

/** "Apply to" with an All button and a Pick button (the panel steps aside while you pick). */
@Composable
private fun PickRow(all: String, pick: String, onAll: () -> Unit, onPick: () -> Unit) {
    val close = LocalClosePanel.current
    Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = androidx.compose.ui.unit.TextUnit(12f, androidx.compose.ui.unit.TextUnitType.Sp))
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
        for ((t, a) in listOf(all to onAll, pick to { onPick(); close() }))
            Text(loc(t), color = Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
                 textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                 modifier = Modifier.weight(1f).background(Theme.panel2, RoundedCornerShape(50)).clickable { a() }
                     .padding(vertical = 10.dp))
    }
}

/** The picked clip's setting on every clip (a picked layer's filter on every picture and video layer); one undo step. */
fun EditorModel.applyToAll(kind: ApplyKind): ApplyOutcome? {
    if (kind == ApplyKind.filter && selectedOverlay != null) return applyLayerAll(LayerApply.filter)
    return clipPick(kind)?.let { runApply(everyone(it)) }
}

/** With no filter on, another clip (or layer) still has one: "Apply to" then takes theirs off (iOS 1.4.1). */
val EditorModel.othersHaveFilter: Boolean
    get() = if (selectedOverlay != null) project.overlays.any { it.id != selectedOverlayID && it.takesFilter && it.filter != null }
            else project.clips.any { it.id != selectedClipID && it.filter != null }

/** What a pick chooses: clips, layers, only texts, or sounds (iOS picksClips / picksLayers / textsOnly / forSounds). */
enum class PickTarget { clips, layers, texts, sounds, any;
    val hint: String get() = when (this) {
        any -> "Tap where to apply it"
        clips -> "Tap the clips to apply it to"
        layers -> "Tap the overlays to apply it to"
        texts -> "Tap the texts to apply it to"
        sounds -> "Tap the sounds to apply it to"
    }
}

/** Picking clips, layers or sounds by hand for Apply to (iOS PickSession): `copy` / `layer` / `sound` puts the setting
 *  on one of them, `can` says what may be picked. */
data class ApplyPick(val source: java.util.UUID, val picked: Set<java.util.UUID>, val copy: (Clip) -> Clip = { it },
                     val target: PickTarget = PickTarget.clips, val layer: (Overlay) -> Overlay = { it },
                     val sound: (AudioItem) -> AudioItem = { it }, val can: (java.util.UUID) -> Boolean = { true },
                     /** A hint of its own (Pick cuts); null: the target's. */
                     val hintText: String? = null,
                     /** Picking cuts for a transition: the cuts are tapped, not the clips (iOS 1.4.1). */
                     val cuts: Boolean = false,
                     /** iOS 1.5 24: a setting picked onto any kind (clips, layers, Stacks). */
                     val cross: cz.krechler.bombocut.model.CopyProp? = null) {
    val hint: String get() = hintText ?: target.hint
    /** A tap on `id` of this kind: picks it or lets it go (never the source, never one that can't take it). */
    fun tapped(id: java.util.UUID): ApplyPick = when {
        id == source -> this
        id in picked -> copy(picked = picked - id)
        can(id) -> copy(picked = picked + id)
        else -> this
    }
}

fun EditorModel.startApplyPick(copy: (Clip) -> Clip) {
    val id = selectedClipID ?: return
    applyPick = ApplyPick(id, emptySet(), copy)
}

/** ✓: the tapped clips, layers or sounds take the setting, one undo step (nothing tapped: nothing happens). */
fun EditorModel.finishApplyPick() {
    val a = applyPick ?: return
    applyPick = null
    if (a.picked.isNotEmpty()) runApply(a)
    when (a.target) {
        PickTarget.clips -> selectedClipID = a.source
        PickTarget.layers, PickTarget.texts -> selectedOverlayID = a.source
        PickTarget.sounds -> selectedAudioID = a.source
        PickTarget.any -> when (cz.krechler.bombocut.model.CrossCopy.ref(a.source, project)) {
            is cz.krechler.bombocut.model.ItemRef.OfClip -> selectedClipID = a.source
            is cz.krechler.bombocut.model.ItemRef.OfOverlay -> selectedOverlayID = a.source
            is cz.krechler.bombocut.model.ItemRef.OfStack -> selectedStackID = a.source
            null -> {}
        }
    }
}

/** Copy to > Pick (iOS 1.5 24): taps on clips, layers and Stacks choose them, ✓ copies the setting there. */
fun EditorModel.startCrossPick(prop: cz.krechler.bombocut.model.CopyProp) {
    val src = crossSource ?: return
    val takers = cz.krechler.bombocut.model.CrossCopy.takers(prop, src, project, currentTime).map { it.id }.toSet()
    applyPick = ApplyPick(src, emptySet(), target = PickTarget.any, can = { it in takers }, cross = prop)
    selectedClipID = null; selectedOverlayID = null; selectedStackID = null
}

/** The setting `kind` of the picked clip, ready to put on others. */
fun EditorModel.copier(kind: ApplyKind): ((Clip) -> Clip)? {
    val s = selectedIndex?.let { project.clips[it] } ?: return null
    return { c -> ApplyCopy.clip(kind, s, c) }
}

/** The Apply to row: shown with something else to take it (never on a Stack). */
@Composable
fun ApplyAllRow(model: EditorModel, kind: ApplyKind) {
    if (model.selectedStack != null || BasicMode.hides(kind)) return
    // a layer's filter: the layer row (All overlays / Pick overlays)
    if (kind == ApplyKind.filter && model.selectedOverlay != null) { LayerApplyRow(model, LayerApply.filter); return }
    if (model.selectedIndex == null || model.project.footage.size < 2) return
    Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = androidx.compose.ui.unit.TextUnit(12f, androidx.compose.ui.unit.TextUnitType.Sp))
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
        Text(loc("All clips"), color = Color.White, fontWeight = FontWeight.Bold,
             textAlign = androidx.compose.ui.text.style.TextAlign.Center,
             modifier = Modifier.weight(1f).background(Theme.panel2, RoundedCornerShape(50)).clickable { model.applyToAll(kind) }
                 .padding(vertical = 10.dp))
        PickClipsButton(model) { model.clipPick(kind)?.let { model.applyPick = it } != null }
    }
}

/** "Pick clips": the panel steps aside, taps on clips choose them, ✓ in the tool row applies. `start` begins the pick
 *  (false: nothing to pick for). */
@Composable
fun androidx.compose.foundation.layout.RowScope.PickClipsButton(model: EditorModel, start: () -> Boolean) {
    val close = LocalClosePanel.current
    Text(loc("Pick clips"), color = Color.White, fontWeight = FontWeight.Bold,
         textAlign = androidx.compose.ui.text.style.TextAlign.Center,
         modifier = Modifier.weight(1f).background(Theme.panel2, RoundedCornerShape(50)).clickable { if (start()) close() }
             .padding(vertical = 10.dp))
}

/** Closes the open panel (the editor provides it). */
val LocalClosePanel = androidx.compose.runtime.staticCompositionLocalOf<() -> Unit> { {} }

/** The picked text's look on every text (iOS ApplyRow .textStyle): font, colors, size, outline, shadow, box...; each
 *  keeps its own place and turn. One undo step. */
fun EditorModel.applyTextStyleAll() = applyLayerAll(LayerApply.textStyle)

/** The picked sound's fades on every sound (iOS ApplyRow .soundFade). One undo step. */
fun EditorModel.applySoundFadesAll() = applySoundAll(SoundApply.fade)

/** An "Apply to" row with one All button. */
@Composable
fun ApplyAllButton(title: String, action: () -> Unit) {
    Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = androidx.compose.ui.unit.TextUnit(12f, androidx.compose.ui.unit.TextUnitType.Sp))
    Text(loc(title), color = Color.White, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
         modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(50)).clickable(onClick = action).padding(vertical = 10.dp))
}

/** The picked item for copying anywhere: a layer, a Stack or a clip. */
val EditorModel.crossSource: java.util.UUID? get() = selectedOverlayID ?: selectedStackID ?: selectedClipID

/** Everything of the picked item's own kind, itself too: clips, Stacks, adjustment layers or the other layers. */
fun EditorModel.crossOwnKind(): List<java.util.UUID> {
    val src = crossSource ?: return emptyList()
    val me = CrossCopy.ref(src, project) ?: return emptyList()
    fun adjusts(id: java.util.UUID) = project.overlays.firstOrNull { it.id == id }?.isAdjustment
    return CrossCopy.all(project).filter { it.sameType(me) && adjusts(it.id) == adjusts(src) }.map { it.id }
}

/** Apply to > All (iOS applyToAll): the picked item's setting on everything of its own kind that takes it; one undo step. */
fun EditorModel.applyCrossAll(prop: CopyProp): ApplyOutcome? {
    val src = crossSource ?: return null
    val takers = CrossCopy.takers(prop, src, project, currentTime).map { it.id }.toSet()
    return runApply(ApplyPick(src, crossOwnKind().filter { it != src }.toSet(), target = PickTarget.any, can = { it in takers }, cross = prop))
}

/**
 * "Apply to" for a setting that goes between clips, layers and Stacks (iOS ApplyRow with a copyProp): All of the picked
 * item's own kind, and Pick for any of them that can take it. Shown when something else can.
 */
@Composable
fun AnyApplyRow(model: EditorModel, prop: CopyProp) {
    val src = model.crossSource ?: return
    val p = model.project
    val me = CrossCopy.ref(src, p) ?: return
    if (CrossCopy.takers(prop, src, p, model.currentTime).isEmpty()) return
    val mine = model.crossOwnKind()
    val all = when (me) {
        is ItemRef.OfClip -> "All clips"
        is ItemRef.OfStack -> "All stacks"
        is ItemRef.OfOverlay -> if (model.selectedOverlay?.isAdjustment == true) "All adjustment layers" else "All overlays"
    }
    val close = LocalClosePanel.current
    androidx.compose.foundation.layout.Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = 13.sp)
        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
            @Composable fun button(title: String, icon: androidx.compose.ui.graphics.vector.ImageVector, tap: () -> Unit) =
                Row(Modifier.weight(1f).height(38.dp).background(Theme.panel2, RoundedCornerShape(50)).clickable(onClick = tap).padding(horizontal = 10.dp),
                    verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp, androidx.compose.ui.Alignment.CenterHorizontally)) {
                    androidx.compose.material3.Icon(icon, null, tint = Color.White, modifier = Modifier.size(17.dp))
                    FitText(loc(title), Color.White, 15.sp)
                }
            if (mine.size > 1) button(all, Icons.Filled.Layers) { model.applyCrossAll(prop) }
            button("Pick", Icons.Filled.TouchApp) { model.startCrossPick(prop); close() }
        }
    }
}

/**
 * Copy to other kinds (iOS 1.5 24 CopyAnywhere): the picked item's setting on every clip, layer, adjustment layer or
 * Stack of another kind that takes it, one button per kind (its own kind keeps the panel's richer Apply to). Effects a
 * target can't take are left out (a note says so). One undo step.
 */
@Composable
fun CrossCopyRow(model: EditorModel, prop: cz.krechler.bombocut.model.CopyProp) {
    val src = model.crossSource ?: return
    val p = model.project
    val me = cz.krechler.bombocut.model.CrossCopy.ref(src, p) ?: return
    val takers = cz.krechler.bombocut.model.CrossCopy.takers(prop, src, p, model.currentTime)
    val meAdj = p.overlays.firstOrNull { it.id == src }?.isAdjustment
    fun group(r: cz.krechler.bombocut.model.ItemRef): String = when (r) {
        is cz.krechler.bombocut.model.ItemRef.OfClip -> "All clips"
        is cz.krechler.bombocut.model.ItemRef.OfStack -> "All stacks"
        is cz.krechler.bombocut.model.ItemRef.OfOverlay -> if (p.overlays.firstOrNull { it.id == r.id }?.isAdjustment == true) "All adjustment layers" else "All overlays"
    }
    val mine = group(me)
    // Stacks copy among themselves here too (their own panels have no Apply to)
    val groups = takers.groupBy { group(it) }.filterKeys { it != mine || me is cz.krechler.bombocut.model.ItemRef.OfStack }
    if (groups.isEmpty()) return
    Text(loc("Copy to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = androidx.compose.ui.unit.TextUnit(12f, androidx.compose.ui.unit.TextUnitType.Sp))
    val close = LocalClosePanel.current
    Row(Modifier.fillMaxWidth().horizontalScroll(androidx.compose.foundation.rememberScrollState()), horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        // one by one, any kind (the panel steps aside while you pick)
        Text(loc("Pick"), color = Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
             modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable { model.startCrossPick(prop); close() }
                 .padding(horizontal = 14.dp, vertical = 10.dp))
        for ((title, refs) in groups) {
            Text(loc(title), color = Color.White, fontWeight = FontWeight.Bold, maxLines = 1,
                 modifier = Modifier.background(Theme.panel2, RoundedCornerShape(50)).clickable {
                     val (n, skipped) = cz.krechler.bombocut.model.CrossCopy.copy(prop, src, refs.map { it.id }.toSet(), model.project, model.currentTime)
                     if (n != model.project) model.mutate { n.cleanStacks() }
                     model.toast(if (skipped > 0) loc("Done. Effects that don't fit there were left out.") else loc("Done"))
                 }.padding(horizontal = 14.dp, vertical = 10.dp))
        }
    }
}
