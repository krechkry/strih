// Ported from Bombocut/Model/ClipFX.swift (iOS 1.4, EFF): one video effect per clip, made from the clip's own
// picture. Not stackable: adding one replaces the one before. Camera Shake and Mosaic Blur are drawn on Android,
// VHS Overlay is kept in the project but not drawn yet.
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import kotlin.math.PI
import kotlin.math.cos
import kotlin.math.exp
import kotlin.math.sin

@Serializable enum class FXKind(val title: String) {
    cameraShake("Camera Shake"), mosaic("Mosaic Blur"), vhs("VHS Overlay"), dropShadow("Drop Shadow"), stopMotion("Stop Motion"),
    slowShutter("Slow Shutter"), dadcam("Dadcam");

    companion object {
        /** The effects the Android library offers (all of them, like iOS). */
        val offered: List<FXKind> get() = entries
    }

    /**
     * Whether the effect works on this layer (iOS 1.4.1). Pictures and videos take all of them. Texts take the ones that
     * move or hold them, the squares and the shadow; VHS and Dadcam are whole picture looks that would only make a box
     * around the letters. Adjustment layers have no picture of their own: none.
     */
    fun fits(o: Overlay): Boolean = !o.isAdjustment && (!o.isText || this != vhs && this != dadcam)
}
@Serializable enum class ShakeStyle(val title: String) { handheld("Handheld"), impact("Impact"), earthquake("Earthquake") }
@Serializable enum class VHSText(val title: String) { off("Off"), play("PLAY"), rec("REC") }

/** EFF-02: the picture shakes like a handheld camera, a hit or an earthquake. */
@Serializable
data class CameraShakeFX(
    val style: ShakeStyle = ShakeStyle.handheld,
    val intensity: Double = 0.4,
    val frequency: Double = 0.5,
    val rotation: Double = 0.3,
    val shutter: Double = 180.0,
    val seed: Int = 1,
    val autoZoom: Boolean = true,
)

/** EFF-04: the picture in big squares (a censor blur). */
@Serializable data class MosaicFX(val blockSize: Double = 0.3)

/** EFF-03: the picture as if played from an old VHS tape. */
@Serializable
data class VHSFX(
    val intensity: Double = 0.7, val scanlines: Double = 0.5, val noise: Double = 0.4, val tracking: Boolean = true,
    val trackingAmount: Double = 0.5, val jitter: Double = 0.4, val bleed: Double = 0.5, val text: VHSText = VHSText.play,
    val date: Boolean = true,
)

/** EFF-06 Drop Shadow: a shadow behind the clip's picture, following its shape after the crop. */
@Serializable
data class DropShadowFX(
    val opacity: Double = 0.7,
    val blur: Double = 0.4,       // up to 6 % of the picture's short side
    val distance: Double = 0.3,   // up to 8 % of the picture's short side
    val angle: Double = 45.0,     // degrees: 0 = right, 90 = straight down
    val color: RGBA = RGBA.black,
) {
    /** The shadow in canvas pixels for a picture drawn at `scale` on a canvas w x h: offset (y down) and blur radius. */
    fun geometry(w: Double, h: Double, scale: Double): Triple<Double, Double, Double> {
        val side = minOf(w, h) * scale.coerceIn(0.05, 8.0)
        val dist = side * 0.08 * distance.coerceIn(0.0, 1.0)
        val a = angle * PI / 180
        return Triple(cos(a) * dist, sin(a) * dist, side * 0.06 * blur.coerceIn(0.0, 1.0))
    }
}

/** EFF-07 Stop Motion: the clip held at a low frame rate (its keyframes too). */
@Serializable data class StopMotionFX(val fps: Double = 12.0) {
    companion object { val rates = listOf(4.0, 6.0, 8.0, 12.0, 15.0) }
}

/** EFF-08 Slow Shutter: a long exposure per held frame, then held like stop motion. */
@Serializable data class SlowShutterFX(val fps: Double = 8.0, val shutter: Double = 0.75)

/** How many lines the camcorder has (iOS stores the number: 240, 360, 480). */
@Serializable(with = DadcamResolutionSerializer::class)
enum class DadcamResolution(val lines: Int) { r240(240), r360(360), r480(480); val title: String get() = "${lines}p" }

object DadcamResolutionSerializer : kotlinx.serialization.KSerializer<DadcamResolution> {
    override val descriptor = kotlinx.serialization.descriptors.PrimitiveSerialDescriptor("DadcamResolution", kotlinx.serialization.descriptors.PrimitiveKind.INT)
    override fun deserialize(decoder: kotlinx.serialization.encoding.Decoder): DadcamResolution {
        val n = decoder.decodeInt()
        return DadcamResolution.entries.firstOrNull { it.lines == n } ?: DadcamResolution.r360
    }
    override fun serialize(encoder: kotlinx.serialization.encoding.Encoder, value: DadcamResolution) = encoder.encodeInt(value.lines)
}

@Serializable enum class DadcamColor(val title: String) { warm("Warm"), neutral("Neutral") }

/** EFF-05 Dadcam: home video from an early 2000s camcorder. */
@Serializable
data class DadcamFX(
    val strength: Double = 1.0,
    // the factory settings are gentle (iOS 22b, Krystof 2026-12-05 after TestFlight): glow, stars and dirt to turn up
    val resolution: DadcamResolution = DadcamResolution.r360,
    val glow: Double = 0.35,
    val stars: Double = 0.3,
    val dirt: Double = 0.0,
    val sharpen: Double = 0.4,
    val color: DadcamColor = DadcamColor.warm,
)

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

/** The effect on a clip. Only `kind` plays. */
@Serializable
data class ClipFX(
    val kind: FXKind, val shake: CameraShakeFX? = null, val mosaic: MosaicFX? = null, val vhs: VHSFX? = null,
    val shadow: DropShadowFX? = null, val stopMotion: StopMotionFX? = null, val slowShutter: SlowShutterFX? = null,
    val dadcam: DadcamFX? = null,
) {
    val shakeSettings: CameraShakeFX get() = shake ?: CameraShakeFX()
    val mosaicSettings: MosaicFX get() = mosaic ?: MosaicFX()
    val vhsSettings: VHSFX get() = vhs ?: VHSFX()
    val shadowSettings: DropShadowFX get() = shadow ?: DropShadowFX()
    val stopMotionSettings: StopMotionFX get() = stopMotion ?: StopMotionFX()
    val slowShutterSettings: SlowShutterFX get() = slowShutter ?: SlowShutterFX()
    val dadcamSettings: DadcamFX get() = dadcam ?: DadcamFX()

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

    companion object {
        /** The same effect with its factory settings. */
        fun factory(kind: FXKind) = when (kind) {
            FXKind.cameraShake -> ClipFX(kind, shake = CameraShakeFX())
            FXKind.mosaic -> ClipFX(kind, mosaic = MosaicFX())
            FXKind.vhs -> ClipFX(kind, vhs = VHSFX())
            FXKind.dropShadow -> ClipFX(kind, shadow = DropShadowFX())
            FXKind.stopMotion -> ClipFX(kind, stopMotion = StopMotionFX())
            FXKind.slowShutter -> ClipFX(kind, slowShutter = SlowShutterFX())
            FXKind.dadcam -> ClipFX(kind, dadcam = DadcamFX())
        }
    }
}

/** A layer's effect as read from a project: a kind from a newer app this one doesn't know is left out (iOS `try?`). */
object LayerFXSerializer : kotlinx.serialization.KSerializer<ClipFX?> {
    @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
    override val descriptor = kotlinx.serialization.descriptors.SerialDescriptor("LayerFX", ClipFX.serializer().descriptor)
    override fun deserialize(decoder: kotlinx.serialization.encoding.Decoder): ClipFX? {
        val json = decoder as kotlinx.serialization.json.JsonDecoder
        val e = json.decodeJsonElement()
        if (e !is kotlinx.serialization.json.JsonObject || !SafeKinds.known<FXKind>(e)) return null
        return runCatching { json.json.decodeFromJsonElement(ClipFX.serializer(), e) }.getOrNull()
    }
    override fun serialize(encoder: kotlinx.serialization.encoding.Encoder, value: ClipFX?) {
        if (value != null) encoder.encodeSerializableValue(ClipFX.serializer(), value) else @OptIn(kotlinx.serialization.ExperimentalSerializationApi::class) encoder.encodeNull()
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
