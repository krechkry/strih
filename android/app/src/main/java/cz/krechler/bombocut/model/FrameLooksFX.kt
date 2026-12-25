// Ported from Bombocut/Model/GaussianBlurFX.swift, InvertColorFX.swift and WiggleFX.swift (iOS 1.5.2): the settings and
// the numbers of the three plain picture effects. Drawn by engine/FrameLooks.kt.
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import kotlin.math.floor
import kotlin.math.pow

private fun unit(v: Double): Double = if (v.isFinite()) v.coerceIn(0.0, 1.0) else 0.0

/** A plain soft blur of the whole picture; on a layer with see-through parts its edge blurs too. */
@KeepGeneratedSerializer @Serializable(with = GaussianBlurFXKeep::class)
data class GaussianBlurFX(val amount: Double = 0.4, override val extra: Extra? = null) : Keeps {
    /** The blur's sigma in pixels on a picture whose short side is `short`: up to 4 % of it, gentle at the bottom. */
    fun sigma(short: Double): Double {
        val a = unit(amount)
        if (a <= 0.001 || !short.isFinite() || short <= 0) return 0.0
        return short * 0.04 * a.pow(1.6)
    }
}

/** The picture's colors turned to their negative, all three channels or only some. See-through parts stay so. */
@KeepGeneratedSerializer @Serializable(with = InvertColorFXKeep::class)
data class InvertColorFX(val red: Boolean = true, val green: Boolean = true, val blue: Boolean = true, override val extra: Extra? = null) : Keeps {
    val any: Boolean get() = red || green || blue
}

/** Every pixel moved a little by a smooth noise that changes over time, like a hand drawn picture that boils. */
@KeepGeneratedSerializer @Serializable(with = WiggleFXKeep::class)
data class WiggleFX(
    val amount: Double = 0.3,   // how far the pixels move
    val size: Double = 0.4,     // how big the waves of the noise are
    val speed: Double = 0.35,   // how fast the smooth noise changes (0: it holds still)
    /** How many frames one shape stands before it jumps to a new one (`HoldFrames`), 0: it flows smoothly. A new one
     *  starts with the usual hold (`ClipFX.factory`); one saved before this was there flows as it did. */
    val hold: Int = 0,
    override val extra: Extra? = null,
) : Keeps {
    /** The farthest a pixel moves, in pixels, on a picture whose short side is `short` (up to 8 % of it). */
    fun reach(short: Double): Double {
        val a = unit(amount)
        if (a <= 0.001 || !short.isFinite() || short <= 0) return 0.0
        return short * 0.08 * a.pow(1.5)
    }

    /** The length of one wave of the noise, in pixels: 1.5 % of the short side up to 60 %. */
    fun wavelength(short: Double): Double {
        if (!short.isFinite() || short <= 0) return 1.0
        return maxOf(short * 0.015 * 40.0.pow(unit(size)), 1.0)
    }

    /** It flows smoothly instead of jumping from shape to shape. */
    val isSmooth: Boolean get() = hold <= 0

    /** How many times a second the smooth noise turns into a new one (0: a still warp, up to 6). */
    val rate: Double get() = 6 * unit(speed).pow(1.6)

    /** Where the noise is in time at `local` seconds into the clip or layer; held shapes sit on its whole steps. */
    fun phase(local: Double, steps: FrameSteps? = null, lead: Double = 0.0): Float =
        if (isSmooth) WiggleNoise.phase(local, rate) else WiggleNoise.phase(HoldFrames.index(local, hold, steps, lead).toDouble(), 1.0)

    companion object {
        /** Each clip or layer wiggles its own way, the same in the preview and the export: FNV-1a of its name. The
         *  ids are written like iOS writes them (capital letters), so a project wiggles alike on both. */
        fun seed(key: String): Int {
            var h = 2_166_136_261u
            for (b in key.toByteArray(Charsets.UTF_8)) h = (h xor (b.toInt() and 0xFF).toUInt()) * 16_777_619u
            return (h % 251u).toInt()
        }

        fun key(what: String, id: java.util.UUID): String = "$what ${id.toString().uppercase()}"
    }
}

/** The noise that moves the picture, the same math as the shader (FrameLooks.WIGGLE) and iOS's kernel. */
object WiggleNoise {
    /** The time axis repeats after this many noise steps, so the numbers stay small in a long video. */
    const val period = 1024f

    /** Where the noise is in time: `t` seconds at `rate` steps a second, kept under `period`. */
    fun phase(t: Double, rate: Double): Float {
        if (!t.isFinite() || !rate.isFinite() || rate <= 0) return 0f
        val z = (t * rate) % period.toDouble()
        return (if (z < 0) z + period else z).toFloat()
    }

    private fun fract(x: Float) = x - floor(x)

    /** A random number 0...1 for one corner of the noise grid. */
    fun hash(x: Float, y: Float, z: Float, seed: Float): Float {
        var a = fract((x + seed * 13) * 0.1031f); var b = fract((y + seed * 7) * 0.1031f)
        var c = fract((z - period * floor(z / period)) * 0.1031f)
        val d = a * (c + 31.32f) + b * (b + 31.32f) + c * (a + 31.32f)
        a += d; b += d; c += d
        return fract((a + b) * c)
    }

    /** Smooth value noise 0...1 at (x, y, z) in grid cells. */
    fun value(x: Float, y: Float, z: Float, seed: Float): Float {
        val ix = floor(x); val iy = floor(y); val iz = floor(z)
        fun s(f: Float) = f * f * f * (f * (f * 6 - 15) + 10)
        val ux = s(x - ix); val uy = s(y - iy); val uz = s(z - iz)
        fun mix(a: Float, b: Float, t: Float) = a + (b - a) * t
        fun layer(k: Float): Float =
            mix(mix(hash(ix, iy, iz + k, seed), hash(ix + 1, iy, iz + k, seed), ux),
                mix(hash(ix, iy + 1, iz + k, seed), hash(ix + 1, iy + 1, iz + k, seed), ux), uy)
        return mix(layer(0f), layer(1f), uz)
    }

    /** The move at (x, y, z) in grid cells: -1...1 sideways and up, two octaves. */
    fun offset(x: Float, y: Float, z: Float, seed: Int): Pair<Float, Float> {
        val s = seed.toFloat()
        fun two(zz: Float): Float {
            val a = value(x, y, zz, s) * 2 - 1
            val b = value(x * 2.03f + 5.2f, y * 2.03f + 1.3f, zz * 2, s) * 2 - 1
            return (a + 0.5f * b) / 1.5f
        }
        return two(z) to two(z + 337)
    }
}
