// "Apply to all" for more panels (iOS ApplyRow / EditorModel.copy): the picked clip's speed, volume, way in / out,
// crop, filter, mask, motion blur, AutoZoom or speech on every clip or the clips you pick, a layer's filter, mask,
// speed, placement or font on every layer, a sound's speech on every sound. iOS can also pick layers and sounds by
// hand; Android has the All button for those.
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
import cz.krechler.bombocut.model.Clip
import cz.krechler.bombocut.model.Overlay

enum class ApplyKind { speed, volume, animation, crop, filter, mask, motionBlur, autoZoom, speech }

/** Layer settings that go to other layers (iOS ApplyKind .overlayMask / .overlaySpeed / .overlayTransform / .textFont). */
enum class LayerApply { mask, speed, transform, font }

object ApplyCopy {
    /** What `kind` copies from `s` onto `c` (iOS EditorModel.copy). */
    fun clip(kind: ApplyKind, s: Clip, c: Clip): Clip = when (kind) {
        ApplyKind.speed -> if (c.still) c else c.copy(speed = s.speed, speedCurve = s.speedCurve, pitchCorrect = s.pitchCorrect)
        ApplyKind.volume -> c.copy(volume = s.volume)
        ApplyKind.animation -> c.copy(anim = s.anim)
        ApplyKind.crop -> c.copy(crop = s.crop)
        ApplyKind.filter -> c.copy(filter = s.filter)
        // a picture has no subject to follow and no sound to clean
        ApplyKind.mask -> if (c.still) c else c.copy(mask = s.mask)
        ApplyKind.motionBlur -> c.copy(motionBlurOn = s.motionBlurOn, motionBlur = s.motionBlur, blurDirection = s.blurDirection)
        ApplyKind.autoZoom -> c.copy(autoZoom = s.autoZoom)
        ApplyKind.speech -> if (c.still) c else c.copy(speech = s.speech)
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

/** Who takes a layer setting: texts for the font, pictures and videos for the mask, videos for the speed. */
fun LayerApply.takes(o: Overlay): Boolean = when (this) {
    LayerApply.mask -> o.isMedia
    LayerApply.speed -> o.kind.isVideo
    LayerApply.font -> o.isText
    LayerApply.transform -> !o.isAdjustment
}

/** The picked layer's setting on every layer that takes it; one undo step. */
fun EditorModel.applyLayerAll(kind: LayerApply) {
    val s = selectedOverlay ?: return
    val now = currentTime
    val n = project.copy(overlays = project.overlays.map { if (it.id == s.id) it else ApplyCopy.overlay(kind, s, it, now, duration) })
    if (n != project) mutate { n }
}

/** The picked sound's Remove noise on every sound (iOS ApplyRow .soundSpeech). One undo step. */
fun EditorModel.applySoundSpeechAll() {
    val s = selectedAudio ?: return
    val n = project.copy(audio = project.audio.map { if (it.id == s.id) it else it.copy(speech = s.speech) })
    if (n != project) mutate { n }
}

/** The layer Apply to row: shown when another layer takes it. */
@Composable
fun LayerApplyRow(model: EditorModel, kind: LayerApply) {
    val o = model.selectedOverlay ?: return
    if (model.project.overlays.none { it.id != o.id && kind.takes(it) }) return
    ApplyAllButton(if (kind == LayerApply.font) "All texts" else "All overlays") { model.applyLayerAll(kind) }
}

/** The picked clip's setting on every clip (a picked layer's filter on every picture and video layer); one undo step. */
fun EditorModel.applyToAll(kind: ApplyKind) {
    if (kind == ApplyKind.filter) selectedOverlay?.let { s ->
        if (!s.takesFilter) return
        val n = project.copy(overlays = project.overlays.map { if (it.isMedia && it.id != s.id) it.copy(filter = s.filter) else it })
        if (n != project) mutate { n }
        return
    }
    val i = selectedIndex ?: return
    val s = project.clips[i]
    val n = project.copy(clips = project.clips.map { if (it.id == s.id) it else ApplyCopy.clip(kind, s, it) })
    if (n != project) mutate { n }
}

/** Picking clips by hand for Apply to (iOS PickSession): `copy` puts the setting on one clip. */
data class ApplyPick(val source: java.util.UUID, val picked: Set<java.util.UUID>, val copy: (Clip) -> Clip)

fun EditorModel.startApplyPick(copy: (Clip) -> Clip) {
    val id = selectedClipID ?: return
    applyPick = ApplyPick(id, emptySet(), copy)
}

/** ✓: the tapped clips take the setting, one undo step. */
fun EditorModel.finishApplyPick() {
    val a = applyPick ?: return
    applyPick = null
    val n = project.copy(clips = project.clips.map { if (it.id in a.picked) a.copy(it) else it })
    if (n != project) mutate { n }
    selectedClipID = a.source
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
    val layer = kind == ApplyKind.filter && model.selectedOverlay != null
    if (!layer && model.selectedIndex == null) return
    val count = if (layer) model.project.overlays.count { it.isMedia } else model.project.clips.size
    if (count < 2) return
    Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = androidx.compose.ui.unit.TextUnit(12f, androidx.compose.ui.unit.TextUnitType.Sp))
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp), modifier = Modifier.fillMaxWidth()) {
        Text(loc(if (layer) "All overlays" else "All clips"), color = Color.White, fontWeight = FontWeight.Bold,
             textAlign = androidx.compose.ui.text.style.TextAlign.Center,
             modifier = Modifier.weight(1f).background(Theme.panel2, RoundedCornerShape(50)).clickable { model.applyToAll(kind) }
                 .padding(vertical = 10.dp))
        if (!layer) PickClipsButton(model) { model.copier(kind) }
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
fun EditorModel.applyTextStyleAll() {
    val s = selectedOverlay?.takeIf { it.isText } ?: return
    val n = project.copy(overlays = project.overlays.map { o ->
        if (!o.isText || o.id == s.id) o else o.copy(style = s.style.copy(x = o.style.x, y = o.style.y, rotation = o.style.rotation))
    })
    if (n != project) mutate { n }
}

/** The picked sound's fades on every sound (iOS ApplyRow .soundFade). One undo step. */
fun EditorModel.applySoundFadesAll() {
    val s = selectedAudio ?: return
    val n = project.copy(audio = project.audio.map { if (it.id == s.id) it else it.copy(fadeIn = s.fadeIn, fadeOut = s.fadeOut) })
    if (n != project) mutate { n }
}

/** An "Apply to" row with one All button. */
@Composable
fun ApplyAllButton(title: String, action: () -> Unit) {
    Text(loc("Apply to").uppercase(), color = Theme.muted, fontWeight = FontWeight.SemiBold, fontSize = androidx.compose.ui.unit.TextUnit(12f, androidx.compose.ui.unit.TextUnitType.Sp))
    Text(loc(title), color = Color.White, fontWeight = FontWeight.Bold, textAlign = androidx.compose.ui.text.style.TextAlign.Center,
         modifier = Modifier.fillMaxWidth().background(Theme.panel2, RoundedCornerShape(50)).clickable(onClick = action).padding(vertical = 10.dp))
}
