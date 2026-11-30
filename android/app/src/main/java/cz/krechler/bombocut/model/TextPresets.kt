// Ported from Bombocut/Editor/TextPresets.swift (TextPreset, TextPresetStore): a saved look for text layers,
// everything in Text, Font and Style (size, spacing, font, colors, outline, shadow, box, capitals). Where the text
// sits stays its own. Shared by all projects in text-presets.json (the same file and JSON as the iPhone).
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import java.io.File
import java.util.UUID

@Serializable
data class TextPreset(
    @Serializable(with = UUIDSerializer::class) val id: UUID = UUID.randomUUID(),
    val name: String,
    val style: CaptionStyle,
) {
    companion object {
        /** The look without the placement, so two texts in different places can match. */
        fun look(s: CaptionStyle): CaptionStyle = s.copy(x = 0.0, y = 0.0, rotation = 0.0, behindSubject = false)

        /** A text's style with the preset's look; it stays where it is. */
        fun applied(p: TextPreset, s: CaptionStyle): CaptionStyle =
            p.style.copy(x = s.x, y = s.y, rotation = s.rotation, behindSubject = s.behindSubject)
    }
}

object TextPresetStore {
    private fun file(): File = File(Paths.docs, "text-presets.json")

    fun load(f: File = file()): List<TextPreset> = runCatching {
        if (f.exists()) BomboJson.decodeFromString<List<TextPreset>>(f.readText()) else emptyList()
    }.getOrDefault(emptyList())

    fun save(list: List<TextPreset>, f: File = file()) {
        runCatching {
            val tmp = File(f.parentFile, f.name + ".tmp")
            tmp.writeText(BomboJson.encodeToString(list))
            tmp.renameTo(f)
        }
    }
}
