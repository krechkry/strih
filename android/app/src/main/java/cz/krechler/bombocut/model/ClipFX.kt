// Ported from Bombocut/Model/ClipFX.swift (iOS 1.4, EFF): one video effect per clip, made from the clip's own
// picture. Not stackable: adding one replaces the one before. Camera Shake and Mosaic Blur are drawn on Android,
// VHS Overlay is kept in the project but not drawn yet.
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.sin

@Serializable enum class FXKind(val title: String) { cameraShake("Camera Shake"), mosaic("Mosaic Blur"), vhs("VHS Overlay") }
@Serializable enum class ShakeStyle(val title: String) { handheld("Handheld"), impact("Impact"), earthquake("Earthquake") }
@Serializable enum class VHSText(val title: String) { off("Off"), play("PLAY"), rec("REC") }

/** EFF-02: the picture shakes like a handheld camera, a hit or an earthquake. */
@Serializable
data class CameraShakeFX(
    val style: ShakeStyle = ShakeStyle.handheld,
    val intensity: Double = 0.4,
    val frequency: Double = 0.5,
    val rotation: Double = 0.3,
    val shutter: Double = 180.0,
    val seed: Int = 1,
    val autoZoom: Boolean = true,
)

/** EFF-04: the picture in big squares (a censor blur). */
@Serializable data class MosaicFX(val blockSize: Double = 0.3)

/** EFF-03: the picture as if played from an old VHS tape. */
@Serializable
data class VHSFX(
    val intensity: Double = 0.7, val scanlines: Double = 0.5, val noise: Double = 0.4, val tracking: Boolean = true,
    val trackingAmount: Double = 0.5, val jitter: Double = 0.4, val bleed: Double = 0.5, val text: VHSText = VHSText.play,
    val date: Boolean = true,
)

/** The effect on a clip. Only `kind` plays. */
@Serializable
data class ClipFX(val kind: FXKind, val shake: CameraShakeFX? = null, val mosaic: MosaicFX? = null, val vhs: VHSFX? = null) {
    val shakeSettings: CameraShakeFX get() = shake ?: CameraShakeFX()
    val mosaicSettings: MosaicFX get() = mosaic ?: MosaicFX()
    val vhsSettings: VHSFX get() = vhs ?: VHSFX()

    companion object {
        /** The same effect with its factory settings. */
        fun factory(kind: FXKind) = when (kind) {
            FXKind.cameraShake -> ClipFX(kind, shake = CameraShakeFX())
            FXKind.mosaic -> ClipFX(kind, mosaic = MosaicFX())
            FXKind.vhs -> ClipFX(kind, vhs = VHSFX())
        }
    }
}

object ShakeMotion {
    data class Offset(val x: Double, val y: Double, val rotation: Double)

    /** The shake at `t` seconds into the clip: offset (canvas fractions) and turn (radians). */
    fun offset(s: CameraShakeFX, t: Double): Offset {
        val amp = s.intensity.coerceIn(0.0, 1.0)
        if (amp <= 0.0001) return Offset(0.0, 0.0, 0.0)
        val f = s.frequency.coerceIn(0.0, 1.0)
        var x: Double; var y: Double; var r: Double
        when (s.style) {
            ShakeStyle.handheld -> {
                val hz = 0.6 + f * 3.4
                x = noise(t * hz, s.seed, 0) * 0.025; y = noise(t * hz, s.seed, 1) * 0.025; r = noise(t * hz * 0.8, s.seed, 2)
            }
            ShakeStyle.impact -> {
                val every = 1.6 - f * 1.2
                val since = t % every
                val decay = exp(-since * 9)
                val hz = 12 + f * 14
                x = sin(2 * PI * hz * since + phase(s.seed, 3)) * 0.05 * decay
                y = sin(2 * PI * hz * 1.13 * since + phase(s.seed, 4)) * 0.05 * decay
                r = sin(2 * PI * hz * 0.9 * since + phase(s.seed, 5)) * decay
            }
            ShakeStyle.earthquake -> {
                val hz = 5 + f * 9
                x = noise(t * hz, s.seed, 6) * 0.03; y = noise(t * hz, s.seed, 7) * 0.04; r = noise(t * hz * 0.7, s.seed, 8)
            }
        }
        val maxTurn = 2.5 * PI / 180 * s.rotation.coerceIn(0.0, 1.0)
        return Offset(x * amp, y * amp, r * maxTurn * amp)
    }

    /** How much bigger the picture is drawn so its edges never show while it shakes. */
    fun zoom(s: CameraShakeFX, aspect: Double): Double {
        if (!s.autoZoom) return 1.0
        val amp = s.intensity.coerceIn(0.0, 1.0)
        val peak = when (s.style) { ShakeStyle.handheld -> 0.025 * 1.6; ShakeStyle.impact -> 0.05; ShakeStyle.earthquake -> 0.04 * 1.6 }
        val turn = 2.5 * PI / 180 * s.rotation.coerceIn(0.0, 1.0) * amp
        val a = maxOf(aspect, 1 / maxOf(aspect, 0.01))
        return (1 + 2 * peak * amp) * (cos(turn) + a * sin(turn))
    }

    /** The placement with the shake at `u` seconds into the clip (iOS FXRenderer.shaken). */
    fun shaken(base: ClipTransform, s: CameraShakeFX, u: Double, aspect: Double): ClipTransform {
        val o = offset(s, u)
        return base.copy(x = base.x + o.x, y = base.y + o.y, rotation = base.rotation + o.rotation, scale = base.scale * zoom(s, aspect))
    }

    private fun noise(u: Double, seed: Int, channel: Int): Double {
        val a = sin(u * 1.0 + phase(seed, channel * 3))
        val b = sin(u * 2.31 + phase(seed, channel * 3 + 1)) * 0.5
        val c = sin(u * 5.17 + phase(seed, channel * 3 + 2)) * 0.25
        return (a + b + c) / 1.75
    }

    /** Swift's 64-bit wrapping hash of the seed (same numbers as iOS). */
    fun phase(seed: Int, k: Int): Double {
        var h = (seed.toLong() * 7919 + k.toLong() * 104_729).toULong()
        h = h xor (h shr 33)
        h *= 0xff51afd7ed558ccdUL
        h = h xor (h shr 33)
        return (h % 10_000UL).toDouble() / 10_000 * 2 * PI
    }
}
