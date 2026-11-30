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
import androidx.compose.material.icons.filled.ClosedCaption
import androidx.compose.material.icons.filled.FlipToBack
import androidx.compose.material.icons.filled.OpenWith
import androidx.compose.material.icons.filled.RestartAlt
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
    ToolButton(Icons.Filled.ContentCopy, "Duplicate") { model.duplicateAudio(a.id) }
    ToolButton(Icons.Filled.Delete, "Delete", Red) { model.deleteAudio(a.id) }
}
