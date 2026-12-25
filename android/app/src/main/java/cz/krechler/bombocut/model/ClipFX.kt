// Ported from Bombocut/Model/ClipFX.swift (iOS 1.5): video effects made from the clip's own picture. Since iOS 1.5 13
// they stack: a clip or layer has any number, at most one of each kind, in the order of the Effects panel's Order list
// (saved as `fx`, the first, and `moreFX`, the rest, see FXStack).
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.KeepGeneratedSerializer
import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.builtins.ListSerializer
import kotlinx.serialization.descriptors.SerialDescriptor
import kotlinx.serialization.descriptors.nullable
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.sin

@Serializable enum class FXKind(val title: String) {
    // Censor Blur keeps the raw value "mosaic" it had as Mosaic Blur (iOS 1.5 09): old projects open unchanged
    cameraShake("Camera Shake"), @kotlinx.serialization.SerialName("mosaic") censor("Censor Blur"), vhs("VHS Overlay"),
    dropShadow("Drop Shadow"), stopMotion("Stop Motion"), slowShutter("Slow Shutter"), dadcam("Dadcam"),
    contactShadow("Contact Shadow"), censorBar("Censor Bar"), lowQuality("Low Quality"), lensBlur("Lens Blur"), helios("Helios"),
    // iOS 1.5.2: a plain soft blur, the colors' negative, the picture moved by a smooth noise (FrameLooksFX.kt)
    gaussianBlur("Gaussian Blur"), invertColor("Invert Color"), wiggle("Wiggle");

    /** The name iOS saves (Censor Blur is still "mosaic"). */
    val raw: String get() = if (this == censor) "mosaic" else name

    companion object {
        /** The effects the Android library offers (all of them, like iOS). */
        val offered: List<FXKind> get() = entries
    }

    /**
     * Whether the effect works on this layer (iOS 1.4.1). Pictures and videos take all of them. Texts take the ones that
     * move or hold them, the squares, the shadows, the soft blur and the noise; VHS and Dadcam are whole picture looks
     * that would only make a box around the letters. Adjustment layers work on the finished frame under them.
     */
    fun fits(o: Overlay): Boolean = if (o.isAdjustment) onAdjustment else
        (!o.isText || this != vhs && this != dadcam && this != censorBar && this != lensBlur && this != helios)

    /** Works on a finished frame, whatever made it (iOS 1.5 24, an adjustment layer's effects): the picture shaken as a
     *  whole and the looks of the whole picture. Not the ones that need the footage itself or a cut-out shape. */
    val onWholeFrame: Boolean get() = when (this) {
        cameraShake, vhs, dadcam, lowQuality, lensBlur, helios, gaussianBlur, invertColor, wiggle -> true
        censor, censorBar, dropShadow, contactShadow, stopMotion, slowShutter -> false
    }

    /** Works on an adjustment layer (iOS 1.5.2 28): the whole frame ones, the two censors (they find what is in the frame
     *  under the layer) and the two that hold the picture. Not the shadows: a whole frame has no edge to cast one. */
    val onAdjustment: Boolean get() = onWholeFrame || this == censor || this == censorBar || this == stopMotion || this == slowShutter

    /** Works on a Stack (iOS 1.5 24): the whole frame ones and the two shadows. */
    val fitsStack: Boolean get() = onWholeFrame || this == dropShadow || this == contactShadow
}
@Serializable enum class ShakeStyle(val title: String) { handheld("Handheld"), impact("Impact"), earthquake("Earthquake") }
@Serializable enum class VHSText(val title: String) { off("Off"), play("PLAY"), rec("REC") }

/** EFF-02: the picture shakes like a handheld camera, a hit or an earthquake. */
@KeepGeneratedSerializer @Serializable(with = CameraShakeFXKeep::class)
data class CameraShakeFX(
    val style: ShakeStyle = ShakeStyle.handheld,
    val intensity: Double = 0.4,
    val frequency: Double = 0.5,
    val rotation: Double = 0.3,
    val shutter: Double = 180.0,
    val seed: Int = 1,
    val autoZoom: Boolean = true,
    override val extra: Extra? = null,
) : Keeps


/** EFF-03: the picture as if played from an old VHS tape (the whole chain of a real one since iOS 1.5.2, VhsEffect). */
@KeepGeneratedSerializer @Serializable(with = VHSFXKeep::class)
data class VHSFX(
    val intensity: Double = 0.7,       // 0...1 the whole look
    val scanlines: Double = 0.2,       // faint dark lines across
    val noise: Double = 0.4,           // tape static (fine gray and blotchy color noise)
    val tracking: Boolean = true,      // the noisy band rolling near the bottom
    val trackingAmount: Double = 0.5,
    val jitter: Double = 0.4,          // lines and the whole picture shake sideways
    val bleed: Double = 0.5,           // colors smear and run past their edges
    val text: VHSText = VHSText.play,  // PLAY / REC in the corners
    val date: Boolean = true,          // the date bottom right
    val softness: Double = 0.6,        // how little detail the tape keeps (iOS 1.5.2)
    val dropouts: Double = 0.4,        // white flecks and streaks where the tape lost its signal
    val bottomNoise: Boolean = true,   // the torn, noisy strip at the very bottom (head switching)
    val edges: Boolean = true,         // ragged dark edges left and right
    val time: Boolean = true,          // the clock under SP, "3:48 PM"
    val timecode: Boolean = false,     // a running timecode in a black box
    override val extra: Extra? = null,
) : Keeps

/** EFF-06 Drop Shadow: a shadow behind the clip's picture, following its shape after the crop. */
@KeepGeneratedSerializer @Serializable(with = DropShadowFXKeep::class)
data class DropShadowFX(
    val opacity: Double = 0.7,
    val blur: Double = 0.4,       // up to 6 % of the picture's short side
    val distance: Double = 0.3,   // up to 8 % of the picture's short side
    val angle: Double = 45.0,     // degrees: 0 = right, 90 = straight down
    val color: RGBA = RGBA.black,
    override val extra: Extra? = null,
) : Keeps {
    /** The shadow in canvas pixels for a picture drawn at `scale` on a canvas w x h: offset (y down) and blur radius. */
    fun geometry(w: Double, h: Double, scale: Double): Triple<Double, Double, Double> {
        val side = minOf(w, h) * scale.coerceIn(0.05, 8.0)
        val dist = side * 0.08 * distance.coerceIn(0.0, 1.0)
        val a = angle * PI / 180
        return Triple(cos(a) * dist, sin(a) * dist, side * 0.06 * blur.coerceIn(0.0, 1.0))
    }
}

/** iOS 1.5 07 Contact Shadow: the picture's bottom edge stands on a floor; its shape flipped down (or laid back),
 *  squashed to `length`, leaned by `angle`, black, faded and blurred more the farther from the contact. */
@KeepGeneratedSerializer @Serializable(with = ContactShadowFXKeep::class)
data class ContactShadowFX(
    val opacity: Double = 0.5,
    val blur: Double = 0.4,
    val length: Double = 0.2,
    val angle: Double = 20.0,
    val behind: Boolean = false,
    val fade: Double = 0.6,
    override val extra: Extra? = null,
) : Keeps {
    private fun unit(v: Double) = v.coerceIn(0.0, 1.0)
    /** The shadow's height for each unit of the object's height (0.05...1.5). */
    val stretch: Double get() = 0.05 + 1.45 * unit(length)
    /** Sideways move for each unit of the shadow's own height (the lean). */
    val lean: Double get() = kotlin.math.tan(angle.coerceIn(angles) * PI / 180)
    companion object {
        /** How far the shadow can lean, degrees. */
        val angles = -75.0..75.0
    }
    /** The blur at the far end, in canvas pixels (the contact gets a sixth of it). */
    fun radius(height: Double, side: Double): Double = unit(blur) * (0.01 * side + 0.12 * height * stretch)
}

/** EFF-07 Stop Motion: the clip held at a low frame rate (its keyframes too). */
@KeepGeneratedSerializer @Serializable(with = StopMotionFXKeep::class) data class StopMotionFX(val fps: Double = 12.0, override val extra: Extra? = null) : Keeps {
    companion object { val rates = listOf(4.0, 6.0, 8.0, 12.0, 15.0) }
}

/** EFF-08 Slow Shutter: a long exposure per held frame, then held like stop motion. */
@KeepGeneratedSerializer @Serializable(with = SlowShutterFXKeep::class) data class SlowShutterFX(val fps: Double = 8.0, val shutter: Double = 0.75, override val extra: Extra? = null) : Keeps

/** How many lines the camcorder has (iOS stores the number: 144 to 720, a slider since iOS 1.5 18). */
@Serializable(with = DadcamResolutionSerializer::class)
enum class DadcamResolution(val lines: Int) {
    r144(144), r240(240), r360(360), r480(480), r576(576), r720(720);
    val title: String get() = "${lines}p"
    /** The slider position (0 = 144p ... 5 = 720p). */
    val step: Int get() = entries.indexOf(this)
    companion object {
        /** The quality the slider snaps to at this position (rounded, clamped to the ends). */
        fun snapped(position: Double): DadcamResolution {
            if (!position.isFinite()) return r360
            return entries[Math.round(position).toInt().coerceIn(0, entries.size - 1)]
        }
    }
}

object DadcamResolutionSerializer : kotlinx.serialization.KSerializer<DadcamResolution> {
    override val descriptor = kotlinx.serialization.descriptors.PrimitiveSerialDescriptor("DadcamResolution", kotlinx.serialization.descriptors.PrimitiveKind.INT)
    override fun deserialize(decoder: kotlinx.serialization.encoding.Decoder): DadcamResolution {
        val n = decoder.decodeInt()
        return DadcamResolution.entries.firstOrNull { it.lines == n } ?: throw kotlinx.serialization.SerializationException("DadcamResolution $n")
    }
    override fun serialize(encoder: kotlinx.serialization.encoding.Encoder, value: DadcamResolution) = encoder.encodeInt(value.lines)
}

@Serializable enum class DadcamColor(val title: String) { warm("Warm"), neutral("Neutral") }

/** EFF-05 Dadcam: home video from an early 2000s camcorder. */
@KeepGeneratedSerializer @Serializable(with = DadcamFXKeep::class)
data class DadcamFX(
    val strength: Double = 1.0,
    // the factory settings are gentle (iOS 22b, Krystof 2026-12-05 after TestFlight): glow, stars and dirt to turn up
    val resolution: DadcamResolution = DadcamResolution.r360,
    val glow: Double = 0.35,
    val stars: Double = 0.3,
    val dirt: Double = 0.0,
    val sharpen: Double = 0.4,
    val color: DadcamColor = DadcamColor.warm,
    override val extra: Extra? = null,
) : Keeps

/** The numbers behind the Dadcam look (iOS DadcamLook). */
object DadcamLook {
    /** How much the picture is shrunk so its short side has at most `res` lines (1: it is already that small). */
    fun workScale(width: Double, height: Double, res: DadcamResolution): Double {
        val short = minOf(width, height)
        if (!short.isFinite() || short <= 0) return 1.0
        return minOf(1.0, res.lines / short)
    }
    /** Where the histogram is cut: below `black` goes black, above `white` goes white. Only the deepest shadows (3 %),
     *  the white stays where the original clips (iOS 22b). */
    fun clip(strength: Double): Pair<Double, Double> { val k = strength.coerceIn(0.0, 1.0); return 0.03 * k to 1.0 }
    fun tone(x: Double, strength: Double): Double { val (b, w) = clip(strength); return ((x - b) / (w - b)).coerceIn(0.0, 1.0) }
}

/** How a clip's picture is held (Stop Motion, Slow Shutter): frame rate and how long each held frame's shutter is open. */
data class FrameSteps(private val rawFps: Double, private val rawOpen: Double = 0.0) {
    val fps: Double = rawFps.coerceIn(1.0, 30.0)
    val open: Double = rawOpen.coerceIn(0.0, 1 / fps)
    val step: Double get() = 1 / fps
    fun index(local: Double): Int = kotlin.math.floor((maxOf(local, 0.0) + 1e-6) * fps).toInt()
    fun start(k: Int): Double = k / fps
    fun held(local: Double): Double = start(index(local)) + open / 2
    fun shutterTimes(local: Double, count: Int): List<Double> {
        val a = start(index(local))
        if (open <= 0.0001 || count <= 1) return listOf(held(local))
        return (0 until count).map { a + open * it / (count - 1) }
    }
    companion object { fun samples(preview: Boolean, saving: Boolean = false) = if (preview) (if (saving) 4 else 8) else 32 }
}

/** One effect on a clip or layer. Only `kind` plays; the settings of the other kinds are not kept. */
@KeepGeneratedSerializer @Serializable(with = ClipFXSerializer::class)
data class ClipFX(
    val kind: FXKind, val shake: CameraShakeFX? = null,
    @kotlinx.serialization.SerialName("mosaic") val censor: CensorFX? = null, val vhs: VHSFX? = null,
    val shadow: DropShadowFX? = null, val stopMotion: StopMotionFX? = null, val slowShutter: SlowShutterFX? = null,
    val dadcam: DadcamFX? = null, val contact: ContactShadowFX? = null, val lowQuality: LowQualityFX? = null,
    val lens: LensBlurFX? = null, val helios: HeliosFX? = null,
    val gaussian: GaussianBlurFX? = null, val invert: InvertColorFX? = null, val wiggle: WiggleFX? = null,
    override val extra: Extra? = null,
) : Keeps {
    val shakeSettings: CameraShakeFX get() = shake ?: CameraShakeFX()
    val censorSettings: CensorFX get() = censor ?: if (kind == FXKind.censorBar) CensorFX().asBar else CensorFX()
    /** What the renderers cover: Censor Blur as set, Censor Bar as the bar alone; null for the other effects. */
    val censorRendered: CensorFX? get() = when (kind) {
        FXKind.censor -> censorSettings
        FXKind.censorBar -> censorSettings.asBar
        else -> null
    }
    val isCensor: Boolean get() = kind == FXKind.censor || kind == FXKind.censorBar
    val vhsSettings: VHSFX get() = vhs ?: VHSFX()
    val shadowSettings: DropShadowFX get() = shadow ?: DropShadowFX()
    val stopMotionSettings: StopMotionFX get() = stopMotion ?: StopMotionFX()
    val slowShutterSettings: SlowShutterFX get() = slowShutter ?: SlowShutterFX()
    val dadcamSettings: DadcamFX get() = dadcam ?: DadcamFX()
    val contactSettings: ContactShadowFX get() = contact ?: ContactShadowFX()
    val lowQualitySettings: LowQualityFX get() = lowQuality ?: LowQualityFX()
    val lensSettings: LensBlurFX get() = lens ?: LensBlurFX()
    val heliosSettings: HeliosFX get() = helios ?: HeliosFX()
    val gaussianSettings: GaussianBlurFX get() = gaussian ?: GaussianBlurFX()
    val invertSettings: InvertColorFX get() = invert ?: InvertColorFX()
    val wiggleSettings: WiggleFX get() = wiggle ?: WiggleFX()

    /** Lens Blur and Helios: what the bokeh renderer draws; null for the other effects. */
    val bokeh: BokehParams? get() = when (kind) {
        FXKind.lensBlur -> lensSettings.params
        FXKind.helios -> heliosSettings.params
        else -> null
    }

    /** How the picture is held (Stop Motion, Slow Shutter), null for the other effects. */
    val steps: FrameSteps?
        get() = when (kind) {
            FXKind.stopMotion -> FrameSteps(stopMotionSettings.fps)
            FXKind.slowShutter -> {
                val s = slowShutterSettings
                val fps = s.fps.coerceIn(1.0, 30.0)
                FrameSteps(fps, s.shutter.coerceIn(0.1, 1.0) / fps)
            }
            else -> null
        }

    /** Remembered as the settings to start with next time (iOS FXMemory). */
    fun remember() = FXMemory.save(this)

    companion object {
        /** The same effect with its factory settings. */
        fun factory(kind: FXKind) = when (kind) {
            FXKind.cameraShake -> ClipFX(kind, shake = CameraShakeFX())
            FXKind.censor -> ClipFX(kind, censor = CensorFX())
            FXKind.censorBar -> ClipFX(kind, censor = CensorFX().asBar)
            FXKind.vhs -> ClipFX(kind, vhs = VHSFX())
            FXKind.dropShadow -> ClipFX(kind, shadow = DropShadowFX())
            FXKind.stopMotion -> ClipFX(kind, stopMotion = StopMotionFX())
            FXKind.slowShutter -> ClipFX(kind, slowShutter = SlowShutterFX())
            FXKind.dadcam -> ClipFX(kind, dadcam = DadcamFX())
            FXKind.contactShadow -> ClipFX(kind, contact = ContactShadowFX())
            FXKind.lowQuality -> ClipFX(kind, lowQuality = LowQualityFX())
            FXKind.lensBlur -> ClipFX(kind, lens = LensBlurFX())
            FXKind.helios -> ClipFX(kind, helios = HeliosFX())
            FXKind.gaussianBlur -> ClipFX(kind, gaussian = GaussianBlurFX())
            FXKind.invertColor -> ClipFX(kind, invert = InvertColorFX())
            FXKind.wiggle -> ClipFX(kind, wiggle = WiggleFX(hold = HoldFrames.usual))
        }

        /** A new effect with the settings last used for it (or the factory ones). */
        fun remembered(kind: FXKind): ClipFX = FXMemory.load(kind) ?: factory(kind)
    }
}

/** The settings each effect was last used with (app-wide, kept across restarts; iOS FXMemory). Set up by the app. */
object FXMemory {
    var read: ((String) -> String?)? = null
    var write: ((String, String) -> Unit)? = null

    fun load(kind: FXKind): ClipFX? = runCatching {
        read?.invoke("fxLast." + kind.raw)?.let { kept ->
            val fx = BomboJson.decodeFromString(ClipFX.serializer(), kept)
            // kept from before Hold frames was there: a new Wiggle is stop motion until somebody sets it to flow
            val knows = (BomboJson.parseToJsonElement(kept) as? JsonObject)?.get("wiggle")?.let { it is JsonObject && "hold" in it } ?: true
            if (kind == FXKind.wiggle && !knows) fx.copy(wiggle = fx.wiggleSettings.copy(hold = HoldFrames.usual)) else fx
        }
    }.getOrNull()?.takeIf { it.kind == kind }

    fun save(f: ClipFX) {
        val keep = if (f.isCensor) f.copy(censor = f.censorSettings.remembered) else f
        runCatching { write?.invoke("fxLast." + f.kind.raw, BomboJson.encodeToString(ClipFX.serializer(), keep)) }
    }
}

// MARK: Stack (iOS 1.5 13)

/** Several effects on one clip or layer: saved as `fx` (the first, all an older app reads) and `moreFX` (the rest). */
object FXStack {
    fun joined(first: ClipFX?, more: List<ClipFX>?): List<ClipFX> {
        val all = ArrayList<ClipFX>()
        for (f in listOfNotNull(first) + (more ?: emptyList())) if (all.none { it.kind == f.kind }) all.add(f)
        return all
    }

    fun split(all: List<ClipFX>): Pair<ClipFX?, List<ClipFX>?> {
        val one = joined(null, all)
        return one.firstOrNull() to (if (one.size > 1) one.drop(1) else null)
    }

    /** Time effects (they hold the picture): only the first one in the order plays. */
    val timeKinds = setOf(FXKind.stopMotion, FXKind.slowShutter)

    /** How much work each effect is for the preview (roughly), for the "lots at once" note. */
    fun weight(f: ClipFX): Int = when (f.kind) {
        FXKind.slowShutter, FXKind.dadcam -> 3
        FXKind.censor, FXKind.censorBar, FXKind.lowQuality -> 2
        FXKind.cameraShake -> if (f.shakeSettings.shutter > 1) 2 else 1
        FXKind.lensBlur, FXKind.helios -> if (f.bokeh?.subject == null) 2 else 3
        FXKind.vhs, FXKind.dropShadow, FXKind.contactShadow, FXKind.stopMotion,
        FXKind.gaussianBlur, FXKind.invertColor, FXKind.wiggle -> 1
    }

    /** A short, non blocking note for effects that don't go well together (null: all fine). */
    fun warning(all: List<ClipFX>): String? {
        val kinds = all.map { it.kind }
        if (kinds.count { it in timeKinds } > 1) return "Stop Motion and Slow Shutter both hold the picture: only the first one in the order plays."
        if (FXKind.cameraShake in kinds && FXKind.slowShutter in kinds) return "With Camera Shake on, Slow Shutter only holds the frames, the shake makes the smear."
        if (all.sumOf { weight(it) } >= 6) return "Lots of heavy effects at once: the preview may stutter. The export comes out fine."
        return null
    }
}

fun List<ClipFX>.first(kind: FXKind): ClipFX? = firstOrNull { it.kind == kind }
/** How the picture is held: the first time effect in the order (Stop Motion or Slow Shutter). */
val List<ClipFX>.steps: FrameSteps? get() = firstNotNullOfOrNull { it.steps }
/** Camera Shake's settings when it is on. */
val List<ClipFX>.shake: CameraShakeFX? get() = first(FXKind.cameraShake)?.shakeSettings

object ClipFXSerializer : KeepingSerializer<ClipFX>({ ClipFX.generatedSerializer() }, only("lowQuality", "gaussian", "invert", "wiggle")) {
    private val kinds by lazy { FXKind.serializer().descriptor.let { d -> List(d.elementsCount) { d.getElementName(it) }.toSet() } }

    /** iOS ClipFX.init(from:): a Censor Blur from build 1.5 2612140646 that was only the bar is the Censor Bar now. */
    override fun before(o: JsonObject): JsonObject {
        val kind = (o["kind"] as? JsonPrimitive)?.takeIf { it.isString }?.content
        if (kind !in kinds) ReadLog.now.miss()   // an effect from a newer version: the project opens to look at only
        if (kind != "mosaic") return o
        val c = try { BomboJson.decodeFromJsonElement(CensorFX.serializer(), o["mosaic"] ?: return o) } catch (e: IllegalArgumentException) { return o }
        return if (c.onlyBar) JsonObject(o + ("kind" to JsonPrimitive("censorBar"))) else o
    }
}

/** The rest of the effects as read from a project: one this app can't read is left out, the others still open. The whole
 *  list stays in the file as it was until the effects are changed here (iOS FXStack.decodeMore). */
object MoreFXSerializer : KSerializer<List<ClipFX>?> {
    private val list = ListSerializer(ClipFXSerializer)
    override val descriptor = SerialDescriptor("MoreFX", list.descriptor).nullable
    override fun deserialize(decoder: Decoder): List<ClipFX>? {
        val json = decoder as JsonDecoder
        val all = json.decodeJsonElement() as? JsonArray ?: return null
        val out = all.mapNotNull { e ->
            try { json.json.decodeFromJsonElement(ClipFXSerializer, e) } catch (x: IllegalArgumentException) { ReadLog.now.run { miss(); partly += 1 }; null }
        }
        return out.ifEmpty { null }
    }
    override fun serialize(encoder: Encoder, value: List<ClipFX>?) {
        if (value != null) encoder.encodeSerializableValue(list, value) else encoder.encodeNull()
    }
}

object ShakeMotion {
    data class Offset(val x: Double, val y: Double, val rotation: Double)

    /** The shake at `t` seconds into the clip: offset (canvas fractions) and turn (radians). */
    fun offset(s: CameraShakeFX, t: Double): Offset {
        val amp = s.intensity.coerceIn(0.0, 1.0)
        if (amp <= 0.0001) return Offset(0.0, 0.0, 0.0)
        val f = s.frequency.coerceIn(0.0, 1.0)
        var x: Double; var y: Double; var r: Double
        when (s.style) {
            ShakeStyle.handheld -> {
                val hz = 0.6 + f * 3.4
                x = noise(t * hz, s.seed, 0) * 0.025; y = noise(t * hz, s.seed, 1) * 0.025; r = noise(t * hz * 0.8, s.seed, 2)
            }
            ShakeStyle.impact -> {
                val every = 1.6 - f * 1.2
                val since = t % every
                val decay = exp(-since * 9)
                val hz = 12 + f * 14
                x = sin(2 * PI * hz * since + phase(s.seed, 3)) * 0.05 * decay
                y = sin(2 * PI * hz * 1.13 * since + phase(s.seed, 4)) * 0.05 * decay
                r = sin(2 * PI * hz * 0.9 * since + phase(s.seed, 5)) * decay
            }
            ShakeStyle.earthquake -> {
                val hz = 5 + f * 9
                x = noise(t * hz, s.seed, 6) * 0.03; y = noise(t * hz, s.seed, 7) * 0.04; r = noise(t * hz * 0.7, s.seed, 8)
            }
        }
        val maxTurn = 2.5 * PI / 180 * s.rotation.coerceIn(0.0, 1.0)
        return Offset(x * amp, y * amp, r * maxTurn * amp)
    }

    /** How much bigger the picture is drawn so its edges never show while it shakes. */
    fun zoom(s: CameraShakeFX, aspect: Double): Double {
        if (!s.autoZoom) return 1.0
        val amp = s.intensity.coerceIn(0.0, 1.0)
        val peak = when (s.style) { ShakeStyle.handheld -> 0.025 * 1.6; ShakeStyle.impact -> 0.05; ShakeStyle.earthquake -> 0.04 * 1.6 }
        val turn = 2.5 * PI / 180 * s.rotation.coerceIn(0.0, 1.0) * amp
        val a = maxOf(aspect, 1 / maxOf(aspect, 0.01))
        return (1 + 2 * peak * amp) * (cos(turn) + a * sin(turn))
    }

    /** The placement with the shake at `u` seconds into the clip (iOS FXRenderer.shaken). */
    fun shaken(base: ClipTransform, s: CameraShakeFX, u: Double, aspect: Double): ClipTransform {
        val o = offset(s, u)
        return base.copy(x = base.x + o.x, y = base.y + o.y, rotation = base.rotation + o.rotation, scale = base.scale * zoom(s, aspect))
    }

    private fun noise(u: Double, seed: Int, channel: Int): Double {
        val a = sin(u * 1.0 + phase(seed, channel * 3))
        val b = sin(u * 2.31 + phase(seed, channel * 3 + 1)) * 0.5
        val c = sin(u * 5.17 + phase(seed, channel * 3 + 2)) * 0.25
        return (a + b + c) / 1.75
    }

    /** Swift's 64-bit wrapping hash of the seed (same numbers as iOS). */
    fun phase(seed: Int, k: Int): Double {
        var h = (seed.toLong() * 7919 + k.toLong() * 104_729).toULong()
        h = h xor (h shr 33)
        h *= 0xff51afd7ed558ccdUL
        h = h xor (h shr 33)
        return (h % 10_000UL).toDouble() / 10_000 * 2 * PI
    }
}
