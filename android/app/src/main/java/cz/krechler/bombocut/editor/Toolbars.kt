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
import androidx.compose.material.icons.filled.AspectRatio
import androidx.compose.material.icons.filled.Brush
import androidx.compose.material.icons.filled.CallMerge
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.FlipToBack
import androidx.compose.material.icons.filled.GridView
import androidx.compose.material.icons.filled.OpenWith
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material.icons.filled.RestartAlt
import androidx.compose.material.icons.filled.Visibility
import androidx.compose.material.icons.filled.VisibilityOff
import androidx.compose.material.icons.filled.ContentCopy
import androidx.compose.material.icons.filled.ContentCut
import androidx.compose.material.icons.filled.Delete
import androidx.compose.material.icons.filled.Edit
import androidx.compose.material.icons.filled.FastRewind
import cz.krechler.bombocut.app.Theme
import androidx.compose.material.icons.filled.Image
import androidx.compose.material.icons.filled.MusicNote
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

/** What the toolbar needs from the editor screen besides the model. */
class ToolActions(
    /** Opens a panel by its route name (SheetRoutes.kt). */
    val open: (String) -> Unit,
    /** Pauses the preview (tools that change the picture pause first, like iOS model.pause()). */
    val pause: () -> Unit,
    val addSound: () -> Unit,
    val addPicture: () -> Unit,
)

val Red = Color(0xFFFF453A)

@Composable
fun ToolRow(model: EditorModel, act: ToolActions) {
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
    ToolButton(Icons.Filled.AspectRatio, "Aspect") { act.open("canvas") }
    ToolButton(Icons.Filled.FlipToBack, "Background") { act.open("background") }
}

/** A clip in the main track (iOS clipTools). */
@Composable
fun ClipTools(model: EditorModel, act: ToolActions, i: Int) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.split() }
    ToolButton(Icons.Filled.Tune, "Adjust") { act.pause(); act.open("adjust") }
    ToolButton(Icons.Filled.Speed, "Speed") { act.pause(); act.open("speed") }
    ToolButton(Icons.Filled.OpenWith, "Transform") { act.pause(); act.open("transform") }
    if (!model.project.clips[i].still) ToolButton(Icons.Filled.ClosedCaption, "Captions") { act.pause(); model.openClipCaptions(act.open) }
    val rev = ReverseJob.progress
    if (rev != null) ToolButton(Icons.Filled.FastRewind, cz.krechler.bombocut.app.fmt("%d %%", (rev * 100).toInt()), Theme.accent) { ReverseJob.cancel() }
    else ToolButton(Icons.Filled.FastRewind, "Reverse", if (model.project.clips[i].reversed != null) Theme.accent else Color.White) {
        act.pause(); ReverseJob.start(model)
    }
    FillTool(model, act)
    if (!model.project.clips[i].transform.isIdentity) ToolButton(Icons.Filled.RestartAlt, "Reset") { act.pause(); model.resetTransform() }
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateSelected() }
    ToolButton(Icons.Filled.VolumeOff, "Remove silence") { act.pause(); act.open("silence") }
    ToolButton(Icons.AutoMirrored.Filled.VolumeUp, "Volume") { act.open("volume") }
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteSelected() }
}

/** A text layer (iOS overlayTools for a text). */
@Composable
fun TextTools(model: EditorModel, act: ToolActions, o: cz.krechler.bombocut.model.Overlay) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.splitOverlay() }
    ToolButton(Icons.Filled.Edit, "Edit") { act.pause(); act.open("text") }
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateOverlay(o.id) }
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteOverlay(o.id) }
}

/** A picture layer (iOS overlayTools for an image / sticker). */
@Composable
fun PictureTools(model: EditorModel, act: ToolActions, o: cz.krechler.bombocut.model.Overlay) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.splitOverlay() }
    ToolButton(Icons.Filled.Edit, "Edit") { act.pause(); act.open("picture") }
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateOverlay(o.id) }
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteOverlay(o.id) }
}

/** A video in an upper track (iOS overlayTools for a video layer). */
@Composable
fun VideoLayerTools(model: EditorModel, act: ToolActions, o: cz.krechler.bombocut.model.Overlay) {
    ToolButton(Icons.Filled.ContentCut, "Split") { model.splitOverlay() }
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateOverlay(o.id) }
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteOverlay(o.id) }
}

/**
 * A caption line (iOS captionTools): Split, Merge, Edit text, Style, Presets, Regenerate, Reset (when the captions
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
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateAudio(a.id) }
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteAudio(a.id) }
}
