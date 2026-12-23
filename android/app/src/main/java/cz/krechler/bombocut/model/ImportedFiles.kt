// Port of ImportedFiles in Bombocut/Import/LegacyImport.swift: which file each copy in Media/ was made from, so a file
// picked again uses the copy that is here (nothing copied twice). Recognised by name, size and date.
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer
import java.io.File

object ImportedFiles {
    @Serializable
    data class Entry(val media: String, val date: Double)

    private const val key = "importedFiles"
    /** The newest ones are plenty. */
    const val most = 3000
    private val codec = MapSerializer(String.serializer(), Entry.serializer())

    /** `modified` in ms, 0 when the app the file comes from doesn't say. */
    fun fingerprint(name: String, size: Long, modified: Long): String? = if (size > 0) "${name.lowercase()}|$size|${modified / 1000}" else null

    private fun load(): Map<String, Entry> = Defaults.store.string(key)?.let { runCatching { BomboJson.decodeFromString(codec, it) }.getOrNull() } ?: emptyMap()
    private fun store(all: Map<String, Entry>) = Defaults.store.set(key, BomboJson.encodeToString(codec, all))

    /** The copy made from this file before, if it's still there. */
    @Synchronized fun existing(fingerprint: String): File? =
        load()[fingerprint]?.let { Paths.mediaFile(it.media) }?.takeIf { it.exists() && it.length() > 0 }

    @Synchronized fun remember(fingerprint: String, media: File) {
        var all = load() + (fingerprint to Entry(media.name, AppleDate.now()))
        if (all.size > most) all = all.entries.sortedByDescending { it.value.date }.take(most).associate { it.key to it.value }
        store(all)
    }

    /** A cancelled import removed its copies. */
    @Synchronized fun forget(media: Set<String>) { if (media.isNotEmpty()) store(load().filterValues { it.media !in media }) }
}
