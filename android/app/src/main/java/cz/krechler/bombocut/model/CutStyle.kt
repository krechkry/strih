// Ported from Bombocut/Model/CutStyle.swift (iOS 1.4, TRANS-01..04): the transition looks Flash, Camera Shake, Film
// Light Leak and Glitch (and TRANS-05 Flash Mask), their settings, timing curves and random numbers (same as iOS).
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

@Serializable enum class CutStyleKind(val title: String) { flash("Flash"), shake("Shake"), lightLeak("Light Leak"), glitch("Glitch"), flashMask("Flash Mask") }

@Serializable
enum class LeakPalette(val title: String) {
    warm("Warm"), red("Red"), gold("Gold"), pink("Pink");
    val colors: List<RGBA> get() = when (this) {
        warm -> listOf(RGBA(1.0, 0.45, 0.08), RGBA(1.0, 0.2, 0.05), RGBA(1.0, 0.78, 0.25))
        red -> listOf(RGBA(1.0, 0.12, 0.05), RGBA(0.9, 0.05, 0.15), RGBA(1.0, 0.4, 0.1))
        gold -> listOf(RGBA(1.0, 0.75, 0.2), RGBA(1.0, 0.9, 0.45), RGBA(1.0, 0.55, 0.1))
        pink -> listOf(RGBA(1.0, 0.3, 0.5), RGBA(1.0, 0.55, 0.3), RGBA(0.85, 0.25, 0.8))
    }
}

@Serializable data class FlashCut(val color: RGBA = RGBA.white, val intensity: Double = 0.9, val glow: Double = 0.5, val peak: Double = 0.5)
@Serializable data class ShakeCut(val intensity: Double = 0.6, val frequency: Double = 0.5, val rotation: Double = 0.4, val shutter: Double = 180.0, val seed: Int = 1)
@Serializable data class LeakCut(val intensity: Double = 0.8, val speed: Double = 0.6, val count: Int = 3, val palette: LeakPalette = LeakPalette.warm, val seed: Int = 1)
@Serializable data class GlitchCut(val blockSize: Double = 0.4, val randomness: Double = 0.6, val rgbSplit: Double = 0.5, val flash: Boolean = true, val seed: Int = 1)

/**
 * TRANS-05 (iOS FlashMaskCut): the person (or main subject) of the clip coming in, frozen as it is when the
 * transition starts, lights up as a glowing silhouette over the clip going out; then a hard cut to the new clip,
 * which flashes. `hold`: 0.2...0.85 of the transition before the cut, `flashLength`: 0.1...1 of the time after it.
 */
@Serializable data class FlashMaskCut(val color: RGBA = RGBA.white, val glow: Double = 0.6, val hold: Double = 0.6, val pop: Boolean = true,
                                      val flash: Double = 0.8, val flashLength: Double = 0.6, val subject: SubjectMask.Kind = SubjectMask.Kind.person) {
    /** Where the hard cut is (part of the transition). */
    val cut: Double get() = hold.coerceIn(0.2, 0.85)
}

/** The look of a transition. Only `kind` plays. */
@Serializable
data class CutStyle(val kind: CutStyleKind, val flash: FlashCut? = null, val shake: ShakeCut? = null,
                    val leak: LeakCut? = null, val glitch: GlitchCut? = null, val flashMask: FlashMaskCut? = null) {
    val flashSettings get() = flash ?: FlashCut()
    val shakeSettings get() = shake ?: ShakeCut()
    val leakSettings get() = leak ?: LeakCut()
    val glitchSettings get() = glitch ?: GlitchCut()
    val flashMaskSettings get() = flashMask ?: FlashMaskCut()

    companion object {
        fun factory(kind: CutStyleKind) = when (kind) {
            CutStyleKind.flash -> CutStyle(kind, flash = FlashCut())
            CutStyleKind.shake -> CutStyle(kind, shake = ShakeCut())
            CutStyleKind.lightLeak -> CutStyle(kind, leak = LeakCut())
            CutStyleKind.glitch -> CutStyle(kind, glitch = GlitchCut())
            CutStyleKind.flashMask -> CutStyle(kind, flashMask = FlashMaskCut())
        }
    }
}

object CutStyleCurve {
    fun snappy(p: Double) = bezier(p.coerceIn(0.0, 1.0), 0.7, 0.0, 0.2, 1.0)

    /** How bright a flash is `p` into the transition, peaking (1) at `peak`. */
    fun flash(p: Double, peak: Double): Double {
        val pk = peak.coerceIn(0.1, 0.9)
        return if (p <= pk) snappy(p / pk).pow(2) else (1 - snappy((p - pk) / (1 - pk))).pow(1.6)
    }

    /** The shake's strength: strongest at the cut, gone at both ends. */
    fun shake(p: Double): Double {
        val x = (p.coerceIn(0.0, 1.0) - 0.5) / 0.5
        return maxOf(0.0, if (x < 0) 1 - x * x else (1 - x).pow(2.2))
    }

    fun bezier(x: Double, x1: Double, y1: Double, x2: Double, y2: Double): Double {
        fun cx(t: Double) = 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t
        fun cy(t: Double) = 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t
        var lo = 0.0; var hi = 1.0
        repeat(40) { val m = (lo + hi) / 2; if (cx(m) < x) lo = m else hi = m }
        return cy((lo + hi) / 2)
    }

    /** A number in 0..1 for this seed and slot (iOS CutStyleRenderer.rand, 64-bit wrapping). */
    fun rand(seed: Int, slot: Int): Double {
        var h = ((seed.toLong() * 73_856_093) xor (slot.toLong() * 19_349_663) xor 0x5bd1e995L).toULong()
        h = h xor (h shr 33); h *= 0xff51afd7ed558ccdUL
        h = h xor (h shr 33); h *= 0xc4ceb9fe1a85ec53UL
        h = h xor (h shr 33)
        return (h % 1_000_000UL).toDouble() / 1_000_000
    }

    private fun noise(u: Double, seed: Int, ch: Int): Double {
        val a = sin(u + rand(seed, ch * 3) * 2 * PI)
        val b = sin(u * 2.31 + rand(seed, ch * 3 + 1) * 2 * PI) * 0.5
        val c = sin(u * 5.17 + rand(seed, ch * 3 + 2) * 2 * PI) * 0.25
        return (a + b + c) / 1.75
    }

    data class ShakePose(val dx: Double, val dy: Double, val turn: Double, val zoom: Double)

    /** The shake's move `u` seconds into the transition (iOS CutStyleRenderer.shakePose). */
    fun shakePose(s: ShakeCut, u: Double, length: Double, aspect: Double): ShakePose {
        val env = shake(u / maxOf(length, 1e-3))
        val amp = s.intensity.coerceIn(0.0, 1.0) * env
        if (amp <= 0.0001) return ShakePose(0.0, 0.0, 0.0, 1.0)
        val hz = 6 + s.frequency.coerceIn(0.0, 1.0) * 14
        val reach = 0.06
        val maxTurn = 4 * PI / 180 * s.rotation.coerceIn(0.0, 1.0)
        val a = maxOf(aspect, 1 / maxOf(aspect, 0.01))
        val cover = cos(maxTurn * amp) + a * sin(maxTurn * amp)
        return ShakePose(noise(u * hz, s.seed, 0) * reach * amp, noise(u * hz * 1.07, s.seed, 1) * reach * amp,
                         noise(u * hz * 0.8, s.seed, 2) * maxTurn * amp, (1 + 2 * reach * amp) * cover)
    }

    /** Glitch's chaos: 0 at both ends, 1 at the switch. */
    fun chaos(p: Double) = (1 - abs(p - 0.5) / 0.5).coerceAtLeast(0.0).pow(1.4)
}
