// Ported from Bombocut/Model/Captions.swift (iOS ad3827a). Part 1: the stored data. Line cutting
// (CaptionCutter), split / merge / restyle and the remap after edits come with the captions port.
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import java.util.UUID

@Serializable
data class CaptionWord(val text: String, val start: Double, val end: Double, val confidence: Double? = null)

@Serializable
data class CaptionCue(
    @Serializable(with = UUIDSerializer::class) val id: UUID = UUID.randomUUID(),
    val start: Double,
    val end: Double,
    val text: String,
    val words: List<CaptionWord>,
    /** Disable: this line isn't shown (iOS). */
    val disabled: Boolean? = null,
) {
    /** Swift setText: the new text, its words spread evenly over the line (by letters), after a manual edit. */
    fun withText(t: String): CaptionCue {
        val tokens = t.split(' ', '\n').filter { it.isNotEmpty() }
        if (tokens.isEmpty()) return copy(text = t, words = emptyList())
        val total = tokens.sumOf { it.length }.toDouble()
        var cursor = start
        val ws = tokens.map { w ->
            val d = (end - start) * w.length / maxOf(total, 1.0)
            val word = CaptionWord(w, cursor, cursor + d)
            cursor += d
            word
        }
        return copy(text = t, words = ws)
    }
}

@Serializable enum class CaptionFont { heavy, rounded, condensed, avenir, futura, serif, typewriter, mono }

@Serializable(with = CaptionAnimSerializer::class)
enum class CaptionAnim {
    none, fade, pop, slide, highlight, words, typewriter, bounce, popWords;
    val title: String
        get() = when (this) {
            none -> "None"; fade -> "Fade"; pop -> "Pop"; slide -> "Slide up"; highlight -> "Highlight"
            words -> "Word by word"; typewriter -> "Typewriter"; bounce -> "Bounce"; popWords -> "Pop words"
        }
}

/** An animation this version does not know yet falls back to Fade instead of failing the project (iOS 1.4). */
object CaptionAnimSerializer : kotlinx.serialization.KSerializer<CaptionAnim> {
    override val descriptor = kotlinx.serialization.descriptors.PrimitiveSerialDescriptor("CaptionAnim",
        kotlinx.serialization.descriptors.PrimitiveKind.STRING)
    override fun serialize(encoder: kotlinx.serialization.encoding.Encoder, value: CaptionAnim) = encoder.encodeString(value.name)
    override fun deserialize(decoder: kotlinx.serialization.encoding.Decoder): CaptionAnim {
        val raw = decoder.decodeString()
        return CaptionAnim.entries.firstOrNull { it.name == raw } ?: CaptionAnim.fade
    }
}

@Serializable
data class CaptionStyle(
    val font: CaptionFont = CaptionFont.heavy,
    val fontName: String? = null,
    val fontWeight: Double? = null,
    val size: Double = 0.065,
    val text: RGBA = RGBA.white,
    val highlight: RGBA = RGBA.lime,
    val stroke: RGBA = RGBA.black,
    val strokeWidth: Double = 0.0,
    val strokeOutside: Boolean = true,
    val tracking: Double = 0.0,
    val lineSpacing: Double = 1.0,
    val box: Boolean = false,
    val boxColor: RGBA = RGBA.black,
    val boxOpacity: Double = 0.7,
    val shadow: Boolean = true,
    val shadowOpacity: Double = 0.75,
    val shadowBlur: Double = 0.18,
    val shadowAngle: Double = 90.0,
    val shadowDistance: Double = 0.05,
    val caps: Boolean = false,
    val y: Double = 0.72,
    val x: Double = 0.0,
    val rotation: Double = 0.0,
    val lines: Int = 2,
    val maxChars: Int = 32,
    val anim: CaptionAnim = CaptionAnim.fade,
    val punctuation: Boolean = false,
    val behindSubject: Boolean = false,
    val naturalBreaks: Boolean = true,
    /** Words take these colors in turn (null in the list = the text color), counted along the whole track. */
    val wordColors: List<RGBA?>? = null,
    /** The shadow's color (null = black); a light one with no distance reads as a glow. */
    val shadowColor: RGBA? = null,
    /** Box corners, fraction of the font size (null = the usual soft corners, 0 = square). */
    val boxRadius: Double? = null,
    /** The Highlight animation puts a box in the highlight color behind the spoken word (the letters keep their color). */
    val wordBox: Boolean? = null,
    /** A second font for one word of each caption, so two fonts mix (Mixed font): the spoken word (captions), the
     *  longest word where nothing is spoken (text layers, cards). Null: one font. */
    val mixFontName: String? = null,
    val mixFontWeight: Double? = null,
    /** The box hugs the letters of each line (no room above or below them). Null: the usual roomy box. */
    val boxTight: Boolean? = null,
    /** The spoken word takes one of these colors (Brainrot), the others keep the text color. The pick looks random
     *  but is fixed by the word's place on the track, so preview and export match. Null: off. */
    val activeColors: List<RGBA>? = null,
) {
    companion object {
        /** Brainrot's word colors: mostly white, every other word purple or yellow. */
        val brainrotColors: List<RGBA?> = listOf(null, RGBA.brainrotPurple, null, RGBA.brainrotYellow)
    }
}

@Serializable
data class CaptionTemplate(
    @Serializable(with = UUIDSerializer::class) val id: UUID = UUID.randomUUID(),
    val name: String,
    val style: CaptionStyle,
    val builtIn: Boolean = false,
) {
    companion object {
        val cleanID: UUID = UUID.fromString("00000000-0000-0000-0000-0000000000C1")
        val punchID: UUID = UUID.fromString("00000000-0000-0000-0000-0000000000C2")
        val boxID: UUID = UUID.fromString("00000000-0000-0000-0000-0000000000C3")

        /** The presets every captions track can start from (iOS 1.4 fa38194: eight looks). Clean keeps its id from
         *  the start; Punch and Box left the set, projects that use them keep their look (the style is in the project). */
        val builtIns: List<CaptionTemplate> by lazy {
            val clean = CaptionStyle(anim = CaptionAnim.fade)
            // big bold capitals, thin black outline, every other word purple or yellow, the spoken word jumps
            val brainrot = CaptionStyle(fontName = "Montserrat-Thin", fontWeight = 900.0, caps = true, size = 0.075,
                strokeWidth = 0.55, shadow = true, shadowOpacity = 0.9, shadowBlur = 0.0, shadowDistance = 0.06,
                wordColors = CaptionStyle.brainrotColors, lines = 1, maxChars = 18, y = 0.62, anim = CaptionAnim.bounce)
            // white condensed capitals, a box behind the spoken word
            val boxHighlight = CaptionStyle(fontName = "BarlowCondensed-ExtraBold", caps = true, size = 0.08,
                highlight = RGBA.brainrotPurple, wordBox = true, boxRadius = 0.12, shadowOpacity = 0.6, shadowBlur = 0.12,
                lines = 1, maxChars = 20, y = 0.65, anim = CaptionAnim.highlight)
            // narrow sans, warm white, a soft glow
            val mixed = CaptionStyle(fontName = "Oswald-Regular", fontWeight = 400.0, size = 0.07, text = RGBA.warmWhite,
                tracking = 0.02, shadowColor = RGBA.warmWhite, shadowOpacity = 0.55, shadowBlur = 0.45, shadowDistance = 0.0,
                anim = CaptionAnim.fade)
            // classic yellow film subtitles: long lines, a soft shadow
            val cinematic = CaptionStyle(fontName = "Inter-Regular", fontWeight = 600.0, size = 0.045, text = RGBA.subtitleYellow,
                strokeWidth = 0.15, shadowOpacity = 0.85, shadowBlur = 0.12, shadowDistance = 0.06, lines = 2, maxChars = 42,
                y = 0.86, anim = CaptionAnim.none)
            // yellow on a solid black block, square corners
            val cinematic2 = cinematic.copy(strokeWidth = 0.0, shadow = false, box = true, boxColor = RGBA.black,
                boxOpacity = 1.0, boxRadius = 0.0)
            // the letters type on
            val writeOn = CaptionStyle(fontName = "Inter-Regular", fontWeight = 700.0, size = 0.06, shadowOpacity = 0.7,
                shadowBlur = 0.15, anim = CaptionAnim.typewriter)
            // the words pop in one by one
            val popping = CaptionStyle(fontName = "Montserrat-Thin", fontWeight = 800.0, caps = true, size = 0.072,
                strokeWidth = 0.4, shadowOpacity = 0.6, shadowBlur = 0.1, lines = 1, maxChars = 18, y = 0.65,
                anim = CaptionAnim.popWords)
            fun t(n: Int, name: String, s: CaptionStyle) =
                CaptionTemplate(UUID.fromString("00000000-0000-0000-0000-0000000014%02X".format(n)), name, s, true)
            listOf(
                CaptionTemplate(cleanID, "Clean", clean, true),
                t(2, "Brainrot", brainrot), t(3, "Box highlight", boxHighlight), t(4, "Mixed font", mixed),
                t(5, "Cinematic", cinematic), t(6, "Cinematic 2", cinematic2), t(7, "Write on basic", writeOn),
                t(8, "Popping", popping),
            )
        }

        /** The presets before 1.4 (Clean, Punch, Box), exactly as they were. */
        val legacyBuiltIns = listOf(
            CaptionTemplate(cleanID, "Clean", CaptionStyle(anim = CaptionAnim.fade), true),
            CaptionTemplate(punchID, "Punch", CaptionStyle(
                font = CaptionFont.heavy, caps = true, size = 0.085, strokeWidth = 0.6, shadow = false, lines = 1,
                maxChars = 16, y = 0.62, anim = CaptionAnim.highlight), true),
            CaptionTemplate(boxID, "Box", CaptionStyle(
                font = CaptionFont.rounded, box = true, boxOpacity = 0.85, shadow = false, size = 0.055, y = 0.8,
                anim = CaptionAnim.slide), true),
        )
    }
}

@Serializable
data class Captions(
    val language: String,
    val words: List<CaptionWord>,
    val cues: List<CaptionCue>,
    val style: CaptionStyle,
    @Serializable(with = UUIDSerializer::class) val templateID: UUID? = null,
    val cuts: List<Double>? = null,
    /** Disable: the whole track isn't shown (iOS isOff). */
    val disabled: Boolean? = null,
) {
    val isOff: Boolean get() = disabled == true
    fun cue(t: Double): CaptionCue? {
        var lo = 0; var hi = cues.size - 1
        while (lo <= hi) {
            val mid = (lo + hi) / 2
            val c = cues[mid]
            if (t < c.start) hi = mid - 1 else if (t >= c.end) lo = mid + 1 else return c
        }
        return null
    }
}
