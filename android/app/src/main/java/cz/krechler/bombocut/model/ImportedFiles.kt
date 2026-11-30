// Ported from ImportedFiles in Bombocut/Import/LegacyImport.swift (iOS 1.3.2: "Files import remembers what came in:
// no camera clip imported twice"). What each picked file became in Media/, so the same file is never copied (or a
// photo turned into a clip) twice, and an import can say which picked files are already in BOMBOCUT. A file is known
// by its name, size and change date: camera cards reuse names like 00001.MTS, so the name alone isn't enough.
// Android: the pickers hand content URIs; their name, size and (Files only) change date come from the provider.
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer

object ImportedFiles {
    @Serializable
    data class Entry(val media: String, val date: Double)

    private const val key = "importedFiles"
    /** The newest 3000 are plenty. */
    const val keep = 3000
    private val lock = Any()
    private val ser = MapSerializer(String.serializer(), Entry.serializer())

    /** `name|size|seconds` (null when the size is unknown: such a file can't be told apart from another). */
    fun fingerprint(name: String?, size: Long?, modifiedMs: Long?): String? {
        if (name.isNullOrEmpty() || size == null || size <= 0) return null
        return name.lowercase() + "|" + size + "|" + ((modifiedMs ?: 0L) / 1000)
    }

    private fun load(store: SettingsStore): Map<String, Entry> =
        store.string(key)?.let { runCatching { BomboJson.decodeFromString(ser, it) }.getOrNull() } ?: emptyMap()

    /** The Media/ file made from this file before, if it's still there (`exists` asks, Media/ in the app). */
    fun existing(fingerprint: String, store: SettingsStore = Defaults.store,
                 exists: (String) -> Boolean = { Paths.mediaFile(it).exists() }): String? = synchronized(lock) {
        load(store)[fingerprint]?.media?.takeIf(exists)
    }

    fun remember(fingerprint: String, media: String, store: SettingsStore = Defaults.store, now: Double = AppleDate.now()) =
        synchronized(lock) {
            val all = load(store).toMutableMap()
            all[fingerprint] = Entry(media, now)
            if (all.size > keep) all.entries.sortedBy { it.value.date }.take(all.size - keep).forEach { all.remove(it.key) }
            store.set(key, BomboJson.encodeToString(ser, all))
        }

    /** A Media/ file made from an import: other projects may use it, so a cancelled import never deletes it. */
    fun isKnown(media: String, store: SettingsStore = Defaults.store): Boolean = synchronized(lock) {
        load(store).values.any { it.media == media }
    }
}
