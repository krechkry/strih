// Ported from Bombocut/Editor/TextPresets.swift (iOS 1.4): a saved look for text layers (everything in Text, Font
// and Style); where the text sits stays its own. Shared by all projects, in the same file as on the iPhone.
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.Serializable
import java.util.UUID
import androidx.compose.runtime.getValue
import androidx.compose.runtime.setValue

@KeepGeneratedSerializer @Serializable(with = TextPresetKeep::class)
data class TextPreset(
    @Serializable(with = UUIDSerializer::class) val id: UUID = UUID.randomUUID(),
    val name: String,
    val style: CaptionStyle,
    override val extra: Extra? = null,
) : Keeps {
    companion object {
        /** The look without the placement, so two texts in different places can match. */
        fun look(s: CaptionStyle): CaptionStyle = s.copy(x = 0.0, y = 0.0, rotation = 0.0, behindSubject = false)

        /** `onto` with the preset's look; it stays where it is (place, turn, behind subject). */
        fun applied(p: TextPreset, onto: CaptionStyle): CaptionStyle =
            p.style.copy(x = onto.x, y = onto.y, rotation = onto.rotation, behindSubject = onto.behindSubject)
    }
}

/** Your text presets (iOS TextPresetStore, text-presets.json). */
object TextPresetStore {
    const val FILE_NAME = "text-presets.json"
    private val file: java.io.File get() = java.io.File(Paths.docs, FILE_NAME)
    /** Goes up on every change (the Text panel reads it). */
    var version by androidx.compose.runtime.mutableIntStateOf(0)

    fun load(): List<TextPreset> = runCatching {
        BomboJson.decodeFromString(kotlinx.serialization.builtins.ListSerializer(TextPreset.serializer()), file.readText())
    }.getOrDefault(emptyList())

    fun save(list: List<TextPreset>) {
        runCatching { file.writeText(BomboJson.encodeToString(kotlinx.serialization.builtins.ListSerializer(TextPreset.serializer()), list)) }
        version++
    }
}
