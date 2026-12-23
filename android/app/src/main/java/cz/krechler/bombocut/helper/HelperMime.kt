// Ported from Bombocut/Helper/HelperMime.swift.
package cz.krechler.bombocut.helper

/** What the user does with their finger in a step. The ball acts it out (`HelperMime`), so it shows the
 *  action, not just the place. */
enum class HelperGesture {
    /** A short tap. */
    TAP,
    /** Touch and hold. */
    HOLD,
    /** One finger sliding sideways (the timeline, the tools, a slider). The finger goes from right to left. */
    SWIPE,
    /** Two fingers apart and back together (zooming the timeline). */
    PINCH,
}

/** The acted-out gesture at one moment: targets for the ball's springs, so it never jumps. */
data class HelperMimePose(
    /** Along a swipe: 0 at the start (right), 1 at the end (left). */
    val along: Float = 0f,
    /** The finger is up in the air, on its way back for the next swipe (smaller, see-through). */
    val lift: Float = 0f,
    /** Pinch: 0 one ball, 1 two halves far apart. */
    val split: Float = 0f,
    /** Tap and hold: pressed into the screen. */
    val press: Float = 0f,
)

/** The rules of acting out a gesture, without the screen (tested in `HelperTest`). */
object HelperMime {
    /** Seconds the ball gets to fly to the control and open up before it starts acting. */
    const val lead = 0.9
    /** A swipe or pinch is acted out once, then the ball rests by its bubble this long before the next round. */
    const val rest = 1.6

    /** Where an acted-out swipe or pinch is `t` seconds after the step began (lead, a round, a rest, again).
     *  null: the ball rests by its bubble now. */
    fun round(g: HelperGesture, since: Double): HelperMimePose? {
        val t = since - lead
        if (t < 0) return null
        val c = t % (cycle(g) + rest)
        return if (c < cycle(g)) pose(g, c) else null
    }

    /** One round of the gesture, it repeats until the user does it. */
    fun cycle(g: HelperGesture): Double = when (g) {
        HelperGesture.TAP -> 2.0
        HelperGesture.HOLD -> 2.8
        HelperGesture.SWIPE -> 2.6
        HelperGesture.PINCH -> 3.4
    }

    /** Where the gesture is `t` seconds after it started (before 0: still resting). */
    fun pose(g: HelperGesture, t: Double): HelperMimePose {
        if (t < 0) return HelperMimePose()
        val c = t % cycle(g)
        return when (g) {
            HelperGesture.TAP -> HelperMimePose(press = if (c >= 0.6 && c < 0.78) 1f else 0f)
            HelperGesture.HOLD -> HelperMimePose(press = if (c >= 0.6 && c < 1.7) 1f else 0f)
            // touch down on the right, slide to the left, lift off, float back in the air, touch down again
            HelperGesture.SWIPE -> when {
                c < 0.35 -> HelperMimePose()
                c < 1.35 -> HelperMimePose(along = ease((c - 0.35) / 1.0))
                c < 1.6 -> HelperMimePose(along = 1f, lift = 1f)
                c < 2.3 -> HelperMimePose(along = 0f, lift = 1f)
                else -> HelperMimePose()
            }
            // apart (zoom in), a moment, back together (zoom out), a moment
            HelperGesture.PINCH -> HelperMimePose(split = when {
                c < 0.5 -> 0f
                c < 1.5 -> ease((c - 0.5) / 1.0)
                c < 2.1 -> 1f
                c < 2.9 -> 1 - ease((c - 2.1) / 0.8)
                else -> 0f
            })
        }
    }

    /** Smooth start and end. */
    fun ease(x: Double): Float {
        val v = x.coerceIn(0.0, 1.0)
        return (v * v * (3 - 2 * v)).toFloat()
    }

    /** What the ball acts out on this step now. A tool further along the bar: a swipe on the tools. Nothing
     *  once the user did it (a swipe or pinch on a step that's only looked at), and nothing on look-only steps
     *  without a gesture. */
    fun gesture(step: HelperStep, offscreen: Boolean, done: Boolean): HelperGesture? {
        if (offscreen) return if (done) null else HelperGesture.SWIPE
        return if (done) null else step.hint
    }
}
