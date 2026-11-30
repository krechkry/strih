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

/** Add a panel here: its name is what a ToolButton opens. Keep one line per route. */
val sheetRoutes: Map<String, SheetRoute> = mapOf(
    "text" to SheetRoute(560.dp, { it.selectedOverlay?.isText == true }) { m, _ -> TextSheet(m) },
    "sound" to SheetRoute(460.dp, { it.selectedAudio != null }) { m, _ -> SoundSheet(m) },
    "captionDelete" to SheetRoute(260.dp, { it.selectedCue != null }) { m, _ -> CaptionDeleteSheet(m) },
    "silence" to SheetRoute(360.dp, clipPicked) { m, _ -> SilenceSheet(m) },
    "captions" to SheetRoute(620.dp, { true }) { m, s -> CaptionsSheet(m, s) },
    "picture" to SheetRoute(320.dp, { it.selectedOverlay?.kind is OverlayKind.Image }) { m, _ -> PictureSheet(m) },
    "adjust" to SheetRoute(520.dp, clipPicked) { m, _ -> AdjustSheet(m) },
    "speed" to SheetRoute(560.dp, clipPicked) { m, s -> SpeedSheet(m, s) },
    "volume" to SheetRoute(380.dp, clipPicked) { m, _ -> VolumeSheet(m) },
    "transform" to SheetRoute(560.dp, clipPicked) { m, s -> TransformSheet(m, s) },
    "canvas" to SheetRoute(200.dp, { true }) { m, _ -> CanvasSheet(m) },
    "background" to SheetRoute(460.dp, { true }) { m, _ -> BackgroundSheet(m) },
)
