// Ported from Bombocut/Engine/SpeechCleanup.swift (iOS ad3827a): the settings a clip stores. The engine is a rework.
package cz.krechler.bombocut.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder

@Serializable
enum class SpatialMixStyle {
    inFrame, studio, cinematic;
    val title: String get() = when (this) { inFrame -> "In frame"; studio -> "Studio"; cinematic -> "Cinematic" }
}

/** Speech settings of a clip: Audio Mix (iPhone spatial recordings only), noise removal, Restore voice. */
@Serializable(with = SpeechFXSerializer::class)
data class SpeechFX(
    val denoise: Double = 0.0,
    val restore: Double = 0.0,
    val mix: SpatialMixStyle? = null,
    val mixIntensity: Double = 0.6,
    /** Autotune (iOS 29, AUD-01): the voice snapped to the notes of a key, made last (engine/Autotune.kt). */
    val autotune: AutotuneFX? = null,
    override val extra: Extra? = null,
) : Keeps {
    /** Something is set (iOS SpeechFX.isActive, Autotune counts since iOS 29). */
    val isActive: Boolean get() = denoise > 0.001 || restore > 0.001 || mix != null || autotune != null

    companion object {
        /** The Speech panel's settings of `src` copied onto `dst` (Apply to other clips): Autotune has its own panel, so each keeps its own (iOS voiceCopy). */
        fun voiceCopy(src: SpeechFX?, dst: SpeechFX?): SpeechFX? =
            (src ?: SpeechFX()).copy(autotune = dst?.autotune).takeIf { it.isActive }
    }
}

/** A musical key: its tonic (0 = C ... 11 = B) and major / minor (iOS MusicKey). */
@KeepGeneratedSerializer @Serializable(with = MusicKeyKeep::class)
data class MusicKey(val tonic: Int, val minor: Boolean, override val extra: Extra? = null) : Keeps {
    /** The notes of its scale (natural minor), as pitch classes. */
    val notes: List<Int> get() = (if (minor) listOf(0, 2, 3, 5, 7, 8, 10) else listOf(0, 2, 4, 5, 7, 9, 11)).map { (it + tonic) % 12 }

    /** "A minor", or in Czech "a moll" / "C dur". */
    fun title(czech: Boolean): String {
        val t = (tonic % 12 + 12) % 12
        if (czech) { val n = namesCS[t]; return if (minor) n.lowercase() + " moll" else "$n dur" }
        return names[t] + if (minor) " minor" else " major"
    }

    companion object {
        val names = listOf("C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B")
        /** Czech note names: H is B, B is Bb. */
        val namesCS = listOf("C", "C#", "D", "Es", "E", "F", "F#", "G", "As", "A", "B", "H")
        /** All 24 keys: the majors, then the minors. */
        val all: List<MusicKey> get() = (0 until 12).map { MusicKey(it, false) } + (0 until 12).map { MusicKey(it, true) }
    }
}

/**
 * iOS AutotuneFX (29c): the pitch snaps to the key's notes at once (0 ms, always since 2026-12-06), Vocoder and Robo
 * (0 to 1) add more. `strength` and `speed` are kept so older projects open and save the same.
 */
@KeepGeneratedSerializer @Serializable(with = AutotuneFXKeep::class)
data class AutotuneFX(
    val strength: Double = 1.0, val speed: Double = 1.0, val key: MusicKey? = null, val found: MusicKey? = null,
    val vocoder: Double = 0.0, val robo: Double = 0.0,
    override val extra: Extra? = null,
) : Keeps {
    /** Retune speed in milliseconds (iOS 29b): speed 1 = 0 ms (the autotune effect), 0 = 400 ms (natural). */
    val retuneMs: Double get() = (1 - speed.coerceIn(0.0, 1.0)) * slowestRetuneMs
    /** The key the voice is tuned to (null: found from the voice while it is made). */
    val used: MusicKey? get() = key ?: found

    companion object { const val slowestRetuneMs = 400.0 }
}

@Serializable
private data class SpeechFXStored(
    val denoise: Double? = null, val restore: Double? = null, val enhance: Boolean? = null,
    val mix: SpatialMixStyle? = null, val mixIntensity: Double? = null, val autotune: AutotuneFX? = null,
    val extra: Extra? = null,
)

object SpeechFXSerializer : KeepingSerializer<SpeechFX>({ SpeechFXPlain }, all, { SpeechFXPlain.stored })

private object SpeechFXPlain : KSerializer<SpeechFX> {
    val stored = SpeechFXStored.serializer()
    override val descriptor: SerialDescriptor = stored.descriptor
    override fun deserialize(decoder: Decoder): SpeechFX {
        val s = decoder.decodeSerializableValue(stored)
        // `enhance` is the old voice enhancer: read as Restore voice
        return SpeechFX(s.denoise ?: 0.0, s.restore ?: (if (s.enhance == true) 1.0 else 0.0), s.mix, s.mixIntensity ?: 0.6, s.autotune, s.extra)
    }
    override fun serialize(encoder: Encoder, value: SpeechFX) = encoder.encodeSerializableValue(stored,
        SpeechFXStored(value.denoise, if (value.restore > 0.001) value.restore else null, null, value.mix, value.mixIntensity, value.autotune, value.extra))
}
