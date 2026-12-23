// Ported from Bombocut/Model/ProjectFormat.swift (iOS 1.5.2 41): which projects this version can edit. Every project file
// says two things: `format`, a number that only goes up when older versions could no longer read the file right, and
// `needs`, the names of what the phone has to know to show and edit this very project ("fx.wiggle2"). Both follow the
// content: a project that uses nothing new stays at format 1 with no needs, so older versions keep opening it.
//
// Adding something older versions can't show or would damage (a new effect, a new kind of layer, a changed meaning of a
// field): give it a name in `supported` and return that name from `needed` when a project uses it, the same name as on
// the iPhone. Fields older versions can ignore need nothing, they are carried along (KeepUnknown).
//
// A project this version can't edit is `sealed`: it opens to look at only, or as a copy to edit, and saving it writes
// back exactly what was in the file.
package cz.krechler.bombocut.model

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.doubleOrNull
import java.util.UUID

object ProjectFormat {
    const val current = 1
    /** Everything a project can ask for that this version knows. */
    val supported: Set<String> = emptySet()

    fun fits(format: Int, needs: List<String>): Boolean = format <= current && supported.containsAll(needs)

    /** What this project's content asks for. */
    fun needed(@Suppress("UNUSED_PARAMETER") p: Project): Pair<Int, List<String>> = 1 to emptyList()

    /** The number in a file: 1 when it says none, higher than ours when it makes no sense here. */
    internal fun format(o: JsonObject): Int {
        if ("format" !in o) return 1
        val v = (o["format"] as? JsonPrimitive)?.takeIf { !it.isString }?.doubleOrNull
        return if (v != null && v % 1.0 == 0.0 && v in -1e9..1e9) v.toInt() else current + 1
    }

    internal fun needs(o: JsonObject): List<String> {
        if ("needs" !in o) return emptyList()
        val all = (o["needs"] as? JsonArray)?.map { (it as? JsonPrimitive)?.takeIf { p -> p.isString }?.content }
        return if (all == null || null in all) listOf("?") else all.filterNotNull()
    }
}

/** What a project this version can't edit was in its file. */
data class Sealed(val raw: JsonObject, val format: Int, val needs: List<String>)

/** Made with something this version doesn't know: only to look at. */
val Project.isSealed: Boolean get() = sealed != null

/** Reads and writes project files, keeping what this version doesn't know (iOS ProjectCoder). */
object ProjectCoder {
    fun decode(text: String): Project = BomboJson.decodeFromString(Project.serializer(), text)

    /** The project as its file has it: with the format's number, also when that is 1. */
    fun tree(p: Project): JsonObject {
        val o = BomboJson.encodeToJsonElement(Project.serializer(), p) as JsonObject
        if (p.isSealed) return o
        val (format, needs) = ProjectFormat.needed(p)
        return JsonObject(mapOf("format" to JsonPrimitive(format), "needs" to JsonArray(needs.map(::JsonPrimitive))) + o)
    }

    fun encode(p: Project): String = BomboJson.encodeToString(JsonElement.serializer(), tree(p))
}

/** A copy this version can edit, with everything it knows. Unknown fields go along, what it can't read stays out. */
fun Project.editableCopy(name: String): Project? {
    val raw = sealed?.raw ?: ProjectCoder.tree(this)
    val p = runCatching { ReadLog.reading(keepsUnread = false) { BomboJson.decodeFromJsonElement(Project.serializer(), raw) } }.getOrNull() ?: return null
    val now = AppleDate.now()
    return p.copy(id = UUID.randomUUID(), name = name, created = now, modified = now)
}
