// The editor's bottom toolbar, one set of tools per kind of selection, like iOS EditorView.swift (clipTools,
// overlayTools, captionTools, audioTools and the "nothing picked" row). Each tool opens a panel by its name (see
// SheetRoutes.kt) or does its edit right away. Order follows iOS.
package cz.krechler.bombocut.editor

import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.filled.AutoFixHigh
import androidx.compose.material.icons.filled.AcUnit
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.AspectRatio
import androidx.compose.material.icons.filled.Brush
import androidx.compose.material.icons.filled.CallMerge
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.Compare
import androidx.compose.material.icons.filled.FilterNone
import androidx.compose.material.icons.filled.FlipToBack
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.LayersClear
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.OpenWith
import androidx.compose.material.icons.filled.VerticalAlignBottom
import androidx.compose.material.icons.filled.VerticalAlignTop
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.Mic
import androidx.compose.material.icons.filled.Equalizer
import androidx.compose.material.icons.filled.RecordVoiceOver
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.Waves
import androidx.compose.material.icons.filled.ZoomIn
import androidx.compose.material.icons.filled.Person
import androidx.compose.material.icons.filled.GpsFixed
import androidx.compose.material.icons.filled.Vibration
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.FastRewind
import cz.krechler.bombocut.app.Theme
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.PhotoFilter
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.VolumeOff
import androidx.compose.foundation.background
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.app.loc
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.model.OverlayKind
import kotlinx.coroutines.launch

/** What the toolbar needs from the editor screen besides the model. */
class ToolActions(
    /** Opens a panel by its route name (SheetRoutes.kt). */
    val open: (String) -> Unit,
    /** Pauses the preview (tools that change the picture pause first, like iOS model.pause()). */
    val pause: () -> Unit,
    val addSound: () -> Unit,
    val addPicture: () -> Unit,
    /** Moves the playhead and the preview there (the Transition tool shows the cut it opens). */
    val scrub: (Double) -> Unit = {},
    /** Voiceover mode (asks for the mic first). */
    val voiceover: () -> Unit = {},
)

val Red = Color(0xFFFF453A)

@Composable
fun ToolRow(model: EditorModel, act: ToolActions) {
    val ui = model.layerUi
    // a new pick: the last tool's note goes away
    androidx.compose.runtime.LaunchedEffect(model.selectedClipID, model.selectedOverlayID, model.selectedAudioID) { ui.note = null }
    ui.note?.let {
        androidx.compose.material3.Text(it, color = cz.krechler.bombocut.app.Theme.muted, fontSize = androidx.compose.ui.unit.TextUnit(13f, androidx.compose.ui.unit.TextUnitType.Sp),
            modifier = Modifier.padding(horizontal = 16.dp))
    }
    // picking clips for a Stack: the pick bar instead of the tools
    if (model.stackPick != null) { StackPickBar(model, act.scrub); return }
    // picking the subject to track, or measuring shake / tracking: ✕, what is happening, ✓
    if (model.motionUi.picking || model.motionUi.analysis != null) {
        androidx.compose.foundation.layout.Box(Modifier.fillMaxWidth().height(72.dp), contentAlignment = androidx.compose.ui.Alignment.Center) { MotionBar(model) }
        return
    }
    // Slip: just ✕ and ✓ (a drag on the timeline slides the footage)
    if (ui.slip != null) {
        androidx.compose.foundation.layout.Box(Modifier.fillMaxWidth().height(72.dp), contentAlignment = androidx.compose.ui.Alignment.Center) { SlipBar(model) }
        return
    }
    Row(
        Modifier.fillMaxWidth().height(72.dp).horizontalScroll(rememberScrollState()).padding(horizontal = 10.dp),
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        val audio = model.selectedAudio
        val overlay = model.selectedOverlay
        val cue = model.selectedCue
        when {
            audio != null -> AudioTools(model, act, audio)
            overlay != null -> when (overlay.kind) {
                is OverlayKind.Text -> TextTools(model, act, overlay)
                is OverlayKind.Video -> VideoLayerTools(model, act, overlay)
                else -> PictureTools(model, act, overlay)
            }
            cue != null -> CaptionTools(model, act, cue.first, cue.second)
            model.selectedStack != null -> StackTools(model, act, model.selectedStack!!)
            model.selectedIndex != null -> ClipTools(model, act, model.selectedIndex!!)
            else -> NothingTools(model, act)
        }
    }
}

/** Nothing picked: what can be added at the playhead (iOS: the island's + buttons and the project tools). */
@Composable
fun NothingTools(model: EditorModel, act: ToolActions) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.split() }
    ToolButton(Icons.Filled.ClosedCaption, "Captions") { act.pause(); act.open("captions") }
    ToolButton(Icons.Filled.TextFields, "Text") { act.pause(); model.addText(); act.open("text") }
    ToolButton(Icons.Filled.MusicNote, "Audio") { act.addSound() }
    if (model.project.clips.isNotEmpty()) {
        ToolButton(Icons.Filled.Mic, "Voiceover") { act.voiceover() }
        ToolButton(Icons.Filled.Equalizer, "Auto Mix", if (model.project.autoMix != null) Theme.accent else Color.White) { act.pause(); act.open("autoMix") }
    }
    if (model.project.clips.size > 1) ToolButton(Icons.Filled.Layers, "Stack") { act.open(""); model.startStackPick() }
    ToolButton(Icons.Filled.Image, "Overlay") { act.addPicture() }
    ToolButton(Icons.Filled.AspectRatio, "Aspect") { act.open("canvas") }
    ToolButton(Icons.Filled.FlipToBack, "Background") { act.open("background") }
}

/** A clip in the main track (iOS clipTools). */
@Composable
fun ClipTools(model: EditorModel, act: ToolActions, i: Int) {
    // a clip inside an open Stack: close it again from here
    model.project.stack(model.project.clips[i].id)?.let { st ->
        ToolButton(Icons.Filled.Layers, "Close stack") { model.toggleStackOpen(st.id, act.scrub) }
    }
    ToolButton(Icons.Filled.ContentCut, "Split") { model.split() }
    ToolButton(Icons.Filled.Tune, "Adjust") { act.pause(); act.open("adjust") }
    ToolButton(Icons.Filled.PhotoFilter, "Filters") { act.pause(); act.open("filters") }
    ToolButton(Icons.Filled.AutoFixHigh, "Effects", if (model.project.clips[i].fx == null) Color.White else Theme.accent) {
        act.pause(); model.layerUi.note = null; act.open("fx")
    }
    // an old project's clip with clips inside it
    if (model.project.clips[i].stack != null) ToolButton(Icons.Filled.LayersClear, "Unstack") { model.unstackSelected() }
    ToolButton(Icons.Filled.Speed, "Speed") { act.pause(); act.open("speed") }
    if (model.canSlip) ToolButton(Icons.Filled.SwapHoriz, "Slip") { act.pause(); act.open(""); model.startSlip() }
    ToolButton(Icons.Filled.OpenWith, "Transform") { act.pause(); act.open("transform") }
    ToolButton(Icons.Filled.ZoomIn, "AutoZoom", if (model.project.clips[i].autoZoom != null) Theme.accent else Color.White) { act.pause(); act.open("autoZoom") }
    if (!model.project.clips[i].still) ToolButton(Icons.Filled.ClosedCaption, "Captions") { act.pause(); model.openClipCaptions(act.open) }
    // Track: picking the subject first (the panel shows once it is tracked); Stabilize: videos only (iOS order)
    ToolButton(Icons.Filled.GpsFixed, "Track", if (model.project.clips[i].tracking != null) Theme.accent else Color.White) {
        act.pause(); act.open("track"); if (model.editedTracking == null) model.startTrackPick(act.scrub)
    }
    ToolButton(Icons.Filled.Person, "Mask", if (model.project.clips[i].mask != null) Theme.accent else Color.White) { act.pause(); act.open("mask") }
    if (!model.project.clips[i].still) ToolButton(Icons.Filled.Vibration, "Stabilize",
        if (model.project.clips[i].stabilization != null) Theme.accent else Color.White) { act.pause(); act.open("stabilize") }
    ToolButton(Icons.Filled.Compare, "Transition") { act.pause(); model.openTransitionForSelection(act.scrub); act.open("transition") }
    val held = model.project.clips.getOrNull(i)
    if (held != null && !held.still) {
        // FreezeFrame.kt; dimmed while the held frame is being made
        val context = androidx.compose.ui.platform.LocalContext.current
        ToolButton(Icons.Filled.AcUnit, "Freeze", if (Freezing.busy) cz.krechler.bombocut.app.Theme.muted else Color.White) {
            act.pause(); model.freezeFrame(context)
        }
    }
    val rev = ReverseJob.progress
    if (rev != null) ToolButton(Icons.Filled.FastRewind, cz.krechler.bombocut.app.fmt("%d %%", (rev * 100).toInt()), Theme.accent) { ReverseJob.cancel() }
    else ToolButton(Icons.Filled.FastRewind, "Reverse", if (model.project.clips[i].reversed != null) Theme.accent else Color.White) {
        act.pause(); ReverseJob.start(model)
    }
    FillTool(model, act)
    if (!model.project.clips[i].transform.isIdentity) ToolButton(Icons.Filled.RestartAlt, "Reset") { act.pause(); model.resetTransform() }
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateSelected() }
    ToolButton(Icons.Filled.FilterNone, "Copy as overlay") { model.copyClipAsOverlay() }
    // iOS 1.4: the clip goes up into a layer right where it is
    if (model.project.clips.size > 1) ToolButton(Icons.Filled.VerticalAlignTop, "To layer") { act.pause(); model.moveClipToLayer() }
    val clip = model.project.clips[i]
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    if (!clip.still) ToolButton(Icons.Filled.LibraryMusic, "Sound from video", if (model.layerUi.extracting) Theme.muted else Color.White) {
        act.pause(); scope.launch { model.extractClipAudio() }
    }
    if (!clip.still) ToolButton(Icons.Filled.RecordVoiceOver, "Speech") { act.pause(); act.open("speech") }
    if (!clip.still) ToolButton(if (clip.volume < 0.01) Icons.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp, "Volume") { act.open("volume") }
    if (!clip.still) ToolButton(Icons.Filled.VolumeOff, "Remove silence") { act.pause(); act.open("silence") }
    DisableButton(model)
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteSelected() }
}

/** A text layer (iOS overlayTools for a text). */
@Composable
fun TextTools(model: EditorModel, act: ToolActions, o: cz.krechler.bombocut.model.Overlay) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.splitOverlay() }
    ToolButton(Icons.Filled.Edit, "Edit") { act.pause(); act.open("text") }
    LayerLookTools(act)
    LayerPictureTools(act, media = false)
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateOverlay(o.id) }
    DisableButton(model)
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteOverlay(o.id) }
}

/** A picture layer: the same tools as a video in an upper track (iOS 1.4 layerMediaTools). */
@Composable
fun PictureTools(model: EditorModel, act: ToolActions, o: cz.krechler.bombocut.model.Overlay) = LayerMediaTools(model, act, o)

/** Effects of a picture or a video in an upper track, right after Filters (iOS layerMediaTools). */
@Composable
private fun LayerEffectsButton(model: EditorModel, act: ToolActions, o: cz.krechler.bombocut.model.Overlay) {
    ToolButton(Icons.Filled.AutoFixHigh, "Effects", if (o.fx == null) Color.White else Theme.accent) {
        act.pause(); model.layerUi.note = null; act.open("fx")
    }
}

/** A video in an upper track: the same tools as a video in an upper track (iOS 1.4 layerMediaTools). */
@Composable
fun VideoLayerTools(model: EditorModel, act: ToolActions, o: cz.krechler.bombocut.model.Overlay) = LayerMediaTools(model, act, o)

/**
 * A picture or video in an upper track (iOS 1.4 layerMediaTools): video is video wherever it lies, so the tools match
 * a clip's, in the same order. Not on Android yet: Track, Mask, Speech, Remove silence for a layer.
 */
@Composable
fun LayerMediaTools(model: EditorModel, act: ToolActions, o: cz.krechler.bombocut.model.Overlay) {
    val video = o.kind is OverlayKind.Video
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    ToolButton(Icons.Filled.ContentCut, "Split") { model.splitOverlay() }
    ToolButton(Icons.Filled.Tune, "Adjust") { act.pause(); act.open("adjust") }
    ToolButton(Icons.Filled.PhotoFilter, "Filters") { act.pause(); act.open("filters") }
    LayerEffectsButton(model, act, o)
    if (video) {
        ToolButton(Icons.Filled.Speed, "Speed") { act.pause(); act.open("layerSpeed") }
        if (model.canSlip) ToolButton(Icons.Filled.SwapHoriz, "Slip") { act.pause(); act.open(""); model.startSlip() }
    }
    ToolButton(Icons.Filled.OpenWith, "Transform") { act.pause(); act.open("transform") }
    ToolButton(Icons.Filled.ZoomIn, "AutoZoom", if (o.autoZoom != null) Theme.accent else Color.White) { act.pause(); act.open("autoZoom") }
    if (video) ToolButton(Icons.Filled.Vibration, "Stabilize", if (o.stabilization != null) Theme.accent else Color.White) {
        act.pause(); act.open("stabilize")
    }
    LayerLookTools(act)
    if (video) {
        ToolButton(Icons.Filled.AcUnit, "Freeze", if (Freezing.busy) Theme.muted else Color.White) { act.pause(); model.freezeOverlay() }
        val rev = ReverseJob.progress
        if (rev != null) ToolButton(Icons.Filled.FastRewind, cz.krechler.bombocut.app.fmt("%d %%", (rev * 100).toInt()), Theme.accent) { ReverseJob.cancel() }
        else ToolButton(Icons.Filled.FastRewind, if (o.reversed == null) "Reverse" else "Forward",
                        if (o.reversed != null) Theme.accent else Color.White) { act.pause(); model.reverseOverlay() }
    }
    LayerFillTool(model, act)
    if (!o.transform.isIdentity || o.keys.isNotEmpty()) ToolButton(Icons.Filled.RestartAlt, "Reset") { act.pause(); model.resetOverlayTransform() }
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateOverlay(o.id) }
    if (model.canMoveToMainTrack) ToolButton(Icons.Filled.VerticalAlignBottom, "To main track") { act.pause(); model.moveOverlayToMainTrack() }
    if (video) {
        ToolButton(if (o.volume < 0.01) Icons.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp, "Volume") { act.pause(); act.open("layerVolume") }
        ToolButton(Icons.Filled.LibraryMusic, "Sound from video", if (model.layerUi.extracting) Theme.muted else Color.White) {
            act.pause(); scope.launch { model.extractLayerAudio() }
        }
    }
    DisableButton(model)
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteOverlay(o.id) }
}

/**
 * A caption line (iOS captionTools): Split, Merge, Edit text, Style, Presets, Regenerate, Export (SRT / text), Reset (when the captions
 * were moved), Delete (one line or the whole track, iOS's pinned delete), Disable at the end. Translate is not on
 * Android (it needs Apple's Translation framework).
 */
@Composable
fun CaptionTools(model: EditorModel, act: ToolActions, track: Int, id: java.util.UUID) {
    // Merge picking: the playhead reaching one of the two neighbours merges with it (iOS captionPlayheadMoved)
    val t = model.currentTime
    var last by remember { mutableStateOf(t) }
    LaunchedEffect(t) { model.captionPlayheadMoved(last, t); last = t }
    val ui = model.captionUi
    // the line let go (something else picked, or nothing): Merge picking stops
    androidx.compose.runtime.DisposableEffect(Unit) { onDispose { ui.mergePick = null } }
    val split = model.canSplitCaption
    ToolButton(Icons.Filled.ContentCut, "Split", if (split) Color.White else Theme.muted) { if (split) model.splitCaption() }
    val merge = model.canMergeCaption || ui.mergePick != null
    ToolButton(Icons.Filled.CallMerge, "Merge", when { ui.mergePick != null -> Theme.accent; merge -> Color.White; else -> Theme.muted }) {
        if (merge) { act.pause(); model.mergeCaption() }
    }
    ToolButton(Icons.Filled.Edit, "Edit text") {
        act.pause(); ui.tab = 0; ui.focus = model.tappedCaption?.id ?: model.project.captions?.cue(model.currentTime)?.id; act.open("captions")
    }
    ToolButton(Icons.Filled.Brush, "Style") { act.pause(); ui.tab = 1; act.open("captions") }
    ToolButton(Icons.Filled.GridView, "Presets") { act.pause(); ui.tab = 4; act.open("captions") }
    ToolButton(Icons.Filled.Refresh, "Regenerate") { act.pause(); ui.generator = true; act.open("captions") }
    CaptionExportButton(model) { act.pause() }
    if (model.captionsMoved) ToolButton(Icons.Filled.RestartAlt, "Reset") { model.resetCaptionPlacement() }
    ToolButton(Icons.Filled.Delete, "Delete", Red) { act.open("captionDelete") }
    model.captionLineOff?.let { off ->
        ToolButton(if (off) Icons.Filled.Visibility else Icons.Filled.VisibilityOff, if (off) "Enable" else "Disable",
                   if (off) Theme.accent else Color.White) { model.toggleCaptionLine() }
    }
}

/** iOS's Delete question for captions: one line, or the whole track (the panel closes with the selection). */
@Composable
fun CaptionDeleteSheet(model: EditorModel) {
    androidx.compose.material3.Text(loc("Delete"), color = Color.White, fontWeight = androidx.compose.ui.text.font.FontWeight.Black)
    if (model.tappedCaption != null) {
        androidx.compose.material3.TextButton({ model.deleteTappedCue() },
            modifier = Modifier.fillMaxWidth().background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(14.dp))) {
            androidx.compose.material3.Text(loc("Delete one line"), color = Red, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold)
        }
    }
    androidx.compose.material3.TextButton({ model.deleteCaptionTrack() },
        modifier = Modifier.fillMaxWidth().background(Theme.panel2, androidx.compose.foundation.shape.RoundedCornerShape(14.dp))) {
        androidx.compose.material3.Text(loc("Delete the whole track"), color = Red, fontWeight = androidx.compose.ui.text.font.FontWeight.Bold)
    }
}

/** A sound (iOS audioTools). */
@Composable
fun AudioTools(model: EditorModel, act: ToolActions, a: cz.krechler.bombocut.model.AudioItem) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.splitAudio() }
    ToolButton(Icons.AutoMirrored.Filled.VolumeUp, "Volume") { act.pause(); act.open("sound") }
    val faded = (a.fadeIn ?: 0.0) > 0 || (a.fadeOut ?: 0.0) > 0
    ToolButton(Icons.Filled.Waves, "Fades", if (faded) Theme.accent else Color.White) { act.pause(); act.open("sound") }
    ToolButton(Icons.Filled.Speed, "Speed") { act.pause(); act.open("sound") }
    ToolButton(Icons.Filled.RecordVoiceOver, "Speech") { act.pause(); act.open("speech") }
    ToolButton(Icons.Filled.Timer, "Beats", if (a.beatsOn == true) Theme.accent else Color.White) {
        act.pause(); model.setBeats(true); act.open("beats")
    }
    if (model.canSlip) ToolButton(Icons.Filled.SwapHoriz, "Slip") { act.pause(); act.open(""); model.startSlip() }
    // a reversed copy of the file plays the same stretch backwards (dimmed while it's being made)
    val busy = model.speechUi.reversingAudio
    ToolButton(Icons.Filled.FastRewind, if (a.reverse == null) "Reverse" else "Forward",
               when { busy -> Theme.muted; a.reverse != null -> Theme.accent; else -> Color.White }) { act.pause(); model.reverseAudio() }
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateAudio(a.id) }
    DisableButton(model)
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteAudio(a.id) }
}

/** A layer's Transition (its way in / out) and Composite (blend and opacity), like iOS overlayTools. */
@Composable
private fun LayerLookTools(act: ToolActions) {
    ToolButton(Icons.Filled.Compare, "Transition") { act.pause(); act.open("layerAnim") }
    ToolButton(Icons.Filled.Layers, "Composite") { act.pause(); act.open("composite") }
}

/** A layer's Adjust, Filters and Effects (pictures and videos) and Transform, in iOS overlayTools' order (Mask, Track: not yet). */
@Composable
private fun LayerPictureTools(act: ToolActions, media: Boolean, effects: @Composable () -> Unit = {}) {
    ToolButton(Icons.Filled.Tune, "Adjust") { act.pause(); act.open("adjust") }
    if (media) ToolButton(Icons.Filled.PhotoFilter, "Filters") { act.pause(); act.open("filters") }
    effects()
    ToolButton(Icons.Filled.OpenWith, "Transform") { act.pause(); act.open("transform") }
}

/** Disable / Enable what's picked: it keeps its place on the timeline but shows nothing and plays nothing. */
@Composable
internal fun DisableButton(model: EditorModel) {
    val off = model.selectionOff ?: return
    ToolButton(if (off) Icons.Filled.Visibility else Icons.Filled.VisibilityOff, if (off) "Enable" else "Disable",
               if (off) Theme.accent else Color.White) { model.toggleDisabled() }
}
