// Android: live sliders (iOS liveEditBegan / liveEditEnded). While a finger drags an effect's or a transition
// look's slider, every move goes to the project and the preview is built again a few times a second, the cheap
// way: motion blur off (one sample). When the finger lifts, the whole drag is one undo step and the paused frame
// is drawn once more at full quality.
package cz.krechler.bombocut.engine

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.setValue

object LiveEdit {
    /** A slider is being dragged: shaders draw one motion blur sample (read every frame). */
    @Volatile var dragging = false
    /** Counts the drags that ended: the preview builds again (full quality) when it moves on. */
    var settled by mutableIntStateOf(0)
    /** Motion blur samples in the preview: one while dragging, `normal` otherwise. */
    fun previewSamples(normal: Int): Int = if (dragging) 1 else normal
}
