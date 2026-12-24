// The editor's side of the playback copies (engine/Proxies.kt; iOS EditorModel's Proxies lines): asks for them, holds new
// ones while the video plays, and plays a finished one as soon as nothing is going on.
package cz.krechler.bombocut.editor

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.platform.LocalContext
import cz.krechler.bombocut.app.Exporting
import cz.krechler.bombocut.engine.Proxies
import cz.krechler.bombocut.model.footage
import cz.krechler.bombocut.model.OverlayKind

@Composable
fun EditorProxies(model: EditorModel, preview: PreviewState) {
    val context = LocalContext.current
    val files = model.project.footage.map { it.mediaFile } + model.project.overlays.mapNotNull { (it.kind as? OverlayKind.Video)?.file }
    LaunchedEffect(files.distinct()) { Proxies.want(context, files.distinct()) }
    LaunchedEffect(preview.playing) { Proxies.playing = preview.playing }
    DisposableEffect(Unit) { onDispose { Proxies.playing = false } }
    // a new copy: the preview is built again with it, not in the middle of playing
    var shown by remember { mutableIntStateOf(Proxies.made) }
    val idle = !preview.playing && !Exporting.on
    LaunchedEffect(Proxies.made, idle) { if (idle && shown != Proxies.made) { shown = Proxies.made; preview.rebuild++ } }
}
