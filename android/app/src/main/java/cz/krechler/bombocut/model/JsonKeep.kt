// Android reads projects with ignoreUnknownKeys: whatever iOS stores that Android has no field for yet (a mask, a
// crop, an effect, a newer option) would be lost the first time Android saves the project. JsonKeep puts those
// values back from the file as it was on disk. Only keys the Android model does not know are kept: a value Android
// knows and left out on purpose (an optional set back to nothing) stays out. Lists of things with an "id" are
// matched by id, effects by their kind, other lists of the same length by position. Clips, layers, sounds and Stacks
// carry their own unknown keys with them (JsonExtra), so a copy or the second half of a cut keeps them too.
package cz.krechler.bombocut.model

import kotlinx.serialization.ExperimentalSerializationApi
import kotlinx.serialization.KSerializer
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.StructureKind
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.JsonTransformingSerializer

object JsonKeep {
    /** `fresh` (what Android writes now) with the unknown keys of `old` (the file before) put back. */
    fun merge(fresh: JsonElement, old: JsonElement, d: SerialDescriptor): JsonElement {
        val kind = d.kind
        if (fresh is JsonObject && old is JsonObject && kind == StructureKind.CLASS) {
            val out = LinkedHashMap<String, JsonElement>(fresh)
            for ((k, v) in fresh) {
                val i = d.getElementIndex(k)
                // the effects move between `fx` and `moreFX` when their order changes: found by their kind in both
                val o = if (k == "fx" && old["fx"].text("kind") != v.text("kind")) effect(old, v.text("kind")) else old[k]
                if (i >= 0 && k == "moreFX" && v is JsonArray) {
                    val ed = d.getElementDescriptor(i).getElementDescriptor(0)
                    out[k] = JsonArray(v.map { e -> effect(old, e.text("kind"))?.let { merge(e, it, ed) } ?: e })
                } else if (i >= 0 && o != null) out[k] = merge(v, o, d.getElementDescriptor(i))
            }
            for ((k, v) in old) if (k !in fresh && d.getElementIndex(k) < 0) out[k] = v
            return JsonObject(out)
        }
        if (fresh is JsonArray && old is JsonArray && kind == StructureKind.LIST) {
            val ed = d.getElementDescriptor(0)
            val byId = old.mapNotNull { e -> e.text("id")?.let { it to e } }.toMap()
            return JsonArray(fresh.mapIndexed { i, e ->
                val id = e.text("id")
                val match = if (id != null) byId[id] else if (old.size == fresh.size) old[i] else null
                if (match != null) merge(e, match, ed) else e
            })
        }
        return fresh
    }

    /** The effect of this kind on a clip, layer or Stack as it was saved. */
    private fun effect(o: JsonObject, kind: String?): JsonElement? =
        if (kind == null) null else (listOfNotNull(o["fx"]) + ((o["moreFX"] as? JsonArray) ?: emptyList())).firstOrNull { it.text("kind") == kind }

    private fun JsonElement?.text(k: String): String? = ((this as? JsonObject)?.get(k) as? JsonPrimitive)?.content
}

/** The keys of a clip, layer, sound or Stack this Android does not know, held in its `extra` and written back beside the rest. */
object JsonExtra {
    fun collect(e: JsonObject, d: SerialDescriptor): JsonObject {
        val more = e.filterKeys { d.getElementIndex(it) < 0 }
        return if (more.isEmpty()) e else JsonObject((e - more.keys) + ("extra" to JsonObject(more)))
    }
    fun spread(e: JsonElement): JsonElement {
        val o = e as? JsonObject ?: return e
        val more = o["extra"] ?: return e
        return JsonObject((if (more is JsonObject) more else emptyMap()) + (o - "extra"))
    }
}

/** Keeps unknown keys on the thing itself (JsonExtra). */
abstract class KeepingSerializer<T : Any>(gen: KSerializer<T>) : JsonTransformingSerializer<T>(gen) {
    override fun transformDeserialize(element: JsonElement): JsonElement =
        if (element is JsonObject) JsonExtra.collect(element, descriptor) else element
    override fun transformSerialize(element: JsonElement): JsonElement = JsonExtra.spread(element)
}

@OptIn(ExperimentalSerializationApi::class) object OverlaySerializer : KeepingSerializer<Overlay>(Overlay.generatedSerializer())
@OptIn(ExperimentalSerializationApi::class) object AudioItemSerializer : KeepingSerializer<AudioItem>(AudioItem.generatedSerializer())
@OptIn(ExperimentalSerializationApi::class) object StackSerializer : KeepingSerializer<ClipStack>(ClipStack.generatedSerializer())

/** A value this Android can't read (a newer app's option in it) is left out, the project still opens (iOS `try?`). */
abstract class LenientSerializer<T : Any>(private val inner: KSerializer<T>) : KSerializer<T?> {
    @OptIn(ExperimentalSerializationApi::class)
    override val descriptor: SerialDescriptor = SerialDescriptor("Lenient" + inner.descriptor.serialName, inner.descriptor)
    override fun deserialize(decoder: Decoder): T? {
        val json = decoder as JsonDecoder
        val e = json.decodeJsonElement()
        return if (e is JsonNull) null else runCatching { json.json.decodeFromJsonElement(inner, e) }.getOrNull()
    }
    @OptIn(ExperimentalSerializationApi::class)
    override fun serialize(encoder: Encoder, value: T?) {
        if (value != null) encoder.encodeSerializableValue(inner, value) else encoder.encodeNull()
    }
}

object SpinSerializer : LenientSerializer<SpinTrigger>(SpinTrigger.serializer())
object AreaSerializer : LenientSerializer<AdjustArea>(AdjustArea.serializer())
object AutoMixSerializer : LenientSerializer<AutoMixState>(AutoMixState.serializer())
object TempoSerializer : LenientSerializer<ProjectTempo>(ProjectTempo.serializer())
object ExportRangeSerializer : LenientSerializer<ExportRange>(ExportRange.serializer())
object CloudPhotosSerializer : LenientSerializer<List<PhotosRef>>(kotlinx.serialization.builtins.ListSerializer(PhotosRef.serializer()))
object AudioListSerializer : LenientSerializer<List<AudioItem>>(kotlinx.serialization.builtins.ListSerializer(AudioItem.serializer()))
object StackListSerializer : LenientSerializer<List<ClipStack>>(kotlinx.serialization.builtins.ListSerializer(ClipStack.serializer()))
