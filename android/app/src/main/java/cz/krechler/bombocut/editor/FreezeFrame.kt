// Ported from freezeFrame in Bombocut/Editor/EditorModel.swift (iOS 1.3.2): the frame under the playhead held for
// 2 seconds, put in between the two halves of its clip (or before / after it at its very ends). The held frame is a
// still clip like a photo (StillMaker); where it goes: Project.withFreezeFrame (model/Freeze.kt).
package cz.krechler.bombocut.editor

import android.content.Context
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.engine.StillMaker
import cz.krechler.bombocut.model.Paths
import cz.krechler.bombocut.model.freezeClip
import cz.krechler.bombocut.model.withFreezeFrame
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch

/** A freeze frame is being made (the Freeze button dims, iOS `model.freezing`). */
object Freezing {
    var busy by mutableStateOf(false)
    internal val scope = MainScope()
}

fun EditorModel.freezeFrame(context: Context) {
    if (locked || Freezing.busy) return
    val t = currentTime
    val hit = project.clipIndex(t) ?: return
    val c = project.clips[hit.first]
    if (c.still) return
    val src = c.retime.source(t - hit.second).coerceIn(c.inPoint, maxOf(c.inPoint, c.outPoint - 0.001))
    Freezing.busy = true
    Freezing.scope.launch {
        try {
            // OPTION_CLOSEST: exactly this frame (iOS: zero tolerance)
            val frame = StillMaker.frame(Paths.mediaFile(c.mediaFile), src) ?: return@launch
            val made = StillMaker.fromBitmap(context, frame) ?: return@launch
            val still = c.freezeClip(made.name, made.width, made.height, src)
            if (project.clips.none { it.id == c.id }) return@launch
            mutate { p -> p.withFreezeFrame(c.id, src, t, still) ?: p }
            selectedClipID = still.id
            project.clips.indexOfFirst { it.id == still.id }.takeIf { it >= 0 }?.let { currentTime = project.clipStarts[it] }
        } catch (e: Exception) {
            android.util.Log.w("Bombocut", "freeze frame failed", e)
        } finally {
            Freezing.busy = false
        }
    }
}
