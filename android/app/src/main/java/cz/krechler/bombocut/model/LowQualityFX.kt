// Ported from Bombocut/Model/LowQualityFX.swift (iOS 1.5 17): footage from a cheap toy digital camera. Works on clips
// and on every layer (texts too), the blocks measured on the canvas so a text over the clip gets the same damage.
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import kotlin.math.pow

/** Low Quality's settings. Each one at 0 is off; the factory ones are a cheap camera look. */
@KeepGeneratedSerializer @Serializable(with = LowQualityFXKeep::class)
data class LowQualityFX(
    val pixelation: Double = 0.45,
    val colorLoss: Double = 0.4,
    val blur: Double = 0.25,
    val sharpen: Double = 0.5,
    val noise: Double = 0.2,
    override val extra: Extra? = null,
) : Keeps {
    /** Nothing to do (every control at 0). */
    val isOff: Boolean get() = listOf(pixelation, colorLoss, blur, sharpen, noise).all { LowQualityLook.unit(it) < 0.01 }
}

/** The numbers behind the look (pure, tested), measured against the canvas's short side. */
object LowQualityLook {
    fun unit(x: Double): Double = if (x.isFinite()) x.coerceIn(0.0, 1.0) else 0.0

    /** Lines the canvas's short side keeps: 1080 at 0, down to 48 at 1 (exponential). */
    fun lines(pixelation: Double): Double = 1080 * (48.0 / 1080).pow(unit(pixelation))

    /** How much the picture is shrunk: `short` is the canvas's short side in this picture's own pixels. 1: none. */
    fun workScale(pixelation: Double, short: Double): Double {
        if (unit(pixelation) < 0.01 || !short.isFinite() || short <= 0) return 1.0
        return minOf(1.0, lines(pixelation) / short)
    }

    /** Color levels per channel: 64 down to 5 at full color loss. */
    fun levels(colorLoss: Double): Double = Math.round(64 * (5.0 / 64).pow(unit(colorLoss))).toDouble()
    fun saturation(colorLoss: Double): Double = 1 - 0.45 * unit(colorLoss)
    fun contrast(colorLoss: Double): Double = 1 - 0.25 * unit(colorLoss)
    fun lift(colorLoss: Double): Double = 0.08 * unit(colorLoss)

    /** The blur radius in canvas pixels for a canvas whose short side is `short` (at 1080: up to 9 px). */
    fun blurRadius(blur: Double, short: Double): Double = unit(blur) * short * (9.0 / 1080)
}
