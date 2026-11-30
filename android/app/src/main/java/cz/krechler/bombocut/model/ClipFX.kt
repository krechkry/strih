// Ported from Bombocut/Model/ClipFX.swift (iOS 1.4).
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.sin

// Effects (1.4, EFF in docs/1.4-backlog.md): one video effect per clip, made from the clip's own picture.
// Not stackable: adding one replaces the one before. Each effect remembers the settings last used (app-wide) and
// starts with them next time; Reset goes back to the factory ones. Not the Adjust "effects" (Look.kt).

@Serializable
enum class FXKind {
    cameraShake, mosaic, vhs;

    val title: String
        get() = when (this) {
            cameraShake -> "Camera Shake"
            mosaic -> "Mosaic Blur"
            vhs -> "VHS Overlay"
        }
}

@Serializable
enum class ShakeStyle {
    handheld, impact, earthquake;

    val title: String
        get() = when (this) {
            handheld -> "Handheld"
            impact -> "Impact"
            earthquake -> "Earthquake"
        }
}

/** EFF-02: the picture shakes like a handheld camera, a hit or an earthquake. */
@Serializable
data class CameraShakeFX(
    val style: ShakeStyle = ShakeStyle.handheld,
    val intensity: Double = 0.4,      // 0...1 how far it moves
    val frequency: Double = 0.5,      // 0...1 how fast
    val rotation: Double = 0.3,       // 0...1 how much it tilts
    val shutter: Double = 180.0,      // motion blur, shutter angle in degrees (0 = none, 180 = a normal camera)
    val seed: Int = 1,                // another seed, another shake
    val autoZoom: Boolean = true,     // zooms in just enough that the edges never show
)

/** EFF-04: the picture in big squares (a censor blur). */
@Serializable
data class MosaicFX(val blockSize: Double = 0.3)

/** What the VHS overlay writes on the screen, like a VCR or a camcorder. */
@Serializable
enum class VHSText {
    off, play, rec;

    val title: String
        get() = when (this) {
            off -> "Off"
            play -> "PLAY"
            rec -> "REC"
        }
}

/** EFF-03: the picture as if played from an old VHS tape. */
@Serializable
data class VHSFX(
    val intensity: Double = 0.7,
    val scanlines: Double = 0.5,
    val noise: Double = 0.4,
    val tracking: Boolean = true,
    val trackingAmount: Double = 0.5,
    val jitter: Double = 0.4,
    val bleed: Double = 0.5,
    val text: VHSText = VHSText.play,
    val date: Boolean = true,
)

/** The effect on a clip. Only `kind` plays; the settings of the other kinds are not kept. */
@Serializable
data class ClipFX(
    val kind: FXKind,
    val shake: CameraShakeFX? = null,
    val mosaic: MosaicFX? = null,
    val vhs: VHSFX? = null,
) {
    val shakeSettings: CameraShakeFX get() = shake ?: CameraShakeFX()
    val mosaicSettings: MosaicFX get() = mosaic ?: MosaicFX()
    val vhsSettings: VHSFX get() = vhs ?: VHSFX()

    /** Remembered as the settings to start with next time. */
    fun remember() {
        when (kind) {
            FXKind.cameraShake -> FXMemory.save(kind, BomboJson.encodeToString(CameraShakeFX.serializer(), shakeSettings))
            FXKind.mosaic -> FXMemory.save(kind, BomboJson.encodeToString(MosaicFX.serializer(), mosaicSettings))
            FXKind.vhs -> FXMemory.save(kind, BomboJson.encodeToString(VHSFX.serializer(), vhsSettings))
        }
    }

    companion object {
        /** A new effect with the settings last used for it (or the factory ones). */
        fun remembered(kind: FXKind): ClipFX {
            val text = FXMemory.load(kind)
            fun <T> read(s: kotlinx.serialization.KSerializer<T>): T? =
                text?.let { runCatching { BomboJson.decodeFromString(s, it) }.getOrNull() }
            return when (kind) {
                FXKind.cameraShake -> ClipFX(kind, shake = read(CameraShakeFX.serializer()) ?: CameraShakeFX())
                FXKind.mosaic -> ClipFX(kind, mosaic = read(MosaicFX.serializer()) ?: MosaicFX())
                FXKind.vhs -> ClipFX(kind, vhs = read(VHSFX.serializer()) ?: VHSFX())
            }
        }

        /** The same effect with its factory settings. */
        fun factory(kind: FXKind): ClipFX = when (kind) {
            FXKind.cameraShake -> ClipFX(kind, shake = CameraShakeFX())
            FXKind.mosaic -> ClipFX(kind, mosaic = MosaicFX())
            FXKind.vhs -> ClipFX(kind, vhs = VHSFX())
        }
    }
}

/**
 * The settings each effect was last used with (app-wide, kept across restarts). iOS keeps the JSON as Data under
 * `fxLast.<kind>`; Android keeps the same JSON as text under the same key.
 */
object FXMemory {
    private fun key(kind: FXKind) = "fxLast." + kind.name
    fun load(kind: FXKind): String? = Defaults.store.string(key(kind))
    fun save(kind: FXKind, json: String) = Defaults.store.set(key(kind), json)
}

/** One clip's shake at a moment: offset (canvas fractions, + = right / down) and turn (radians). */
data class ShakeOffset(val x: Double, val y: Double, val rotation: Double)

// Camera shake motion (pure)
object ShakeMotion {
    /** The shake at `t` seconds into the clip. */
    fun offset(s: CameraShakeFX, t: Double): ShakeOffset {
        val amp = s.intensity.coerceIn(0.0, 1.0)
        if (amp <= 0.0001) return ShakeOffset(0.0, 0.0, 0.0)
        val f = s.frequency.coerceIn(0.0, 1.0)
        var x: Double; var y: Double; var r: Double
        when (s.style) {
            ShakeStyle.handheld -> {
                // slow, smooth drift with a little jitter: a camera held in the hand
                val hz = 0.6 + f * 3.4
                x = noise(t * hz, s.seed, 0) * 0.025
                y = noise(t * hz, s.seed, 1) * 0.025
                r = noise(t * hz * 0.8, s.seed, 2)
            }
            ShakeStyle.impact -> {
                // hits that ring out quickly: a fast shake that dies away, again and again
                val every = 1.6 - f * 1.2
                val since = t.rem(every)   // Swift truncatingRemainder: same sign as t
                val decay = exp(-since * 9)
                val hz = 12 + f * 14
                x = sin(2 * PI * hz * since + phase(s.seed, 3)) * 0.05 * decay
                y = sin(2 * PI * hz * 1.13 * since + phase(s.seed, 4)) * 0.05 * decay
                r = sin(2 * PI * hz * 0.9 * since + phase(s.seed, 5)) * decay
            }
            ShakeStyle.earthquake -> {
                // fast rumble that never settles
                val hz = 5 + f * 9
                x = noise(t * hz, s.seed, 6) * 0.03
                y = noise(t * hz, s.seed, 7) * 0.04
                r = noise(t * hz * 0.7, s.seed, 8)
            }
        }
        val maxTurn = 2.5 * PI / 180 * s.rotation.coerceIn(0.0, 1.0)
        return ShakeOffset(x * amp, y * amp, r * maxTurn * amp)
    }

    /** How much bigger the picture is drawn so its edges never show while it shakes. */
    fun zoom(s: CameraShakeFX, aspect: Double): Double {
        if (!s.autoZoom) return 1.0
        val amp = s.intensity.coerceIn(0.0, 1.0)
        val peak = when (s.style) {
            ShakeStyle.handheld -> 0.025 * 1.6
            ShakeStyle.impact -> 0.05
            ShakeStyle.earthquake -> 0.04 * 1.6
        }
        val turn = 2.5 * PI / 180 * s.rotation.coerceIn(0.0, 1.0) * amp
        // a turned frame needs to be bigger to cover the corners (both sides of the canvas)
        val a = maxOf(aspect, 1 / maxOf(aspect, 0.01))
        val turnCover = cos(turn) + a * sin(turn)
        return (1 + 2 * peak * amp) * turnCover
    }

    /** Smooth noise in -1...1 (a few sines with fixed odd ratios and the seed's phases). */
    private fun noise(u: Double, seed: Int, channel: Int): Double {
        val a = sin(u * 1.0 + phase(seed, channel * 3))
        val b = sin(u * 2.31 + phase(seed, channel * 3 + 1)) * 0.5
        val c = sin(u * 5.17 + phase(seed, channel * 3 + 2)) * 0.25
        return (a + b + c) / 1.75
    }

    /** Swift: UInt64(bitPattern: Int64(seed &* 7919 &+ k &* 104_729)), a murmur mix, % 10_000. */
    internal fun phase(seed: Int, k: Int): Double {
        var h = (seed.toLong() * 7919L + k.toLong() * 104_729L).toULong()
        h = h xor (h shr 33)
        h *= 0xff51afd7ed558ccdUL
        h = h xor (h shr 33)
        return (h % 10_000UL).toDouble() / 10_000 * 2 * PI
    }
}

/** The moments across the shutter around `local` (a 180 degree shutter at 30 fps stays open 1/60 s). */
fun shutterTimes(local: Double, shutter: Double, samples: Int): List<Double> {
    val open = (1.0 / 30) * shutter.coerceIn(0.0, 360.0) / 360
    if (open <= 0.0001 || samples < 2) return listOf(local)
    return (0 until samples).map { k -> local - open / 2 + open * k / (samples - 1) }
}
