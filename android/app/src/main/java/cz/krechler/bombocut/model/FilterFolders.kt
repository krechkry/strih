// Ported from Bombocut/Model/FilterFolders.swift (iOS 1.3.2): where filters sit in the Filters panel's top row.
package cz.krechler.bombocut.model

import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.builtins.MapSerializer
import kotlinx.serialization.builtins.serializer

/**
 * Mine (your saved looks and imported LUTs), Apple Log, and categories you make yourself. A filter is in one of them
 * at most (All shows everything, Liked is separate). Stored as JSON text under the iOS UserDefaults keys.
 */
object FilterFolders {
    /** [filter id: folder key] for filters moved away from where they start ("" = no category). */
    const val mapKey = "filterFolders"
    /** Your own categories, in order (their names). */
    const val namesKey = "filterCategories"

    const val mine = "mine"
    const val log = "log"
    const val liked = "liked"
    const val all = "all"
    private const val prefix = "f:"

    fun key(name: String): String = prefix + name
    fun name(key: String): String? = if (key.startsWith(prefix)) key.removePrefix(prefix) else null

    private val mapSer = MapSerializer(String.serializer(), String.serializer())
    private val namesSer = ListSerializer(String.serializer())

    fun decodeMap(raw: String): Map<String, String> = runCatching { BomboJson.decodeFromString(mapSer, raw) }.getOrDefault(emptyMap())
    fun encode(map: Map<String, String>): String = BomboJson.encodeToString(mapSer, map)
    fun decodeNames(raw: String): List<String> = runCatching { BomboJson.decodeFromString(namesSer, raw) }.getOrDefault(emptyList())
    fun encode(names: List<String>): String = BomboJson.encodeToString(namesSer, names)

    /** Where a filter starts: your looks and LUTs in Mine, the Apple Log looks in Apple Log, the rest nowhere. */
    fun natural(id: String, logIDs: Set<String>): String? {
        if (id.startsWith("my:") || id.startsWith("lut:")) return mine
        return if (id in logIDs) log else null
    }

    /** The category a filter is in now (null: none, it shows in All only). */
    fun folder(id: String, map: Map<String, String>, logIDs: Set<String>): String? {
        map[id]?.let { return it.ifEmpty { null } }
        return natural(id, logIDs)
    }

    /** The map with the filter moved to `key` (null: out of every category). Back where it started: no entry. */
    fun moving(id: String, key: String?, map: Map<String, String>, logIDs: Set<String>): Map<String, String> {
        val m = map.toMutableMap()
        if (key == natural(id, logIDs)) m.remove(id) else m[id] = key ?: ""
        return m
    }

    /** A clean name for a new category, or null when it is empty or already there. */
    fun cleanName(raw: String, existing: List<String>): String? {
        val n = raw.trim()
        if (n.isEmpty() || existing.any { it.equals(n, ignoreCase = true) }) return null
        return n.take(24)
    }
}
