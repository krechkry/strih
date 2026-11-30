// The editor's bottom panels by name (iOS EditorView `sheet` cases). A route says how tall its panel may get,
// whether it fits what is picked now (a panel for something that's gone closes itself) and what it shows.
package cz.krechler.bombocut.editor

import androidx.compose.runtime.Composable
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cz.krechler.bombocut.model.OverlayKind

class SheetRoute(
    val height: Dp,
    val fits: (EditorModel) -> Boolean,
    val content: @Composable (EditorModel, scrub: (Double) -> Unit) -> Unit,
)

private val clipPicked: (EditorModel) -> Boolean = { it.selectedIndex != null }
/** A clip or a Stack (the panels that work on both, iOS editsStackOrClip). */
private val clipOrStack: (EditorModel) -> Boolean = { it.selectedIndex != null || it.selectedStack != null }
/** A clip, or a layer that isn't an adjustment layer (Adjust, Transform). */
private val clipOrLayer: (EditorModel) -> Boolean = { if (it.selectedOverlayID != null) it.transformLayer != null else it.selectedIndex != null || it.selectedStack != null }

/** Add a panel here: its name is what a ToolButton opens. Keep one line per route. */
val sheetRoutes: Map<String, SheetRoute> = mapOf(
    "text" to SheetRoute(560.dp, { it.selectedOverlay?.isText == true }) { m, _ -> TextSheet(m) },
    "sound" to SheetRoute(460.dp, { it.selectedAudio != null }) { m, _ -> SoundSheet(m) },
    "captionDelete" to SheetRoute(260.dp, { it.selectedCue != null }) { m, _ -> CaptionDeleteSheet(m) },
    "silence" to SheetRoute(360.dp, clipPicked) { m, _ -> SilenceSheet(m) },
    "captions" to SheetRoute(620.dp, { true }) { m, s -> CaptionsSheet(m, s) },
    "picture" to SheetRoute(320.dp, { it.selectedOverlay?.kind is OverlayKind.Image }) { m, _ -> PictureSheet(m) },
    "adjust" to SheetRoute(520.dp, clipOrLayer) { m, _ -> AdjustSheet(m) },
    "speed" to SheetRoute(560.dp, clipPicked) { m, s -> SpeedSheet(m, s) },
    "volume" to SheetRoute(380.dp, clipOrStack) { m, _ -> VolumeSheet(m) },
    "transform" to SheetRoute(560.dp, clipOrLayer) { m, s -> TransformSheet(m, s) },
    "canvas" to SheetRoute(200.dp, { true }) { m, _ -> CanvasSheet(m) },
    "background" to SheetRoute(460.dp, { true }) { m, _ -> BackgroundSheet(m) },
    "transition" to SheetRoute(460.dp, clipPicked) { m, s -> TransitionSheet(m, s) },
    "layerAnim" to SheetRoute(420.dp, { it.selectedOverlay != null }) { m, s -> LayerAnimSheet(m, s) },
    "composite" to SheetRoute(400.dp, { it.selectedOverlay != null }) { m, _ -> CompositeSheet(m) },
    "layerSpeed" to SheetRoute(480.dp, { it.selectedOverlay?.kind is OverlayKind.Video }) { m, _ -> LayerSpeedSheet(m) },
    "layerVolume" to SheetRoute(400.dp, { it.selectedOverlay?.kind is OverlayKind.Video }) { m, _ -> LayerVolumeSheet(m) },
    "beats" to SheetRoute(300.dp, { it.selectedAudio != null }) { m, _ -> BeatsSheet(m) },
    "fx" to SheetRoute(560.dp, { it.editsFX }) { m, _ -> FXSheet(m) },
    "stackSpeed" to SheetRoute(320.dp, { it.selectedStack != null }) { m, _ -> StackSpeedSheet(m) },
    "filters" to SheetRoute(560.dp, { it.filterTarget }) { m, _ -> FiltersSheet(m) },
    "autoZoom" to SheetRoute(420.dp, { it.motionTarget != null }) { m, s -> AutoZoomSheet(m, s) },
    "stabilize" to SheetRoute(460.dp, { it.motionTarget != null && it.motionUi.analysis == null }) { m, _ -> StabilizeSheet(m) },
    "mask" to SheetRoute(520.dp, clipPicked) { m, _ -> MaskSheet(m) },
    "track" to SheetRoute(460.dp, { clipPicked(it) && it.motionUi.analysis == null && !it.motionUi.picking }) { m, s -> TrackSheet(m, s) },
    "speech" to SheetRoute(470.dp, { it.selectedAudio != null || it.selectedIndex?.let { i -> !it.project.clips[i].still } == true }) { m, _ -> SpeechSheet(m) },
    "autoMix" to SheetRoute(560.dp, { true }) { m, _ -> AutoMixSheet(m) },
)
