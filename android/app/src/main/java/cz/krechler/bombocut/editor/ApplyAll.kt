// "Apply to all" for more panels (iOS ApplyRow / EditorModel.copy): the picked clip's speed, volume, way in / out,
// crop, filter, mask, motion blur, AutoZoom or speech on every clip or the clips you pick, a layer's filter, mask,
// speed, placement, font, text style, Adjust or look on every layer or the layers you pick, a sound's speech or fades
// on every sound or the sounds you pick.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.Theme
import cz.krechler.bombocut.app.loc
import cz.krechler.bombocut.model.AudioItem
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay

enum class ApplyKind { speed, volume, animation, crop, filter, mask, motionBlur, autoZoom, speech }

/** Layer settings that go to other layers (iOS ApplyKind .overlayMask / .overlaySpeed / .overlayTransform / .textFont /
 *  .textStyle / .overlayAdjust / .overlayFilter / .overlayStyle). */
enum class LayerApply { mask, speed, transform, font, textStyle, adjust, filter, style;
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
    /** What `kind` copies from `s` onto `c` (iOS EditorModel.copy). */
    fun clip(kind: ApplyKind, s: Clip, c: Clip): Clip = when (kind) {
        ApplyKind.speed -> if (c.still) c else c.copy(speed = s.speed, speedCurve = s.speedCurve, pitchCorrect = s.pitchCorrect, smoothSlowMo = s.smoothSlowMo)
        ApplyKind.volume -> c.copy(volume = s.volume)
        ApplyKind.animation -> c.copy(anim = s.anim)
        ApplyKind.crop -> c.copy(crop = s.crop)
        ApplyKind.filter -> c.copy(filter = s.filter)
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
        LayerApply.font -> if (!o.isText || !s.isText) o else o.copy(style = o.style.copy(
            font = s.style.font, fontName = s.style.fontName, fontWeight = s.style.fontWeight,
            // the Font tab also holds size and spacing
            size = s.style.size, tracking = s.style.tracking, lineSpacing = s.style.lineSpacing))
        LayerApply.textStyle -> if (!o.isText || !s.isText) o else o.copy(style = s.style.copy(x = o.style.x, y = o.style.y, rotation = o.style.rotation))
        LayerApply.adjust -> if (o.isText) o else o.copy(effects = s.effects, filter = if (o.takesFilter) s.filter else o.filter)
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
                    else o.copy(transform = pose, keys = s.keys.map { k -> k.copy(opacity = o.pose(o.start + k.t).second) })
            if (s.isText && o.isText) n = n.copy(style = n.style.copy(x = s.style.x, y = s.style.y, rotation = s.style.rotation))
            n
        }
    }
}

/** Who takes a layer setting: texts for the font and text style, pictures and videos for the mask, videos for the
 *  speed, everything but texts for Adjust and filters. */
fun LayerApply.takes(o: Overlay): Boolean = when (this) {
    LayerApply.mask -> o.isMedia
    LayerApply.speed -> o.kind.isVideo
    LayerApply.font, LayerApply.textStyle -> o.isText
    LayerApply.transform -> !o.isAdjustment
    LayerApply.adjust, LayerApply.filter -> o.takesFilter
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
fun EditorModel.applyLayerAll(kind: LayerApply) {
    val s = selectedOverlay ?: return
    val copy = layerCopier(kind) ?: return
    val n = project.copy(overlays = project.overlays.map { if (it.id == s.id) it else copy(it) })
    if (n != project) mutate { n }
}

/** The picked sound's setting on every sound (iOS ApplyRow .soundSpeech / .soundFade). One undo step. */
fun EditorModel.applySoundAll(kind: SoundApply) {
    val s = selectedAudio ?: return
    val n = project.copy(audio = project.audio.map { if (it.id == s.id) it else kind.copy(s, it) })
    if (n != project) mutate { n }
}

/** The picked sound's Remove noise on every sound (iOS ApplyRow .soundSpeech). One undo step. */
fun EditorModel.applySoundSpeechAll() = applySoundAll(SoundApply.speech)

/** Apply to > Pick overlays / Pick texts: taps on layers choose them, ✓ applies (iOS startPick for forOverlays). */
fun EditorModel.startLayerPick(kind: LayerApply) {
    val s = selectedOverlay ?: return
    val copy = layerCopier(kind) ?: return
    applyPick = ApplyPick(s.id, emptySet(), target = if (kind.textsOnly) PickTarget.texts else PickTarget.layers,
                          layer = copy, can = { id -> project.overlays.firstOrNull { it.id == id }?.let(kind::takes) == true })
}

/** Apply to > Pick sounds (iOS startPick for forSounds). */
fun EditorModel.startSoundPick(kind: SoundApply) {
    val s = selectedAudio ?: return
    applyPick = ApplyPick(s.id, emptySet(), target = PickTarget.sounds, sound = { a -> kind.copy(s, a) })
}

/** The layer Apply to row (iOS ApplyRow for overlays): All overlays / texts and Pick overlays / texts, shown when
 *  another layer takes it. */
@Composable
fun LayerApplyRow(model: EditorModel, kind: LayerApply) {
    val o = model.selectedOverlay ?: return
    if (model.project.overlays.none { it.id != o.id && kind.takes(it) }) return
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
fun EditorModel.applyToAll(kind: ApplyKind) {
    if (kind == ApplyKind.filter) selectedOverlay?.let { s ->
        if (s.takesFilter) applyLayerAll(LayerApply.filter)
        return
    }
    val i = selectedIndex ?: return
    val s = project.clips[i]
    val n = project.copy(clips = project.clips.map { if (it.id == s.id) it else ApplyCopy.clip(kind, s, it) })
    if (n != project) mutate { n }
}

/** What a pick chooses: clips, layers, only texts, or sounds (iOS picksClips / picksLayers / textsOnly / forSounds). */
enum class PickTarget { clips, layers, texts, sounds;
    val hint: String get() = when (this) {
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
                     val hintText: String? = null) {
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

/** ✓: the tapped clips take the setting, one undo step. */
fun EditorModel.finishApplyPick() {
    val a = applyPick ?: return
    applyPick = null
    val n = when (a.target) {
        PickTarget.clips -> project.copy(clips = project.clips.map { if (it.id in a.picked) a.copy(it) else it })
        PickTarget.layers, PickTarget.texts -> project.copy(overlays = project.overlays.map { if (it.id in a.picked) a.layer(it) else it })
        PickTarget.sounds -> project.copy(audio = project.audio.map { if (it.id in a.picked) a.sound(it) else it })
    }
    if (n != project) mutate { n }
    when (a.target) {
        PickTarget.clips -> selectedClipID = a.source
        PickTarget.layers, PickTarget.texts -> selectedOverlayID = a.source
        PickTarget.sounds -> selectedAudioID = a.source
    }
}

/** The setting `kind` of the picked clip, ready to put on others. */
fun EditorModel.copier(kind: ApplyKind): ((Clip) -> Clip)? {
    val s = selectedIndex?.let { project.clips[it] } ?: return null
    return { c -> ApplyCopy.clip(kind, s, c) }
}

/** The Apply to row: shown with something else to take it (never on a Stack). */
@Composable
fun ApplyAllRow(model: EditorModel, kind: ApplyKind) {
    if (model.selectedStack != null) return
    // a layer's filter: the layer row (All overlays / Pick overlays)
    if (kind == ApplyKind.filter && model.selectedOverlay != null) { LayerApplyRow(model, LayerApply.filter); return }
    if (model.selectedIndex == null || model.project.clips.size < 2) return
    Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = androidx.compose.ui.unit.TextUnit(12f, androidx.compose.ui.unit.TextUnitType.Sp))
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
        Text(loc("All clips"), color = Color.White, fontWeight = FontWeight.Bold,
             textAlign = androidx.compose.ui.text.style.TextAlign.Center,
             modifier = Modifier.weight(1f).background(Theme.panel2, RoundedCornerShape(50)).clickable { model.applyToAll(kind) }
                 .padding(vertical = 10.dp))
        PickClipsButton(model) { model.copier(kind) }
    }
}

/** "Pick clips": the panel steps aside, taps on clips choose them, ✓ in the tool row applies. */
@Composable
fun androidx.compose.foundation.layout.RowScope.PickClipsButton(model: EditorModel, copy: () -> ((Clip) -> Clip)?) {
    val close = LocalClosePanel.current
    Text(loc("Pick clips"), color = Color.White, fontWeight = FontWeight.Bold,
         textAlign = androidx.compose.ui.text.style.TextAlign.Center,
         modifier = Modifier.weight(1f).background(Theme.panel2, RoundedCornerShape(50)).clickable {
             copy()?.let { model.startApplyPick(it); close() }
         }.padding(vertical = 10.dp))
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
