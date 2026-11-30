// iOS EditorModel.reverseSelected / cancelReverse: the selected clip plays backwards (its speed curve and
// keyframes mirrored, Clip.reversing), or forwards again. The reversed copy is made once (engine/Reverser.kt).
package cz.krechler.bombocut.editor

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.engine.Reverser
import cz.krechler.bombocut.model.Paths
import kotlinx.coroutines.Job
import kotlinx.coroutines.MainScope
import kotlinx.coroutines.launch

/** The reversed copy being made: how far along (null: nothing running), and what went wrong last. */
object ReverseJob {
    var progress by mutableStateOf<Double?>(null)
    var error by mutableStateOf<String?>(null)
    var job: Job? = null
    private val scope = MainScope()

    fun cancel() { job?.cancel() }

    fun start(model: EditorModel) {
        val i = model.selectedIndex ?: return
        if (progress != null || model.locked) return
        val c = model.project.clips[i]
        if (c.reversed != null) {
            model.mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[i] = c.unreversed() }) }
            return
        }
        error = null
        progress = 0.0
        job = scope.launch {
            try {
                val out = Reverser.reverse(Paths.mediaFile(c.mediaFile), c.inPoint, c.outPoint) { f ->
                    scope.launch { if (progress != null) progress = f }
                }
                val length = Reverser.length(out) ?: (c.outPoint - c.inPoint)
                val k = model.project.clips.indexOfFirst { it.id == c.id }
                if (k < 0) { out.delete(); return@launch }
                model.mutate { p -> p.copy(clips = p.clips.toMutableList().also { it[k] = it[k].reversing(out.name, length) }) }
            } catch (e: kotlinx.coroutines.CancellationException) {
            } catch (e: Exception) {
                error = e.message
            } finally {
                progress = null
                job = null
            }
        }
    }
}
