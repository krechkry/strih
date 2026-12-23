// Ported from Bombocut/Model/BokehFX.swift (iOS 1.5 16): two lens blurs, both a real bokeh (bright points open up
// into the shape of the lens's aperture). Lens Blur: blades, imperfections, Use subject. Helios: the old Soviet
// Helios 44, a sharp middle and round discs that turn into cat's eyes along circles toward the edges.
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import kotlin.math.pow
import kotlin.math.sqrt

/** The aperture's shape: round (0), or a polygon with this many blades (iOS saves the number). */
@Serializable(with = BokehBladesSerializer::class)
enum class BokehBlades(val n: Int) {
    round(0), five(5), six(6), seven(7), eight(8), nine(9);
    val title: String get() = if (this == round) "Round" else "$n"
}

object BokehBladesSerializer : kotlinx.serialization.KSerializer<BokehBlades> {
    override val descriptor = kotlinx.serialization.descriptors.PrimitiveSerialDescriptor("BokehBlades", kotlinx.serialization.descriptors.PrimitiveKind.INT)
    override fun deserialize(decoder: kotlinx.serialization.encoding.Decoder): BokehBlades {
        val n = decoder.decodeInt()
        return BokehBlades.entries.firstOrNull { it.n == n } ?: throw kotlinx.serialization.SerializationException("BokehBlades $n")
    }
    override fun serialize(encoder: kotlinx.serialization.encoding.Encoder, value: BokehBlades) = encoder.encodeInt(value.n)
}

/** What stays sharp with Use subject: people or the main subject (anything in front). */
@Serializable enum class BokehSubject(val title: String) {
    person("People"), subject("Main subject");
    val maskKind: SubjectMask.Kind get() = if (this == person) SubjectMask.Kind.person else SubjectMask.Kind.subject
}

/** Lens Blur's settings. */
@KeepGeneratedSerializer @Serializable(with = LensBlurFXKeep::class)
data class LensBlurFX(
    val amount: Double = 0.5,
    val blades: BokehBlades = BokehBlades.six,
    val imperfections: Double = 0.3,
    val highlights: Double = 0.6,
    val useSubject: Boolean = false,
    val subject: BokehSubject = BokehSubject.person,
    override val extra: Extra? = null,
) : Keeps {
    val params: BokehParams get() {
        val k = BokehParams.unit(imperfections)
        return BokehParams(
            radius = BokehParams.radius(amount), blades = blades.n, highlight = BokehParams.highlight(highlights),
            rim = 0.2 + 0.5 * k, onion = 0.5 * k, fringe = 0.06 * k, catEye = 0.6 * k, uneven = 0.6 * k,
            subject = if (useSubject) subject else null,
        )
    }
}

/** Helios's settings. */
@KeepGeneratedSerializer @Serializable(with = HeliosFXKeep::class)
data class HeliosFX(
    val amount: Double = 0.6,
    val swirl: Double = 0.6,
    val sharpArea: Double = 0.35,
    val highlights: Double = 0.7,
    val useSubject: Boolean = true,
    val subject: BokehSubject = BokehSubject.person,
    override val extra: Extra? = null,
) : Keeps {
    val params: BokehParams get() {
        val k = BokehParams.unit(swirl)
        val s = BokehParams.unit(sharpArea)
        return BokehParams(
            radius = BokehParams.radius(amount) * 1.5, blades = 0,
            highlight = minOf(BokehParams.highlight(highlights) + 0.08, 0.97),
            rim = 0.3 + 0.4 * BokehParams.unit(highlights), helios = true, vesica = 0.25 + 0.95 * k, stretch = 0.35 * k,
            center = 0.6, sharp = if (s < 0.001) 0.0 else 0.02 + 0.3 * s, falloff = 0.18,
            subject = if (useSubject) subject else null,
        )
    }
}

/** The numbers the bokeh kernel works with (pure, tested). Distances in the frame are fractions of its half diagonal
 *  from the center (0 middle, 1 corner); the blur radius is a fraction of the picture's short side. */
data class BokehParams(
    val radius: Double = 0.0,
    val blades: Int = 0,
    val rotation: Double = 0.3,
    val highlight: Double = 0.7,
    val rim: Double = 0.2,
    val onion: Double = 0.0,
    val fringe: Double = 0.0,
    val catEye: Double = 0.0,
    val uneven: Double = 0.0,
    val helios: Boolean = false,
    val vesica: Double = 0.0,
    val stretch: Double = 0.0,
    val center: Double = 1.0,
    val sharp: Double = 0.0,
    val falloff: Double = 0.0,
    val subject: BokehSubject? = null,
) {
    /** How big the discs are at `d` (0 center, 1 corner), as a part of the full radius. */
    fun size(d: Double): Double {
        if (!helios) return 1.0
        val x = unit(d)
        return center + (1 - center) * x * x * (3 - 2 * x)
    }

    /** A disc's cat's eye at `d`: width across and length along the circle, in disc radii (1 and 1: round). */
    fun catsEye(d: Double): Pair<Double, Double> {
        if (!helios) return 1.0 to 1.0
        val cv = vesica * unit((d - 0.08) / 0.92).pow(1.15)
        val x = unit(d)
        return (1 - cv / 2) to sqrt(1 - cv * cv / 4) * (1 + stretch * x * x)
    }

    /** Nothing to do (no blur at all). */
    val isOff: Boolean get() = radius < 0.0005

    companion object {
        fun unit(v: Double): Double = if (v.isFinite()) v.coerceIn(0.0, 1.0) else 0.0
        /** Amount to radius: up to 5 % of the short side, gentle at the bottom of the slider. */
        fun radius(amount: Double): Double { val a = unit(amount); return if (a < 0.001) 0.0 else 0.003 + 0.047 * a.pow(1.3) }
        fun highlight(h: Double): Double = 0.45 + 0.52 * unit(h)
    }
}
