// Ported from Bombocut/Model/ChromaKey.swift (iOS ad3827a). The keyer math is the shader's reference.
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable

@KeepGeneratedSerializer @Serializable(with = ChromaKeyKeep::class)
data class ChromaKey(
    val color: RGBA = green,
    val strength: Double = 0.6,
    val softness: Double = 0.3,
    val spill: Double = 0.35,
    val edge: Double = 0.0,
    val feather: Double = 0.0,
    val fillHoles: Double = 0.0,
    override val extra: Extra? = null,
) : Keeps {
    enum class Screen { green, blue, picked }
    val screen: Screen get() = if (color.near(green)) Screen.green else if (color.near(blue)) Screen.blue else Screen.picked

    /** The key color's main channel (0 red, 1 green, 2 blue). */
    val channel: Int
        get() { val c = listOf(color.r, color.g, color.b); return c.indices.maxByOrNull { c[it] } ?: 1 }

    val fade: Double get() = 0.05 + 0.4 * softness
    val threshold: Double get() = maxOf(1 - 0.8 * strength, fade + 0.05)

    fun screenAmount(r: Double, g: Double, b: Double): Double {
        val ch = channel
        fun diff(v: List<Double>) = v[ch] - (v.indices.filter { it != ch }.maxOfOrNull { v[it] } ?: 0.0)
        val own = maxOf(diff(listOf(color.r, color.g, color.b)), 0.05)
        return diff(listOf(r, g, b)) / own
    }

    /** The matte (1 = keep, 0 = gone) and the color with the spill taken off. */
    fun key(r: Double, g: Double, b: Double): List<Double> {
        val e = screenAmount(r, g, b)
        val alpha = ((threshold - e) / fade).coerceIn(0.0, 1.0)
        if (spill <= 0.005) return listOf(alpha, r, g, b)
        val v = doubleArrayOf(r, g, b)
        val ch = channel
        val others = v.indices.filter { it != ch }.maxOf { v[it] }
        v[ch] -= spill * maxOf(0.0, v[ch] - others)
        return listOf(alpha, v[0], v[1], v[2])
    }

    companion object {
        val green = RGBA(0.15, 0.75, 0.3)
        val blue = RGBA(0.1, 0.3, 0.85)
    }
}

/**
 * The key on a picture held in memory (picture layers, which Android draws on the CPU): iOS KeyRenderer.apply with
 * the same matte cleanup sizes as the GPU effect (`ChromaKeyEffect.cleanup`).
 */
object KeyMath {
    /** The cleaned-up matte of ARGB pixels (1 keeps). */
    fun matte(px: IntArray, w: Int, h: Int, k: ChromaKey): FloatArray {
        var m = FloatArray(px.size) { i ->
            val p = px[i]
            k.key(((p shr 16) and 255) / 255.0, ((p shr 8) and 255) / 255.0, (p and 255) / 255.0)[0].toFloat()
        }
        val short = minOf(w, h).toDouble()
        if (k.fillHoles > 0.005) {
            val r = maxOf(1, Math.round(k.fillHoles * short * 0.012).toInt())
            m = MaskMath.morph(MaskMath.morph(m, w, h, r, true), w, h, r, false)
        }
        if (kotlin.math.abs(k.edge) > 0.005) m = MaskMath.morph(m, w, h, maxOf(1, Math.round(kotlin.math.abs(k.edge) * short * 0.008).toInt()), k.edge > 0)
        if (k.feather > 0.005) m = MaskMath.blur(m, w, h, k.feather * short * 0.01)
        return m
    }

    /** The keyed pixels (see-through where the key color was), or the matte in black and white (`showMatte`). */
    fun apply(px: IntArray, w: Int, h: Int, k: ChromaKey, showMatte: Boolean = false): IntArray {
        val m = matte(px, w, h, k)
        return IntArray(px.size) { i ->
            val p = px[i]
            val a = m[i] * ((p ushr 24) / 255f)
            if (showMatte) { val v = (a * 255 + 0.5f).toInt().coerceIn(0, 255); return@IntArray (255 shl 24) or (v shl 16) or (v shl 8) or v }
            val o = k.key(((p shr 16) and 255) / 255.0, ((p shr 8) and 255) / 255.0, (p and 255) / 255.0)
            fun c(v: Double) = (v.coerceIn(0.0, 1.0) * 255 + 0.5).toInt()
            ((a * 255 + 0.5f).toInt().coerceIn(0, 255) shl 24) or (c(o[1]) shl 16) or (c(o[2]) shl 8) or c(o[3])
        }
    }
}
