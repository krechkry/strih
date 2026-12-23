// Your own presets (caption looks, texts, filters, effect stacks) are lists kept as JSON. They are read one by one (iOS
// SyncedLists): one this version can't read, saved by a newer BOMBOCUT, isn't shown, but it stays in the file in its
// place and never takes the others along.
package cz.krechler.bombocut.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import java.io.File

class PresetList<T : Any>(private val item: KSerializer<T>, private val id: (T) -> String,
                          /** Puts one right after reading; null: nothing in it this version can use. */
                          private val fix: (T) -> T? = { it }) {
    private fun items(text: String?): List<JsonElement>? = text?.let { runCatching { BomboJson.parseToJsonElement(it) }.getOrNull() as? JsonArray }
    private fun read(e: JsonElement): T? = runCatching { BomboJson.decodeFromJsonElement(item, e) }.getOrNull()?.let(fix)
    private fun rawID(e: JsonElement): String? = ((e as? JsonObject)?.get("id") as? JsonPrimitive)?.content

    fun read(text: String?): List<T> = items(text)?.mapNotNull(::read) ?: emptyList()

    /** Something is saved, but not even as a list: it is put aside, not written over. */
    fun isBroken(text: String?): Boolean = !text.isNullOrBlank() && items(text) == null

    /** `list` as text, with what `old` has and this version can't read: each stays behind the one it was behind. */
    fun write(list: List<T>, old: String?): String {
        val out = list.map { id(it).lowercase() to BomboJson.encodeToJsonElement(item, it) }.toMutableList()
        val mine = out.map { it.first }.toSet()
        var before: String? = null
        for (e in items(old) ?: emptyList()) {
            val key = read(e)?.let(id)?.lowercase()
            if (key != null) { if (key in mine) before = key; continue }
            val raw = rawID(e)?.lowercase()
            if (raw != null && raw in mine) continue
            val name = raw ?: e.toString()
            out.add(out.indexOfFirst { it.first == before } + 1, name to e)
            before = name
        }
        return BomboJson.encodeToString(JsonArray.serializer(), JsonArray(out.map { it.second }))
    }

    fun load(file: File): List<T> = read(runCatching { file.readText() }.getOrNull())

    /** Written beside and put in place, so a stop halfway can't lose the old ones. */
    fun save(list: List<T>, file: File) {
        runCatching {
            val old = if (file.exists()) file.readText() else null
            val text = write(list, old)
            if (isBroken(old)) file.copyTo(File(file.parentFile, "unreadable-${System.currentTimeMillis()}-${file.name}"))
            val part = File(file.path + ".part")
            part.writeText(text)
            if (!part.renameTo(file)) { file.writeText(text); part.delete() }
        }
    }
}
