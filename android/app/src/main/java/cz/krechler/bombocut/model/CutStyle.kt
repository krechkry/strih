// Ported from Bombocut/Model/CutStyle.swift (iOS 1.4) and the pure parts of Engine/CutStyleRenderer.swift.
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

// Transition looks (1.4, TRANS in docs/1.4-backlog.md): Flash, Camera Shake, Film Light Leak and Glitch Flash.
// They sit on a cut as `CutTransition.style`, next to the plain kinds. The cut's `kind` stays a crossfade
// underneath, so an app that doesn't know the style still plays a normal transition. Each one remembers the
// settings it was last used with (app-wide); Reset goes back to the factory ones.

@Serializable
enum class CutStyleKind {
    flash, shake, lightLeak, glitch;

    val title: String
        get() = when (this) {
            flash -> "Flash"
            shake -> "Shake"
            lightLeak -> "Light Leak"
            glitch -> "Glitch"
        }
}

/** TRANS-01: a quick flash to a bright color right at the cut. */
@Serializable
data class FlashCut(
    val color: RGBA = RGBA.white,
    val intensity: Double = 0.9,
    val glow: Double = 0.5,
    val peak: Double = 0.5,
)

/** TRANS-02: the picture shakes hard around the cut, peaking at it and settling after. */
@Serializable
data class ShakeCut(
    val intensity: Double = 0.6,
    val frequency: Double = 0.5,
    val rotation: Double = 0.4,
    val shutter: Double = 180.0,
    val seed: Int = 1,
)

/** The light colors of a light leak. */
@Serializable
enum class LeakPalette {
    warm, red, gold, pink;

    val title: String
        get() = when (this) {
            warm -> "Warm"
            red -> "Red"
            gold -> "Gold"
            pink -> "Pink"
        }

    /** The leaks take turns through these (linear-ish RGB, bright). */
    val colors: List<RGBA>
        get() = when (this) {
            warm -> listOf(RGBA(1.0, 0.45, 0.08), RGBA(1.0, 0.2, 0.05), RGBA(1.0, 0.78, 0.25))
            red -> listOf(RGBA(1.0, 0.12, 0.05), RGBA(0.9, 0.05, 0.15), RGBA(1.0, 0.4, 0.1))
            gold -> listOf(RGBA(1.0, 0.75, 0.2), RGBA(1.0, 0.9, 0.45), RGBA(1.0, 0.55, 0.1))
            pink -> listOf(RGBA(1.0, 0.3, 0.5), RGBA(1.0, 0.55, 0.3), RGBA(0.85, 0.25, 0.8))
        }
}

/** TRANS-03: film stock light leaks racing across the frame; the cut hides under the brightest moment. */
@Serializable
data class LeakCut(
    val intensity: Double = 0.8,
    val speed: Double = 0.6,
    val count: Int = 3,
    val palette: LeakPalette = LeakPalette.warm,
    val seed: Int = 1,
)

/** TRANS-04: the clip going out breaks into blocks that scramble, then rebuild into the clip coming in. */
@Serializable
data class GlitchCut(
    val blockSize: Double = 0.4,
    val randomness: Double = 0.6,
    val rgbSplit: Double = 0.5,
    val flash: Boolean = true,
    val seed: Int = 1,
)

/** The look of a transition. Only `kind` plays; the settings of the other kinds are not kept. */
@Serializable
data class CutStyle(
    val kind: CutStyleKind,
    val flash: FlashCut? = null,
    val shake: ShakeCut? = null,
    val leak: LeakCut? = null,
    val glitch: GlitchCut? = null,
) {
    val flashSettings: FlashCut get() = flash ?: FlashCut()
    val shakeSettings: ShakeCut get() = shake ?: ShakeCut()
    val leakSettings: LeakCut get() = leak ?: LeakCut()
    val glitchSettings: GlitchCut get() = glitch ?: GlitchCut()

    /** Remembered as the settings to start with next time. */
    fun remember() {
        val text = when (kind) {
            CutStyleKind.flash -> BomboJson.encodeToString(FlashCut.serializer(), flashSettings)
            CutStyleKind.shake -> BomboJson.encodeToString(ShakeCut.serializer(), shakeSettings)
            CutStyleKind.lightLeak -> BomboJson.encodeToString(LeakCut.serializer(), leakSettings)
            CutStyleKind.glitch -> BomboJson.encodeToString(GlitchCut.serializer(), glitchSettings)
        }
        Defaults.store.set(memoryKey(kind), text)
    }

    companion object {
        private fun memoryKey(kind: CutStyleKind) = "cutLast." + kind.name

        /** With the settings last used for it (or the factory ones). */
        fun remembered(kind: CutStyleKind): CutStyle {
            val text = Defaults.store.string(memoryKey(kind))
            fun <T> read(s: KSerializer<T>): T? = text?.let { runCatching { BomboJson.decodeFromString(s, it) }.getOrNull() }
            return when (kind) {
                CutStyleKind.flash -> CutStyle(kind, flash = read(FlashCut.serializer()) ?: FlashCut())
                CutStyleKind.shake -> CutStyle(kind, shake = read(ShakeCut.serializer()) ?: ShakeCut())
                CutStyleKind.lightLeak -> CutStyle(kind, leak = read(LeakCut.serializer()) ?: LeakCut())
                CutStyleKind.glitch -> CutStyle(kind, glitch = read(GlitchCut.serializer()) ?: GlitchCut())
            }
        }

        fun factory(kind: CutStyleKind): CutStyle = when (kind) {
            CutStyleKind.flash -> CutStyle(kind, flash = FlashCut())
            CutStyleKind.shake -> CutStyle(kind, shake = ShakeCut())
            CutStyleKind.lightLeak -> CutStyle(kind, leak = LeakCut())
            CutStyleKind.glitch -> CutStyle(kind, glitch = GlitchCut())
        }
    }
}

/** The snappiness and motion blur last used for a zoom, slide or pop (app-wide, kept across restarts). */
object CutMotionMemory {
    var snap: Double
        get() = Defaults.store.double("cutLast.snap") ?: CutTransition.DEFAULT_SNAP
        set(v) = Defaults.store.set("cutLast.snap", v)

    var shutter: Double
        get() = Defaults.store.double("cutLast.shutter") ?: CutTransition.DEFAULT_SHUTTER
        set(v) = Defaults.store.set("cutLast.shutter", v)
}

// Timing (pure, shared by the renderer and the tests)
object CutStyleCurve {
    /** The snappy ease of the backlog's rules (like cubic-bezier(0.7, 0, 0.2, 1)). */
    fun snappy(p: Double): Double = bezier(p.coerceIn(0.0, 1.0), 0.7, 0.0, 0.2, 1.0)

    /** How bright a flash is `p` into the transition, peaking (1) at `peak`. */
    fun flash(p: Double, peak: Double): Double {
        val pk = peak.coerceIn(0.1, 0.9)
        if (p <= pk) return snappy(p / pk).pow(2)
        return (1 - snappy((p - pk) / (1 - pk))).pow(1.6)
    }

    /** The shake's strength `p` into the transition: strongest at the cut, gone at both ends. */
    fun shake(p: Double): Double {
        val x = (p.coerceIn(0.0, 1.0) - 0.5) / 0.5
        val w = if (x < 0) 1 - x * x else (1 - x).pow(2.2)
        return maxOf(0.0, w)
    }

    /** Cubic bezier easing from (0, 0) to (1, 1) through (x1, y1) and (x2, y2): y at x. */
    fun bezier(x: Double, x1: Double, y1: Double, x2: Double, y2: Double): Double {
        fun cx(t: Double) = 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t
        fun cy(t: Double) = 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t
        var lo = 0.0; var hi = 1.0
        repeat(30) {
            val mid = (lo + hi) / 2
            if (cx(mid) < x) lo = mid else hi = mid
        }
        return cy((lo + hi) / 2)
    }
}

/** The shake transition's move at a moment: offset (canvas fractions, + = right / down), turn (radians), zoom. */
data class ShakePose(val dx: Double, val dy: Double, val turn: Double, val zoom: Double)

/** The pure maths of CutStyleRenderer.swift (the pictures are drawn by engine/CutStyleShader.kt). */
object CutStyleMath {
    fun unit(x: Double) = x.coerceIn(0.0, 1.0)

    fun smooth(x: Double): Double { val t = x.coerceIn(0.0, 1.0); return t * t * (3 - 2 * t) }

    /** The shake's move `u` seconds into the transition. */
    fun shakePose(s: ShakeCut, u: Double, length: Double, aspect: Double): ShakePose {
        val env = CutStyleCurve.shake(u / maxOf(length, 1e-3))
        val amp = unit(s.intensity) * env
        if (amp <= 0.0001) return ShakePose(0.0, 0.0, 0.0, 1.0)
        val hz = 6 + unit(s.frequency) * 14
        val reach = 0.06
        val dx = noise(u * hz, s.seed, 0) * reach * amp
        val dy = noise(u * hz * 1.07, s.seed, 1) * reach * amp
        val maxTurn = 4 * PI / 180 * unit(s.rotation)
        val turn = noise(u * hz * 0.8, s.seed, 2) * maxTurn * amp
        val a = maxOf(aspect, 1 / maxOf(aspect, 0.01))
        val cover = cos(maxTurn * amp) + a * sin(maxTurn * amp)
        return ShakePose(dx, dy, turn, (1 + 2 * reach * amp) * cover)
    }

    /** A number in 0..<1 for this seed and slot, the same every time (iOS CutStyleRenderer.rand). */
    fun rand(seed: Int, slot: Int): Double {
        val v = (seed.toLong() * 73_856_093L) xor (slot.toLong() * 19_349_663L) xor 0x5bd1e995L
        var h = v.toULong()
        h = h xor (h shr 33)
        h *= 0xff51afd7ed558ccdUL
        h = h xor (h shr 33)
        h *= 0xc4ceb9fe1a85ec53UL
        h = h xor (h shr 33)
        return (h % 1_000_000UL).toDouble() / 1_000_000
    }

    private fun noise(u: Double, seed: Int, channel: Int): Double {
        val a = sin(u * 1.0 + rand(seed, channel * 3) * 2 * PI)
        val b = sin(u * 2.31 + rand(seed, channel * 3 + 1) * 2 * PI) * 0.5
        val c = sin(u * 5.17 + rand(seed, channel * 3 + 2) * 2 * PI) * 0.25
        return (a + b + c) / 1.75
    }

    /** One light leak patch at progress p: center and size (pixels), color times brightness. */
    data class Patch(val cx: Double, val cy: Double, val w: Double, val h: Double, val r: Double, val g: Double, val b: Double)

    /** The leak's patches and the warm wash (added over the frame) at progress p for a w x h frame. */
    fun leakPatches(l: LeakCut, p: Double, w: Double, h: Double): Pair<List<Patch>, RGBA> {
        val env = CutStyleCurve.flash(p, 0.5)
        val k = env * unit(l.intensity)
        val colors = l.palette.colors
        if (k <= 0.002) return emptyList<Patch>() to RGBA(0.0, 0.0, 0.0)
        val n = l.count.coerceIn(1, 6)
        val travel = 0.8 + 1.8 * unit(l.speed)
        val out = (0 until n).map { i ->
            fun r(slot: Int) = rand(l.seed, i * 16 + slot)
            val bw = w * (0.22 + 0.4 * r(0)); val bh = h * (0.45 + 0.9 * r(1))
            val cy = h * r(2)
            var f = 0.5 + (p - 0.5) * travel * (0.7 + 0.6 * r(3)) + (r(4) - 0.5) * 0.5
            if (r(5) > 0.7) f = 1 - f
            val cx = -bw / 2 + (w + bw) * f
            val c = colors[i % colors.size]
            val b = k * (0.55 + 0.45 * r(6))
            Patch(cx, cy, bw, bh, c.r * b, c.g * b, c.b * b)
        }
        val wash = colors[0]
        val ww = k * k * 0.35
        return out to RGBA(wash.r * ww, wash.g * ww, wash.b * ww)
    }

    /** The glitch's chaos at p: 0 at both ends, 1 at the switch. */
    fun glitchChaos(p: Double): Double = (1 - abs(p - 0.5) / 0.5).coerceAtLeast(0.0).pow(1.4)
}
