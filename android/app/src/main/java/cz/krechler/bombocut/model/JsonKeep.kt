// Android reads projects with ignoreUnknownKeys: whatever iOS stores that Android has no field for yet (a mask, a
// crop, an effect, a newer option) would be lost the first time Android saves the project. JsonKeep puts those
// values back from the file as it was on disk. Only keys the Android model does not know are kept: a value Android
// knows and left out on purpose (an optional set back to nothing) stays out. Lists of things with an "id" are
// matched by id, other lists of the same length by position.
package cz.krechler.bombocut.model

import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.StructureKind
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

object JsonKeep {
    /** `fresh` (what Android writes now) with the unknown keys of `old` (the file before) put back. */
    fun merge(fresh: JsonElement, old: JsonElement, d: SerialDescriptor): JsonElement {
        val kind = d.kind
        if (fresh is JsonObject && old is JsonObject && kind == StructureKind.CLASS) {
            val out = LinkedHashMap<String, JsonElement>(fresh)
            for ((k, v) in fresh) {
                val i = d.getElementIndex(k)
                val o = old[k]
                if (i >= 0 && o != null) out[k] = merge(v, o, d.getElementDescriptor(i))
            }
            for ((k, v) in old) if (k !in fresh && d.getElementIndex(k) < 0) out[k] = v
            return JsonObject(out)
        }
        if (fresh is JsonArray && old is JsonArray && kind == StructureKind.LIST) {
            val ed = d.getElementDescriptor(0)
            val byId = old.mapNotNull { e -> ((e as? JsonObject)?.get("id") as? JsonPrimitive)?.content?.let { it to e } }.toMap()
            return JsonArray(fresh.mapIndexed { i, e ->
                val id = ((e as? JsonObject)?.get("id") as? JsonPrimitive)?.content
                val match = if (id != null) byId[id] else if (old.size == fresh.size) old[i] else null
                if (match != null) merge(e, match, ed) else e
            })
        }
        return fresh
    }
}
