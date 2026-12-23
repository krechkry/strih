// TRANS-05 Flash Mask's timing (iOS CutStyleRenderer.flashMask): the silhouette of the clip coming in lights up over the
// clip going out, a hard cut, then it fades off the clip coming in with a flash.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.FlashMaskCut
import kotlin.math.max
import kotlin.math.min
import kotlin.math.pow

object FlashMask {
    /** `lit`: how far the silhouette shows, `dark`: how much of the picture under it stays, `flash`: the flash over all of it. */
    data class Frame(val beforeCut: Boolean, val lit: Double, val scale: Double, val dark: Double, val flash: Double)

    /** How dark the clip going out gets under the lit silhouette at full light (iOS flashMaskDim): no more black frame. */
    const val dim = 0.65

    /** `p` of the way in; `shown`: the clip coming in shows; `somebody`: there is a silhouette (without one only the
     *  flash: it builds up over the clip going out and fades off the one coming in). */
    fun frame(f: FlashMaskCut, p: Double, shown: Boolean = p >= f.cut - 1e-9, somebody: Boolean = true): Frame {
        val cut = f.cut
        val q = min(1.0, max(0.0, p - cut) / max((1 - cut) * f.flashLength.coerceIn(0.1, 1.0), 1e-3))
        if (!somebody) {
            val k = if (shown) (1 - q).pow(2) else 0.6 * min(1.0, p / cut).pow(3)
            return Frame(!shown, 0.0, 1.0, 1.0, max(f.flash.coerceIn(0.0, 1.0), 0.35) * k)
        }
        if (!shown) {
            // it lights up gradually (slow at first, then faster), the clip under it dims a little so it stands out
            val fade = cut * f.fadeIn.coerceIn(0.0, 1.0)
            val a = if (fade < 0.005) 1.0 else min(1.0, p / fade).pow(2)
            val scale = if (f.pop) 0.86 + 0.14 * a + 0.04 * kotlin.math.sin(Math.PI * a) else 1.0
            return Frame(true, a, scale, 1 - (1 - dim) * a.coerceIn(0.0, 1.0), 0.0)
        }
        val a = (1 - q).pow(2)
        return Frame(false, a, 1.0, 1.0, f.flash.coerceIn(0.0, 1.0) * a)
    }
}
