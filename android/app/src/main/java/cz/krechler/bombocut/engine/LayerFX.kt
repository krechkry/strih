// When a layer's moves are read (iOS OverlayRenderer.layer): Stop Motion and Slow Shutter hold them with the picture.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.steps

object LayerFX {
    /** The moment the layer's moves are read at: `t`, or the start of its held frame (Stop Motion, Slow Shutter: the
     *  middle of the open shutter), counted from the layer's own start. */
    fun held(o: Overlay, t: Double): Double = o.shownFXs.steps?.let { o.start + it.held(t - o.start) } ?: t

    /** Where the layer is across the long exposure of Slow Shutter (timeline times), one when nothing is smeared. */
    fun shutter(o: Overlay, t: Double, live: Boolean, pose: (Double) -> ClipTransform): List<Double> {
        val steps = o.shownFXs.steps?.takeIf { it.open > 0.0001 } ?: return listOf(held(o, t))
        val times = steps.shutterTimes(t - o.start, if (live) 8 else 16).map { o.start + it }
        val first = pose(times[0])
        return if (times.all { pose(it) == first }) listOf(held(o, t)) else times
    }
}
