// The screen stays on in the editor while the video plays, captions are made or translated, a clip is tracked or a
// copy is written (iOS EditorModel isIdleTimerDisabled). The export keeps it on itself (ExportSheet).
package cz.krechler.bombocut.editor

import androidx.compose.runtime.Composable
import cz.krechler.bombocut.app.KeepScreenOn

/** A piece of its own, so Play and captions compose only it again. */
@Composable
fun EditorAwake(model: EditorModel, preview: PreviewState, busy: Boolean) {
    KeepScreenOn(EditorAwakeRule.on(preview.playing, model.captionJob?.let { it.error == null } == true,
                                    model.translateJob?.let { it.error == null } == true, model.analysis != null, busy))
}

object EditorAwakeRule {
    fun on(playing: Boolean, captions: Boolean, translating: Boolean, analysing: Boolean, busy: Boolean) =
        playing || captions || translating || analysing || busy
}
