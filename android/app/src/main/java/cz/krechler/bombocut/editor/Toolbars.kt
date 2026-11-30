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
import androidx.compose.material.icons.automirrored.filled.VolumeUp
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.Compare
import androidx.compose.material.icons.filled.FilterNone
import androidx.compose.material.icons.filled.Layers
import androidx.compose.material.icons.filled.LibraryMusic
import androidx.compose.material.icons.filled.SwapHoriz
import androidx.compose.material.icons.filled.Timer
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.Waves
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.MusicNote
import androidx.compose.material.icons.filled.Speed
import androidx.compose.material.icons.filled.TextFields
import androidx.compose.material.icons.filled.Tune
import androidx.compose.material.icons.filled.VolumeOff
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.app.Theme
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
    ToolButton(Icons.Filled.Image, "Overlay") { act.addPicture() }
}

/** A clip in the main track (iOS clipTools). */
@Composable
fun ClipTools(model: EditorModel, act: ToolActions, i: Int) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.split() }
    ToolButton(Icons.Filled.Tune, "Adjust") { act.pause(); act.open("adjust") }
    ToolButton(Icons.Filled.Speed, "Speed") { act.pause(); act.open("speed") }
    if (model.canSlip) ToolButton(Icons.Filled.SwapHoriz, "Slip") { act.pause(); act.open(""); model.startSlip() }
    ToolButton(Icons.Filled.Compare, "Transition") { act.pause(); model.openTransitionForSelection(act.scrub); act.open("transition") }
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateSelected() }
    ToolButton(Icons.Filled.FilterNone, "Copy as overlay") { model.copyClipAsOverlay() }
    val clip = model.project.clips[i]
    val scope = androidx.compose.runtime.rememberCoroutineScope()
    if (!clip.still) ToolButton(Icons.Filled.LibraryMusic, "Sound from video", if (model.layerUi.extracting) Theme.muted else Color.White) {
        act.pause(); scope.launch { model.extractClipAudio() }
    }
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
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateOverlay(o.id) }
    DisableButton(model)
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteOverlay(o.id) }
}

/** A picture layer (iOS overlayTools for an image / sticker). */
@Composable
fun PictureTools(model: EditorModel, act: ToolActions, o: cz.krechler.bombocut.model.Overlay) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.splitOverlay() }
    ToolButton(Icons.Filled.Edit, "Edit") { act.pause(); act.open("picture") }
    LayerLookTools(act)
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateOverlay(o.id) }
    DisableButton(model)
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteOverlay(o.id) }
}

/** A video in an upper track (iOS overlayTools for a video layer). */
@Composable
fun VideoLayerTools(model: EditorModel, act: ToolActions, o: cz.krechler.bombocut.model.Overlay) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.splitOverlay() }
    LayerLookTools(act)
    ToolButton(if (o.volume < 0.01) Icons.Filled.VolumeOff else Icons.AutoMirrored.Filled.VolumeUp, "Volume") { act.pause(); act.open("layerVolume") }
    ToolButton(Icons.Filled.Speed, "Speed") { act.pause(); act.open("layerSpeed") }
    if (model.canSlip) ToolButton(Icons.Filled.SwapHoriz, "Slip") { act.pause(); act.open(""); model.startSlip() }
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateOverlay(o.id) }
    DisableButton(model)
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteOverlay(o.id) }
}

/** A caption line (iOS captionTools). */
@Composable
fun CaptionTools(model: EditorModel, act: ToolActions, track: Int, id: java.util.UUID) {
    ToolButton(Icons.Filled.Edit, "Edit text") { act.pause(); act.open("caption") }
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteCue(track, id) }
}

/** A sound (iOS audioTools). */
@Composable
fun AudioTools(model: EditorModel, act: ToolActions, a: cz.krechler.bombocut.model.AudioItem) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.splitAudio() }
    ToolButton(Icons.AutoMirrored.Filled.VolumeUp, "Volume") { act.pause(); act.open("sound") }
    val faded = (a.fadeIn ?: 0.0) > 0 || (a.fadeOut ?: 0.0) > 0
    ToolButton(Icons.Filled.Waves, "Fades", if (faded) Theme.accent else Color.White) { act.pause(); act.open("sound") }
    ToolButton(Icons.Filled.Speed, "Speed") { act.pause(); act.open("sound") }
    ToolButton(Icons.Filled.Timer, "Beats", if (a.beatsOn == true) Theme.accent else Color.White) {
        act.pause(); model.setBeats(true); act.open("beats")
    }
    if (model.canSlip) ToolButton(Icons.Filled.SwapHoriz, "Slip") { act.pause(); act.open(""); model.startSlip() }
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

/** Disable / Enable what's picked: it keeps its place on the timeline but shows nothing and plays nothing. */
@Composable
private fun DisableButton(model: EditorModel) {
    val off = model.selectionOff ?: return
    ToolButton(if (off) Icons.Filled.Visibility else Icons.Filled.VisibilityOff, if (off) "Enable" else "Disable",
               if (off) Theme.accent else Color.White) { model.toggleDisabled() }
}
