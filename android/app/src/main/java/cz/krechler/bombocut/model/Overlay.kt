// Ported from Bombocut/Model/Overlay.swift (iOS ad3827a).
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.double
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import java.util.UUID
import kotlin.math.abs

/** How an overlay mixes with what is under it. */
@Serializable
enum class BlendMode {
    normal, screen, multiply, overlay, softLight, add, lighten, darken, difference;
    val title: String
        get() = when (this) {
            normal -> "Normal"; screen -> "Screen"; multiply -> "Multiply"; overlay -> "Overlay"; softLight -> "Soft light"
            add -> "Add"; lighten -> "Lighten"; darken -> "Darken"; difference -> "Difference"
        }
}

/** A keyframe of an overlay, `t` seconds after the overlay starts. */
@Serializable
data class OverlayKey(
    @Serializable(with = UUIDSerializer::class) val id: UUID = UUID.randomUUID(),
    val t: Double,
    val transform: ClipTransform,
    val opacity: Double,
    val ease: Ease = Ease.smooth,
    val easeDir: EaseDir? = null,
    /** The crop at this keyframe (pictures and videos). null: the layer's fixed crop (keyframes from before 1.4.1). */
    val crop: CropRect? = null,
)

/** What an overlay shows. Stored the way Swift stores an enum with values: `{"text": {"_0": "Hi"}}`. */
@Serializable(with = OverlayKindSerializer::class)
sealed class OverlayKind {
    data class Text(val text: String) : OverlayKind()
    data class Image(val file: String) : OverlayKind()
    data class Video(val file: String, val sourceDuration: Double, val inPoint: Double) : OverlayKind()
    /** Shows nothing itself: its Adjust and filter change everything drawn under it. */
    data object Adjustment : OverlayKind()
    /** A kind from a newer iPhone app (a Bombo sticker, iOS 1.5): kept as it was saved and written back, not drawn. */
    data class Unknown(val raw: JsonObject) : OverlayKind()

    val isVideo: Boolean get() = this is Video
    val isAdjustment: Boolean get() = this is Adjustment
    val mediaFile: String? get() = when (this) { is Image -> file; is Video -> file; else -> null }
}

object OverlayKindSerializer : KSerializer<OverlayKind> {
    override val descriptor: SerialDescriptor = JsonElement.serializer().descriptor

    override fun deserialize(decoder: Decoder): OverlayKind {
        val o = (decoder as JsonDecoder).decodeJsonElement().jsonObject
        o["text"]?.let { return OverlayKind.Text(it.jsonObject["_0"]!!.jsonPrimitive.content) }
        o["image"]?.let { return OverlayKind.Image(it.jsonObject["file"]!!.jsonPrimitive.content) }
        o["video"]?.let {
            val v = it.jsonObject
            return OverlayKind.Video(v["file"]!!.jsonPrimitive.content, v["sourceDuration"]!!.jsonPrimitive.double,
                                     v["inPoint"]!!.jsonPrimitive.double)
        }
        if (o.containsKey("adjustment")) return OverlayKind.Adjustment
        // a newer kind (a sticker): the project still opens, the layer stays as it is
        return OverlayKind.Unknown(o)
    }

    override fun serialize(encoder: Encoder, value: OverlayKind) {
        val e = when (value) {
            is OverlayKind.Text -> JsonObject(mapOf("text" to JsonObject(mapOf("_0" to JsonPrimitive(value.text)))))
            is OverlayKind.Image -> JsonObject(mapOf("image" to JsonObject(mapOf("file" to JsonPrimitive(value.file)))))
            is OverlayKind.Video -> JsonObject(mapOf("video" to JsonObject(mapOf(
                "file" to JsonPrimitive(value.file), "sourceDuration" to JsonPrimitive(value.sourceDuration),
                "inPoint" to JsonPrimitive(value.inPoint)))))
            OverlayKind.Adjustment -> JsonObject(mapOf("adjustment" to JsonObject(emptyMap())))
            is OverlayKind.Unknown -> value.raw
        }
        (encoder as JsonEncoder).encodeJsonElement(e)
    }
}

/** A layer above the clips: text, a picture, a video or an adjustment layer. */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
@kotlinx.serialization.KeepGeneratedSerializer
@Serializable(with = OverlaySerializer::class)
data class Overlay(
    @Serializable(with = UUIDSerializer::class) val id: UUID = UUID.randomUUID(),
    val kind: OverlayKind,
    val start: Double = 0.0,
    val duration: Double = 3.0,
    val transform: ClipTransform = ClipTransform(),
    val opacity: Double = 1.0,
    val blend: BlendMode = BlendMode.normal,
    val style: CaptionStyle = defaultTextStyle,
    val aspect: Double? = null,
    val behindSubject: Boolean = false,
    val keys: List<OverlayKey> = emptyList(),
    val volume: Double = 1.0,
    val anim: AnimPair = AnimPair(),
    val track: Int? = null,
    val effects: Effects = Effects(),
    val speed: Double = 1.0,
    val mask: SubjectMask? = null,
    val stabilization: Stabilization? = null,
    val tracking: Tracking? = null,
    val crop: CropRect? = null,
    val filter: LookFilter? = null,
    val key: ChromaKey? = null,
    /** Spin-That-Shit trigger (seconds from its start). */
    @Serializable(with = SpinSerializer::class) val spinTrigger: SpinTrigger? = null,
    /** Pictures and videos: anamorphic de-squeeze (`aspect` already includes it). */
    val desqueeze: Double? = null,
    val autoZoom: AutoZoom? = null,
    val asset: String? = null,
    val speedCurve: List<SpeedPoint>? = null,
    val curveIn: Double? = null,
    val curveSpan: Double? = null,
    val pin: OverlayPin? = null,
    /** Disable: hidden and silent, kept in its row (iOS isOff). */
    val disabled: Boolean? = null,
    /** The layer's video effect (Effects panel, one at most, like on a clip; iOS 1.4.1). */
    @Serializable(with = LayerFXSerializer::class) val fx: ClipFX? = null,
    /** An animated GIF or dance (iOS 1.5 05, 06): seconds per loop, so it plays on the beat. */
    val loop: Double? = null,
    /** The rest of its effects, in order (iOS 1.5 13: effects stack). */
    @Serializable(with = MoreFXSerializer::class) val moreFX: List<ClipFX>? = null,
    /** Adjustment layers: the part of the picture they work on (iOS 1.5.2 28); null: the whole frame. */
    @Serializable(with = AreaSerializer::class) val area: AdjustArea? = null,
    /** What a newer iPhone app stored on it (JsonExtra): copies and halves keep it too. */
    val extra: kotlinx.serialization.json.JsonObject? = null,
) {
    val spinPlan: SpinPlan? get() = spinTrigger?.let { SpinPlan(it) }
    val isOff: Boolean get() = disabled == true
    /** Every effect on the layer, in order (one of each kind). */
    val fxs: List<ClipFX> get() = FXStack.joined(fx, moreFX)
    fun withFXs(all: List<ClipFX>): Overlay { val (a, b) = FXStack.split(all); return copy(fx = a, moreFX = b) }
    /** The effects as they play: the ones that fit this layer. */
    val shownFXs: List<ClipFX> get() = fxs.filter { it.kind.fits(this) }
    /** The effect as it plays: none when the kind doesn't fit this layer. */
    val shownFX: ClipFX? get() = shownFXs.firstOrNull()
    val end: Double get() = start + duration
    val isText: Boolean get() = kind is OverlayKind.Text
    val isAdjustment: Boolean get() = kind.isAdjustment
    val isMedia: Boolean get() = kind is OverlayKind.Image || kind is OverlayKind.Video
    val takesFilter: Boolean get() = !isText && kind !is OverlayKind.Unknown

    val title: String
        get() = when (val k = kind) {
            is OverlayKind.Text -> k.text.ifEmpty { "Text" }
            is OverlayKind.Image -> if (loop != null || k.file.lowercase().let { it.endsWith(".gif") || it.endsWith(".apng") }) "GIF" else "Picture"
            is OverlayKind.Video -> if (loop != null) "GIF" else "Video"
            OverlayKind.Adjustment -> "Adjustment"
            is OverlayKind.Unknown -> if (k.raw.containsKey("sticker")) cz.krechler.bombocut.engine.Stickers.name(cz.krechler.bombocut.engine.Stickers.parse(k.raw)?.first ?: "") else "Layer"
        }

    val isCurved: Boolean
        get() = kind.isVideo && (speedCurve?.size ?: 0) >= 2 && curveIn != null && (curveSpan ?: 0.0) > 0

    val curveRetime: Retime?
        get() = if (!isCurved) null else Retime(curveIn!!, curveSpan!!, speedCurve)

    fun sourceTime(now: Double): Double {
        val v = kind as? OverlayKind.Video ?: return 0.0
        curveRetime?.let { rt -> return rt.source(rt.local(v.inPoint) + maxOf(0.0, now - start)) }
        return v.inPoint + maxOf(0.0, now - start) * speed
    }

    val maxDuration: Double?
        get() {
            val v = kind as? OverlayKind.Video ?: return null
            curveRetime?.let { rt -> return maxOf(0.2, rt.outDuration - rt.local(v.inPoint)) }
            return maxOf(0.2, (v.sourceDuration - v.inPoint) / maxOf(speed, 0.05))
        }

    /** Placement and opacity at timeline time `now`. */
    fun pose(now: Double): Pair<ClipTransform, Double> {
        val first = keys.firstOrNull() ?: return transform to opacity
        val s = now - start
        if (keys.size == 1 || s <= first.t) return first.transform to first.opacity
        val last = keys[keys.size - 1]
        if (s >= last.t) return last.transform to last.opacity
        var i = 0
        while (i < keys.size - 2 && s > keys[i + 1].t) i += 1
        val a = keys[i]; val b = keys[i + 1]
        var f = ((s - a.t) / maxOf(b.t - a.t, 1e-9)).coerceIn(0.0, 1.0)
        f = a.ease.apply(f, a.easeDir ?: EaseDir.both)
        val l = Look.lerp(Look(a.transform, a.opacity), Look(b.transform, b.opacity), f)
        return l.transform to l.opacity
    }

    /** The crop at timeline time `now` (iOS crop(at:)): the fixed one, or the keyframes' blended like the placement. */
    fun cropAt(now: Double): CropRect? {
        if (!cropMoves) return crop
        return CropRect.between(keys.size, { keys[it].t }, { keys[it].crop ?: crop ?: CropRect() }, { keys[it].ease to keys[it].easeDir }, now - start)
    }
    val cropMoves: Boolean get() = keys.any { it.crop != null }

    /** A crop change at timeline time `now`: the fixed crop, or with keyframes the one there (a new one if none). */
    fun editCrop(now: Double, change: (CropRect) -> CropRect): Overlay {
        if (keys.isEmpty()) return copy(crop = change(crop ?: CropRect()).takeIf { it != CropRect() })
        val shown = cropAt(now)
        keyIndex(now)?.let { k -> return copy(keys = keys.toMutableList().also { it[k] = it[k].copy(crop = change(it[k].crop ?: shown ?: CropRect())) }) }
        return copy(keys = (keys + cutKey(now).copy(crop = change(shown ?: CropRect()))).sortedBy { it.t })
    }

    /** A new keyframe at timeline time `now` holding what shows there: placement, opacity and (once the crop has
     *  keyframes) the crop, so adding it changes nothing. `t`: its time in the layer when it isn't `now`'s. */
    fun cutKey(now: Double, t: Double? = null): OverlayKey {
        val (tr, op) = pose(now)
        return OverlayKey(t = t ?: (now - start).coerceIn(0.0, duration), transform = tr, opacity = op,
                          crop = if (cropMoves) cropAt(now) ?: CropRect() else null)
    }

    fun keyIndex(now: Double): Int? = keys.indexOfFirst { abs(it.t - (now - start)) < 0.025 }.takeIf { it >= 0 }

    /** Changes placement / opacity at `now`: the fixed values, the keyframe there, or a new keyframe. */
    fun changePose(now: Double, change: (ClipTransform, Double) -> Pair<ClipTransform, Double>): Overlay {
        if (keys.isEmpty()) { val (t, o) = change(transform, opacity); return copy(transform = t, opacity = o) }
        keyIndex(now)?.let { k ->
            val (t, o) = change(keys[k].transform, keys[k].opacity)
            return copy(keys = keys.toMutableList().also { it[k] = it[k].copy(transform = t, opacity = o) })
        }
        val k = cutKey(now)
        val (t, o) = change(k.transform, k.opacity)
        return copy(keys = (keys + k.copy(transform = t, opacity = o)).sortedBy { it.t })
    }

    /** The layer with `head` seconds cut from its start and `tail` from its end (iOS Overlay.trimmed): a video starts
     *  later in its file, keyframes stay where they were on the picture. Null when too little is left. */
    fun trimmed(head: Double, tail: Double): Overlay? {
        val h = maxOf(0.0, head); val t = maxOf(0.0, tail)
        if (duration - h - t < 0.05) return null
        var m = this
        if (h > 0.0005) {
            val cut = start + h
            (kind as? OverlayKind.Video)?.let { v ->
                m = m.copy(kind = v.copy(inPoint = if (isCurved) sourceTime(cut) else v.inPoint + h * speed))
            }
            if (keys.isNotEmpty())
                m = m.copy(keys = listOf(cutKey(cut, 0.0)) +
                    keys.filter { it.t > h + 0.001 }.map { it.copy(t = it.t - h) })
            m = m.copy(start = cut, duration = m.duration - h)
        }
        if (t > 0.0005) {
            val local = m.duration - t
            if (m.keys.isNotEmpty()) {
                // as the uncut layer shows it there
                m = m.copy(keys = m.keys.filter { it.t < local - 0.001 } + cutKey(m.start + local, local))
            }
            m = m.copy(duration = local)
        }
        return m
    }

    /** Size on the canvas before its transform for pictures and videos: fitted inside 70 % of the canvas. */
    fun baseFraction(canvasAspect: Double): Pair<Double, Double> {
        val a = maxOf(aspect ?: 1.0, 0.0001)
        val r = a / maxOf(canvasAspect, 0.0001)
        return minOf(1.0, r) * 0.7 to minOf(1.0, 1 / r) * 0.7
    }

    companion object {
        val defaultTextStyle = CaptionStyle(size = 0.075, anim = CaptionAnim.none, shadow = false, strokeWidth = 0.0,
                                            strokeOutside = true, box = false, lines = 3, punctuation = true)
    }
}
