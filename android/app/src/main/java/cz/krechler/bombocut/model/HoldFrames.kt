// Ported from Bombocut/Model/HoldFrames.swift (iOS 1.5.2 45): how many frames one drawing of an effect stands.
package cz.krechler.bombocut.model

import kotlin.math.floor

/** One drawing stands for a few frames (the editor's, 30 a second), then the next one is there at once, like an
 *  animation drawn by hand. The jumps are moments of the clip or layer, so the preview and any export jump alike. */
object HoldFrames {
    const val fps = 30.0
    /** The longest hold on offer. */
    const val most = 12
    /** What a new effect starts with: 10 new drawings a second. */
    const val usual = 3
    /** A frame this close before a jump is already after it. */
    private const val slack = 1e-3

    /** Which drawing stands at `local` seconds since the clip or layer starts. `steps`: Stop Motion (or Slow Shutter)
     *  on the same one holds its picture, then the drawing changes only together with it, counted from where the
     *  footage starts (`lead` seconds before the clip's own start, a transition's handle). */
    fun index(local: Double, hold: Int, steps: FrameSteps? = null, lead: Double = 0.0): Int {
        if (!local.isFinite()) return 0
        val n = hold.coerceIn(1, most)
        if (steps != null) {
            val pictures = maxOf(floor(n / fps * steps.fps + 0.5).toInt(), 1)
            return steps.index(local + lead) / pictures
        }
        return floor((local + slack) * fps / n).toInt()
    }
}
