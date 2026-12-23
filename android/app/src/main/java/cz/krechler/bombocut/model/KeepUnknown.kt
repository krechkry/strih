// Data this version doesn't know (iOS 1.5.2 41, KeepUnknown.swift). A project can come from a newer BOMBOCUT, with fields
// this one has never heard of: on the project, a clip, a layer, a word, a style, anywhere. Every saved thing carries
// them with it (`extra`), so they survive opening, saving, splitting, copying and undo, and go back into the file next
// to the known fields. A new saved type needs `override val extra: Extra? = null`, `: Keeps` and a KeepingSerializer
// below (KeepUnknownTest finds the ones that don't).
package cz.krechler.bombocut.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.SerialKind
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.internal.GeneratedSerializer
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive

/** What one saved thing had in the file that this version doesn't know. Null: nothing. */
typealias Extra = JsonObject

/** A saved thing that carries what this version doesn't know. */
interface Keeps { val extra: Extra? }

/** What came up while a file was read (iOS ReadLog). */
class ReadLog private constructor(
    /** Off for a copy to edit here (`ProjectCoder.copyOf`): what can't be read stays out of it. */
    val keepsUnread: Boolean,
) {
    /** Things left out because this version can't read them (a clip, a layer, an effect, a transition look). */
    var missed = 0
        private set
    /** Lists read only in part (effects with one this version doesn't know). */
    internal var partly = 0

    fun miss() { missed += 1 }

    companion object {
        private val current = object : ThreadLocal<ReadLog>() { override fun initialValue() = ReadLog(true) }
        /** The one of the file being read on this thread. */
        val now: ReadLog get() = current.get()!!

        fun <T> reading(keepsUnread: Boolean, read: (ReadLog) -> T): T {
            val was = now
            val log = ReadLog(keepsUnread)
            current.set(log)
            try { return read(log) } finally { current.set(was) }
        }
    }
}

/**
 * Reads and writes a saved type with its `extra`: every key the type doesn't know goes in there, and back beside its
 * own keys. A field in `soft` whose value this version can't read (a new kind of animation) plays as its default, and
 * what the file said goes back into it until somebody changes that field here. An unreadable value anywhere else fails
 * the whole thing, like on the iPhone (the project is then only to look at, see ProjectSerializer).
 *
 * `plain`: how the type itself is read and written; `fields`: the generated serializer behind it when `plain` isn't one.
 */
abstract class KeepingSerializer<T : Keeps>(plain: () -> KSerializer<T>, private val soft: (String) -> Boolean = none,
                                            fields: (() -> KSerializer<*>)? = null) : KSerializer<T> {
    private val plain by lazy(plain)
    final override val descriptor: SerialDescriptor by lazy { this.plain.descriptor }
    private val names by lazy { List(descriptor.elementsCount) { descriptor.getElementName(it) } }
    private val known by lazy { names.toSet() - EXTRA }
    private val children by lazy { ((fields?.invoke() ?: this.plain) as GeneratedSerializer<*>).childSerializers() }
    /** The fields that are one of a few names: an unknown name would be read as the default without a word. */
    private val enums: Map<String, Set<String>> by lazy {
        names.indices.filter { names[it] != EXTRA && descriptor.getElementDescriptor(it).kind == SerialKind.ENUM }.associate { i ->
            val d = descriptor.getElementDescriptor(i)
            names[i] to List(d.elementsCount) { d.getElementName(it) }.toSet()
        }
    }

    /** Older files put right before they are read. */
    protected open fun before(o: JsonObject): JsonObject = o
    /** Changes something in what was written (`after`). */
    protected open val changes: Boolean get() = false
    protected open fun after(o: JsonObject): JsonObject = o
    /** Unknown fields inside a field whose type can't carry them itself (a layer's kind). */
    protected open fun inside(raw: JsonObject, v: T): JsonObject? = null

    final override fun deserialize(decoder: Decoder): T {
        val coder = decoder as JsonDecoder
        val json = coder.json
        val raw = coder.decodeJsonElement() as? JsonObject ?: throw SerializationException("${descriptor.serialName}: not an object")
        val more = if (raw.keys.all { it in known }) null else JsonObject(raw.filterKeys { it !in known })
        val own = before(if (more == null) raw else JsonObject(raw - more.keys))
        fun read(o: JsonObject, extra: JsonObject?): T = json.decodeFromJsonElement(plain, if (extra == null) o else JsonObject(o + (EXTRA to extra)))

        val log = ReadLog.now
        val partly = log.partly
        val odd = enums.any { (k, all) -> val v = own[k]; v is JsonPrimitive && v !is JsonNull && !(v.isString && v.content in all) }
        var why: Exception? = null
        if (!odd) {
            val v = try { read(own, more) } catch (e: IllegalArgumentException) { why = e; null }
            if (v != null && log.partly == partly) {
                val i = inside(raw, v) ?: return v
                return read(own, JsonObject((more ?: emptyMap()) + (INSIDE to i)))
            }
        }

        // something in it makes no sense here: which fields, and may they be left out?
        val unread = LinkedHashMap<String, JsonElement>()
        val out = HashSet<String>()
        for ((i, k) in names.withIndex()) {
            val v = own[k] ?: continue
            if (k == EXTRA || v is JsonNull) continue
            log.partly = partly
            val reads = try { json.decodeFromJsonElement(children[i], v); true } catch (e: IllegalArgumentException) { why = why ?: e; false }
            if (reads && log.partly == partly) continue
            if (!reads) {
                if (!soft(k) || !descriptor.isElementOptional(i)) throw why ?: SerializationException("${descriptor.serialName}.$k")
                out += k
            }
            raw[k]?.let { unread[k] = it }
        }
        if (unread.isEmpty() && out.isEmpty()) throw why ?: SerializationException(descriptor.serialName)
        val good = JsonObject(own - out)
        val v = read(good, more)
        log.partly = partly
        if (!log.keepsUnread) return v
        // remember what each was read as: the file's own value goes back as long as that is still there
        val now = after(json.encodeToJsonElement(plain, v) as JsonObject)
        val marks = JsonObject(unread.mapValues { (k, r) -> JsonObject(listOfNotNull(RAW to r, now[k]?.let { STAND to it }).toMap()) })
        val all = LinkedHashMap<String, JsonElement>(more ?: emptyMap())
        all[UNREAD] = marks
        inside(raw, v)?.let { all[INSIDE] = it }
        return read(good, JsonObject(all)).also { log.partly = partly }
    }

    final override fun serialize(encoder: Encoder, value: T) {
        val extra = value.extra
        if (extra == null && !changes) { encoder.encodeSerializableValue(plain, value); return }
        val coder = encoder as JsonEncoder
        val now = after(coder.json.encodeToJsonElement(plain, value) as JsonObject)
        coder.encodeJsonElement(if (extra == null) now else spread(now, extra))
    }

    companion object {
        /** The holder's name in every type (never in a file: a file's own "extra" is an unknown field like any other). */
        const val EXTRA = "extra"
        // in the holder beside the unknown fields; no file has such names
        private const val UNREAD = "\u0000unread"
        private const val INSIDE = "\u0000inside"
        private const val RAW = "raw"
        private const val STAND = "stand"

        val all: (String) -> Boolean = { true }
        val none: (String) -> Boolean = { false }
        fun only(vararg names: String): (String) -> Boolean { val s = names.toSet(); return { it in s } }
        fun but(vararg names: String): (String) -> Boolean { val s = names.toSet(); return { it !in s } }

        /** The unknown fields of `x` (what this version put in there to remember is left out). */
        fun keys(x: Extra?): Map<String, JsonElement> = x?.filterKeys { it != UNREAD && it != INSIDE } ?: emptyMap()
        /** The fields it knows, with a value it couldn't read. */
        fun unreadKeys(x: Extra?): Set<String> = (x?.get(UNREAD) as? JsonObject)?.keys ?: emptySet()

        private fun spread(now: JsonObject, extra: JsonObject): JsonObject {
            val out = LinkedHashMap<String, JsonElement>(now)
            out.remove(EXTRA)
            (extra[INSIDE] as? JsonObject)?.forEach { (k, m) -> out[k]?.let { out[k] = Within.added(it, m as JsonObject) } }
            out.putAll(keys(extra))
            (extra[UNREAD] as? JsonObject)?.forEach { (k, m) -> m as JsonObject; if (now[k] == m[STAND]) out[k] = m.getValue(RAW) }
            return JsonObject(out)
        }
    }
}

/** Unknown fields inside a value whose type can't hold them: beside the known case, and in its own values. */
internal object Within {
    private const val BESIDE = "beside"
    private const val UNDER = "under"

    fun found(raw: JsonObject, now: JsonObject): JsonObject? {
        val beside = raw.filterKeys { it !in now }
        val under = now.mapNotNull { (k, v) ->
            val was = raw[k] as? JsonObject ?: return@mapNotNull null
            val more = was.filterKeys { it !in (v as? JsonObject ?: return@mapNotNull null) }
            if (more.isEmpty()) null else k to JsonObject(more)
        }.toMap()
        return if (beside.isEmpty() && under.isEmpty()) null else JsonObject(mapOf(BESIDE to JsonObject(beside), UNDER to JsonObject(under)))
    }

    /** Back into it; what was in the values only while it is still that case. */
    fun added(now: JsonElement, m: JsonObject): JsonElement {
        val out = LinkedHashMap<String, JsonElement>(now as? JsonObject ?: return now)
        (m[UNDER] as? JsonObject)?.forEach { (k, more) -> (out[k] as? JsonObject)?.let { out[k] = JsonObject((more as JsonObject) + it) } }
        (m[BESIDE] as? JsonObject)?.forEach { (k, v) -> if (k !in out) out[k] = v }
        return JsonObject(out)
    }
}

/** A list read item by item: one this version can't read is left out and noted (the project is then only to look at),
 *  the others still open (iOS ProjectCoder.items). */
open class ItemsSerializer<T>(item: () -> KSerializer<T>) : KSerializer<List<T>> {
    private val item by lazy(item)
    private val list by lazy { kotlinx.serialization.builtins.ListSerializer(this.item) }
    override val descriptor: SerialDescriptor by lazy { SerialDescriptor("cz.krechler.bombocut.Items", list.descriptor) }
    override fun deserialize(decoder: Decoder): List<T> {
        val coder = decoder as JsonDecoder
        val all = coder.decodeJsonElement() as? JsonArray ?: run { ReadLog.now.miss(); return emptyList() }
        return all.mapNotNull { e ->
            try { coder.json.decodeFromJsonElement(item, e) } catch (x: IllegalArgumentException) { ReadLog.now.miss(); null }
        }
    }
    override fun serialize(encoder: Encoder, value: List<T>) = encoder.encodeSerializableValue(list, value)
}

object ClipsSerializer : ItemsSerializer<Clip>({ ClipSerializer })
object TracksSerializer : ItemsSerializer<Captions>({ CaptionsKeep })
object OverlaysSerializer : ItemsSerializer<Overlay>({ OverlaySerializer })
object AudioListSerializer : ItemsSerializer<AudioItem>({ AudioItemSerializer })
object StackListSerializer : ItemsSerializer<ClipStack>({ StackSerializer })

// MARK: The types (what is soft is what the iPhone reads softly)

object ClipTransformKeep : KeepingSerializer<ClipTransform>({ ClipTransform.generatedSerializer() }, all)
object SpeedPointKeep : KeepingSerializer<SpeedPoint>({ SpeedPoint.generatedSerializer() })
object CanvasKeep : KeepingSerializer<Canvas>({ Canvas.generatedSerializer() })
object ReverseOriginKeep : KeepingSerializer<ReverseOrigin>({ ReverseOrigin.generatedSerializer() })
object RGBAKeep : KeepingSerializer<RGBA>({ RGBA.generatedSerializer() })
object LookKeep : KeepingSerializer<Look>({ Look.generatedSerializer() })
object KeyframeKeep : KeepingSerializer<Keyframe>({ Keyframe.generatedSerializer() })
object FramingKeep : KeepingSerializer<AutoZoom.Framing>({ AutoZoom.Framing.generatedSerializer() })
object CropEllipseKeep : KeepingSerializer<CropEllipse>({ CropEllipse.generatedSerializer() })
object CropPointKeep : KeepingSerializer<CropPoint>({ CropPoint.generatedSerializer() })
object LookFilterKeep : KeepingSerializer<LookFilter>({ LookFilter.generatedSerializer() }, all)
object MyFilterKeep : KeepingSerializer<MyFilter>({ MyFilter.generatedSerializer() })
object FilterFXKeep : KeepingSerializer<FilterFX>({ FilterFX.generatedSerializer() })
object ChromaKeyKeep : KeepingSerializer<ChromaKey>({ ChromaKey.generatedSerializer() }, all)
object SpinTriggerKeep : KeepingSerializer<SpinTrigger>({ SpinTrigger.generatedSerializer() })
object AutotuneFXKeep : KeepingSerializer<AutotuneFX>({ AutotuneFX.generatedSerializer() })
object MusicKeyKeep : KeepingSerializer<MusicKey>({ MusicKey.generatedSerializer() })
object PathSampleKeep : KeepingSerializer<PathSample>({ PathSample.generatedSerializer() })
object StabilizationKeep : KeepingSerializer<Stabilization>({ Stabilization.generatedSerializer() }, only("mode"))
object TrackSampleKeep : KeepingSerializer<TrackSample>({ TrackSample.generatedSerializer() })
object TrackingKeep : KeepingSerializer<Tracking>({ Tracking.generatedSerializer() })
object MaskStrokeKeep : KeepingSerializer<MaskStroke>({ MaskStroke.generatedSerializer() })
object PickSampleKeep : KeepingSerializer<PickSample>({ PickSample.generatedSerializer() })
object MaskPicksKeep : KeepingSerializer<MaskPicks>({ MaskPicks.generatedSerializer() })
object AnimPairKeep : KeepingSerializer<AnimPair>({ AnimPair.generatedSerializer() }, all)
object FlashCutKeep : KeepingSerializer<FlashCut>({ FlashCut.generatedSerializer() }, all)
object ShakeCutKeep : KeepingSerializer<ShakeCut>({ ShakeCut.generatedSerializer() }, all)
object LeakCutKeep : KeepingSerializer<LeakCut>({ LeakCut.generatedSerializer() }, all)
object GlitchCutKeep : KeepingSerializer<GlitchCut>({ GlitchCut.generatedSerializer() }, all)
object InvertCutKeep : KeepingSerializer<InvertCut>({ InvertCut.generatedSerializer() }, all)
object CameraShakeFXKeep : KeepingSerializer<CameraShakeFX>({ CameraShakeFX.generatedSerializer() }, all)
object VHSFXKeep : KeepingSerializer<VHSFX>({ VHSFX.generatedSerializer() }, all)
object DropShadowFXKeep : KeepingSerializer<DropShadowFX>({ DropShadowFX.generatedSerializer() }, all)
object ContactShadowFXKeep : KeepingSerializer<ContactShadowFX>({ ContactShadowFX.generatedSerializer() }, all)
object StopMotionFXKeep : KeepingSerializer<StopMotionFX>({ StopMotionFX.generatedSerializer() }, all)
object SlowShutterFXKeep : KeepingSerializer<SlowShutterFX>({ SlowShutterFX.generatedSerializer() }, all)
object DadcamFXKeep : KeepingSerializer<DadcamFX>({ DadcamFX.generatedSerializer() }, all)
object LowQualityFXKeep : KeepingSerializer<LowQualityFX>({ LowQualityFX.generatedSerializer() }, all)
object LensBlurFXKeep : KeepingSerializer<LensBlurFX>({ LensBlurFX.generatedSerializer() }, all)
object HeliosFXKeep : KeepingSerializer<HeliosFX>({ HeliosFX.generatedSerializer() }, all)
object GaussianBlurFXKeep : KeepingSerializer<GaussianBlurFX>({ GaussianBlurFX.generatedSerializer() }, all)
object InvertColorFXKeep : KeepingSerializer<InvertColorFX>({ InvertColorFX.generatedSerializer() }, all)
object WiggleFXKeep : KeepingSerializer<WiggleFX>({ WiggleFX.generatedSerializer() }, all)
object CensorFXKeep : KeepingSerializer<CensorFX>({ CensorFX.generatedSerializer() }, all)
object CensorBoxKeep : KeepingSerializer<CensorBox>({ CensorBox.generatedSerializer() })
object CensorAreaTrackKeep : KeepingSerializer<CensorAreaTrack>({ CensorAreaTrack.generatedSerializer() })
object CensorFaceTrackKeep : KeepingSerializer<CensorFaceTrack>({ CensorFaceTrack.generatedSerializer() })
object CensorEyeTrackKeep : KeepingSerializer<CensorEyeTrack>({ CensorEyeTrack.generatedSerializer() })
object EyeSampleKeep : KeepingSerializer<EyeSample>({ EyeSample.generatedSerializer() })
object AdjustAreaKeep : KeepingSerializer<AdjustArea>({ AdjustArea.generatedSerializer() }, all)
object OverlayKeyKeep : KeepingSerializer<OverlayKey>({ OverlayKey.generatedSerializer() })
object PinSampleKeep : KeepingSerializer<PinSample>({ PinSample.generatedSerializer() })
object OverlayPinKeep : KeepingSerializer<OverlayPin>({ OverlayPin.generatedSerializer() })
object CaptionWordKeep : KeepingSerializer<CaptionWord>({ CaptionWord.generatedSerializer() })
object CaptionCueKeep : KeepingSerializer<CaptionCue>({ CaptionCue.generatedSerializer() })
object CaptionsKeep : KeepingSerializer<Captions>({ Captions.generatedSerializer() })
object CaptionTemplateKeep : KeepingSerializer<CaptionTemplate>({ CaptionTemplate.generatedSerializer() })
object TextPresetKeep : KeepingSerializer<TextPreset>({ TextPreset.generatedSerializer() })
object SavedFXStackKeep : KeepingSerializer<SavedFXStack>({ SavedFXStack.generatedSerializer() }, only("effects"))
object AudioReverseKeep : KeepingSerializer<AudioReverse>({ AudioReverse.generatedSerializer() })
object AutoMixSettingsKeep : KeepingSerializer<AutoMixSettings>({ AutoMixSettings.generatedSerializer() })
object TimeSpanKeep : KeepingSerializer<TimeSpan>({ TimeSpan.generatedSerializer() })
object AutoMixDuckKeep : KeepingSerializer<AutoMixDuck>({ AutoMixDuck.generatedSerializer() })
object AutoMixSourceKeep : KeepingSerializer<AutoMixSource>({ AutoMixSource.generatedSerializer() })
object AutoMixStateKeep : KeepingSerializer<AutoMixState>({ AutoMixState.generatedSerializer() })
object ExportRangeKeep : KeepingSerializer<ExportRange>({ ExportRange.generatedSerializer() })
object PhotosRefKeep : KeepingSerializer<PhotosRef>({ PhotosRef.generatedSerializer() })
object CaptionStyleKeep : KeepingSerializer<CaptionStyle>({ CaptionStyle.generatedSerializer() },
    only("fontName", "fontWeight", "anim", "wordColors", "shadowColor", "boxRadius", "wordBox", "mixFontName", "mixFontWeight", "boxTight",
         "activeColors", "boxPadX", "boxPadY", "stacked", "wordBoxSlide", "vhs", "rules"))

object AudioItemSerializer : KeepingSerializer<AudioItem>({ AudioItem.generatedSerializer() })
object StackSerializer : KeepingSerializer<ClipStack>({ ClipStack.generatedSerializer() }, but("id", "clipIDs", "open", "transform", "opacity", "volume"))

object OverlaySerializer : KeepingSerializer<Overlay>({ Overlay.generatedSerializer() },
    but("id", "kind", "start", "duration", "transform", "opacity", "blend", "style", "aspect", "behindSubject", "keys", "volume", "track", "speed")) {
    override fun inside(raw: JsonObject, v: Overlay): JsonObject? {
        val now = BomboJson.encodeToJsonElement(OverlayKindSerializer, v.kind) as? JsonObject ?: return null
        return Within.found(raw["kind"] as? JsonObject ?: return null, now)?.let { JsonObject(mapOf("kind" to it)) }
    }
}
