// Ported from Bombocut/Model/CutStyle.swift (iOS 1.4, TRANS-01..04): the transition looks Flash, Camera Shake, Film
// Light Leak and Glitch (and TRANS-05 Flash Mask), their settings, timing curves and random numbers (same as iOS).
@file:Suppress("EnumEntryName")
package cz.krechler.bombocut.model

import kotlinx.serialization.Serializable
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.pow
import kotlin.math.sin

@Serializable enum class CutStyleKind(val title: String) {
    flash("Flash"), shake("Shake"), lightLeak("Light Leak"), glitch("Glitch"), flashMask("Flash Mask"),
    invertFrame("Inverted Frame"),
    /** Subject Slide In, one per direction the subject moves (iOS 1.4.1): Up comes in from the bottom, Left from the right. */
    subjectSlideUp("Subject Slide Up"), subjectSlideDown("Subject Slide Down"),
    subjectSlideLeft("Subject Slide Left"), subjectSlideRight("Subject Slide Right");

    /** A Subject Slide In: the edge its subject comes in from. Null for the other looks. */
    val slideEdge: SlideEdge? get() = when (this) {
        subjectSlideUp -> SlideEdge.bottom
        subjectSlideDown -> SlideEdge.top
        subjectSlideLeft -> SlideEdge.right
        subjectSlideRight -> SlideEdge.left
        else -> null
    }

    companion object {
        /** The one Subject Slide In of 1.4 (its direction was a setting), still the name in the project file. */
        const val legacySubjectSlide = "subjectSlide"
        fun subjectSlide(from: SlideEdge): CutStyleKind = entries.first { it.slideEdge == from }

        /** The looks the Android library offers (all of them, like iOS). */
        val offered: List<CutStyleKind> get() = entries
    }
}

@Serializable
enum class LeakPalette(val title: String) {
    warm("Warm"), red("Red"), gold("Gold"), pink("Pink");
    val colors: List<RGBA> get() = when (this) {
        warm -> listOf(RGBA(1.0, 0.45, 0.08), RGBA(1.0, 0.2, 0.05), RGBA(1.0, 0.78, 0.25))
        red -> listOf(RGBA(1.0, 0.12, 0.05), RGBA(0.9, 0.05, 0.15), RGBA(1.0, 0.4, 0.1))
        gold -> listOf(RGBA(1.0, 0.75, 0.2), RGBA(1.0, 0.9, 0.45), RGBA(1.0, 0.55, 0.1))
        pink -> listOf(RGBA(1.0, 0.3, 0.5), RGBA(1.0, 0.55, 0.3), RGBA(0.85, 0.25, 0.8))
    }
}

@Serializable data class FlashCut(val color: RGBA = RGBA.white, val intensity: Double = 0.9, val glow: Double = 0.5, val peak: Double = 0.5)
@Serializable data class ShakeCut(val intensity: Double = 0.6, val frequency: Double = 0.5, val rotation: Double = 0.4, val shutter: Double = 180.0, val seed: Int = 1)
@Serializable data class LeakCut(val intensity: Double = 0.8, val speed: Double = 0.6, val count: Int = 3, val palette: LeakPalette = LeakPalette.warm, val seed: Int = 1)
@Serializable data class GlitchCut(val blockSize: Double = 0.4, val randomness: Double = 0.6, val rgbSplit: Double = 0.5, val flash: Boolean = true, val seed: Int = 1)

/**
 * TRANS-05 (iOS FlashMaskCut): the person (or main subject) of the clip coming in, frozen as it is when the
 * transition starts, lights up as a glowing silhouette over the clip going out; then a hard cut to the new clip,
 * which flashes. `hold`: 0.2...0.85 of the transition before the cut, `flashLength`: 0.1...1 of the time after it.
 */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
@kotlinx.serialization.KeepGeneratedSerializer
@Serializable(with = FlashMaskCutSerializer::class) data class FlashMaskCut(val color: RGBA = RGBA.white, val glow: Double = 0.6, val hold: Double = 0.6,
                                      /** 0...1 part of the hold time the silhouette takes to light up (0: it is just there). */
                                      val fadeIn: Double = 0.6, val pop: Boolean = true,
                                      val flash: Double = 0.8, val flashLength: Double = 0.6,
                                      /** New transitions start on the main subject (iOS 25b, Krystof 2026-12-05); older saves: people. */
                                      val subject: SubjectMask.Kind = SubjectMask.Kind.subject) {
    /** Where the hard cut is (part of the transition). */
    val cut: Double get() = hold.coerceIn(0.2, 0.85)

    /** Whether the clip coming in shows `local` seconds into a transition `length` long (a hair of slack, so a frame
     *  right on the cut counts as after it). */
    fun showsInto(local: Double, length: Double): Boolean = local >= length * cut - 1e-6

    /** The first frame the clip coming in shows, in seconds into the transition, when the transition starts at `start`
     *  and the video's frames are `frame` seconds apart. */
    fun firstShown(start: Double, length: Double, frame: Double): Double {
        val c = length * cut
        if (frame <= 1e-6) return c
        return (kotlin.math.ceil((start + c - 1e-6) / frame) * frame - start).coerceIn(0.0, maxOf(length, 0.0))
    }
}

/**
 * TRANS-08 (iOS InvertCut): a quick look at the negative of the clip coming in, then the cut to it. The negative sits in
 * the middle of the transition and shows once: at least `minSeconds` long, with soft edges if asked.
 */
@Serializable
data class InvertCut(val hold: Double = 0.5, val soft: Double = 0.2, val tint: RGBA = RGBA.cyan, val tintAmount: Double = 0.0) {
    /** When the negative shows, seconds into a transition `length` long. */
    fun window(length: Double): Pair<Double, Double> {
        val len = maxOf(length, 0.0)
        val h = minOf(len, maxOf(minSeconds, len * hold.coerceIn(0.15, 1.0)))
        val start = (len - h) / 2
        return start to start + h
    }

    /** What shows: the clip going out, its last frame red, or the clip coming in this far turned into its negative. */
    data class Shown(val into: Boolean, val red: Boolean, val negative: Double)

    /**
     * What shows `local` seconds into the transition when frames are `frame` seconds apart (iOS 1.4.1): the clip going out,
     * one red frame of it, the negative, the clip coming in. The red lasts exactly one frame's time and always fits: with
     * no room before the negative it takes the transition's first frame. Hard cuts up to the negative, the softness only
     * softens its end.
     */
    fun shown(local: Double, length: Double, frame: Double): Shown {
        val (ws, we) = window(length)
        val f = maxOf(frame, 0.0)
        val red = maxOf(0.0, ws - f)
        val start = red + f
        val end = maxOf(we, minOf(maxOf(length, 0.0), start + minSeconds))
        val t = local + 1e-6
        if (t < red) return Shown(false, false, 0.0)
        if (t < start) return Shown(false, true, 0.0)
        if (t < end) return Shown(true, false, 1.0)
        val ramp = (we - ws) * soft.coerceIn(0.0, 1.0) * 0.5
        return Shown(true, false, if (ramp > 1e-6) maxOf(0.0, 1 - (t - end) / ramp) else 0.0)
    }

    /** 1.4's timing without the red frame (the parity fixtures compare it): `local` seconds in, is the clip coming in
     *  underneath, and how far it is turned into the negative (0...1). */
    fun phase(local: Double, length: Double): Pair<Boolean, Double> {
        val (ws, we) = window(length)
        val h = we - ws
        val ramp = h * soft.coerceIn(0.0, 1.0) * 0.5
        if (local < ws) {
            if (ramp <= 1e-6 || local <= ws - ramp) return false to 0.0
            return false to (local - (ws - ramp)) / ramp
        }
        if (local < we) return true to 1.0
        if (ramp <= 1e-6 || local >= we + ramp) return true to 0.0
        return true to 1 - (local - we) / ramp
    }

    companion object { const val minSeconds = 0.1 }
}

/** Where the subject of a Subject Slide In comes from. */
@Serializable
enum class SlideEdge(val title: String, val dx: Double, val dy: Double) {
    top("Top", 0.0, -1.0), bottom("Bottom", 0.0, 1.0), left("Left", -1.0, 0.0), right("Right", 1.0, 0.0)
}

/** A mask transition saved before the subject default changed (no `subject` key): people, as before (iOS 25b). */
object FlashMaskCutSerializer : kotlinx.serialization.json.JsonTransformingSerializer<FlashMaskCut>(FlashMaskCut.generatedSerializer()) {
    override fun transformDeserialize(element: kotlinx.serialization.json.JsonElement) = oldSubjectIsPerson(element)
}

object SlideInCutSerializer : kotlinx.serialization.json.JsonTransformingSerializer<SlideInCut>(SlideInCut.generatedSerializer()) {
    override fun transformDeserialize(element: kotlinx.serialization.json.JsonElement) = oldSubjectIsPerson(element)
}

fun oldSubjectIsPerson(element: kotlinx.serialization.json.JsonElement): kotlinx.serialization.json.JsonElement {
    val o = element as? kotlinx.serialization.json.JsonObject ?: return element
    return if (o.containsKey("subject")) o else kotlinx.serialization.json.JsonObject(o + ("subject" to kotlinx.serialization.json.JsonPrimitive("person")))
}

/** TRANS-09 (iOS SlideInCut): the subject of the clip coming in slides in from an edge, then the rest fills in. */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
@kotlinx.serialization.KeepGeneratedSerializer
@Serializable(with = SlideInCutSerializer::class)
data class SlideInCut(
    val from: SlideEdge = SlideEdge.right,
    val slide: Double = 0.6,
    val snap: Double = CutTransition.defaultSnap,
    val shutter: Double = CutTransition.defaultShutter,
    val subject: SubjectMask.Kind = SubjectMask.Kind.subject,
) {
    data class Pose(val dx: Double, val dy: Double, val fill: Double)

    /** `p` (0...1) into the transition: the subject's offset (canvas fractions) and how much of the rest shows. */
    fun pose(p: Double): Pose {
        val cut = slide.coerceIn(0.3, 0.9)
        val x = p.coerceIn(0.0, 1.0)
        val e = CutTransition.snappy(minOf(1.0, x / cut), snap)
        val fill = if (x <= cut) 0.0 else CutStyleCurve.snappy((x - cut) / (1 - cut))
        return Pose(from.dx * (1 - e), from.dy * (1 - e), fill)
    }
}

/**
 * The four Subject Slide In directions are saved the 1.4 way (one kind, the edge in its settings), like iOS 1.4.1, so 1.4
 * still plays them going the right way; read back, the one kind becomes the one of the four going that way.
 */
object CutStyleSerializer : kotlinx.serialization.json.JsonTransformingSerializer<CutStyle>(CutStyle.generatedSerializer()) {
    private fun str(e: kotlinx.serialization.json.JsonElement?) = (e as? kotlinx.serialization.json.JsonPrimitive)?.content

    override fun transformDeserialize(element: kotlinx.serialization.json.JsonElement): kotlinx.serialization.json.JsonElement {
        val o = element as? kotlinx.serialization.json.JsonObject ?: return element
        if (str(o["kind"]) != CutStyleKind.legacySubjectSlide) return o
        val from = str((o["slideIn"] as? kotlinx.serialization.json.JsonObject)?.get("from"))
        val edge = SlideEdge.entries.firstOrNull { it.name == from } ?: SlideInCut().from
        return kotlinx.serialization.json.JsonObject(o + ("kind" to kotlinx.serialization.json.JsonPrimitive(CutStyleKind.subjectSlide(edge).name)))
    }

    override fun transformSerialize(element: kotlinx.serialization.json.JsonElement): kotlinx.serialization.json.JsonElement {
        val o = element as? kotlinx.serialization.json.JsonObject ?: return element
        val edge = CutStyleKind.entries.firstOrNull { it.name == str(o["kind"]) }?.slideEdge ?: return o
        val sl = (o["slideIn"] as? kotlinx.serialization.json.JsonObject)
            ?: BomboJson.encodeToJsonElement(SlideInCut.serializer(), SlideInCut()) as kotlinx.serialization.json.JsonObject
        return kotlinx.serialization.json.JsonObject(o + mapOf("kind" to kotlinx.serialization.json.JsonPrimitive(CutStyleKind.legacySubjectSlide),
            "slideIn" to kotlinx.serialization.json.JsonObject(sl + ("from" to kotlinx.serialization.json.JsonPrimitive(edge.name)))))
    }
}

/** The look of a transition. Only `kind` plays. */
@OptIn(kotlinx.serialization.ExperimentalSerializationApi::class)
@kotlinx.serialization.KeepGeneratedSerializer
@Serializable(with = CutStyleSerializer::class)
data class CutStyle(val kind: CutStyleKind, val flash: FlashCut? = null, val shake: ShakeCut? = null,
                    val leak: LeakCut? = null, val glitch: GlitchCut? = null, val flashMask: FlashMaskCut? = null,
                    val invert: InvertCut? = null, val slideIn: SlideInCut? = null) {
    val flashSettings get() = flash ?: FlashCut()
    val shakeSettings get() = shake ?: ShakeCut()
    val leakSettings get() = leak ?: LeakCut()
    val glitchSettings get() = glitch ?: GlitchCut()
    val flashMaskSettings get() = flashMask ?: FlashMaskCut()
    val invertSettings get() = invert ?: InvertCut()
    /** Always going the look's own way. */
    val slideInSettings: SlideInCut get() = (slideIn ?: SlideInCut()).let { s -> kind.slideEdge?.let { s.copy(from = it) } ?: s }

    companion object {
        fun factory(kind: CutStyleKind) = when (kind) {
            CutStyleKind.flash -> CutStyle(kind, flash = FlashCut())
            CutStyleKind.shake -> CutStyle(kind, shake = ShakeCut())
            CutStyleKind.lightLeak -> CutStyle(kind, leak = LeakCut())
            CutStyleKind.glitch -> CutStyle(kind, glitch = GlitchCut())
            CutStyleKind.flashMask -> CutStyle(kind, flashMask = FlashMaskCut())
            CutStyleKind.invertFrame -> CutStyle(kind, invert = InvertCut())
            CutStyleKind.subjectSlideUp, CutStyleKind.subjectSlideDown, CutStyleKind.subjectSlideLeft, CutStyleKind.subjectSlideRight ->
                CutStyle(kind, slideIn = SlideInCut(from = kind.slideEdge!!))
        }
    }
}

object CutStyleCurve {
    fun snappy(p: Double) = bezier(p.coerceIn(0.0, 1.0), 0.7, 0.0, 0.2, 1.0)

    /** How bright a flash is `p` into the transition, peaking (1) at `peak`. */
    fun flash(p: Double, peak: Double): Double {
        val pk = peak.coerceIn(0.1, 0.9)
        return if (p <= pk) snappy(p / pk).pow(2) else (1 - snappy((p - pk) / (1 - pk))).pow(1.6)
    }

    /** The shake's strength: strongest at the cut, gone at both ends. */
    fun shake(p: Double): Double {
        val x = (p.coerceIn(0.0, 1.0) - 0.5) / 0.5
        return maxOf(0.0, if (x < 0) 1 - x * x else (1 - x).pow(2.2))
    }

    fun bezier(x: Double, x1: Double, y1: Double, x2: Double, y2: Double): Double {
        fun cx(t: Double) = 3 * (1 - t) * (1 - t) * t * x1 + 3 * (1 - t) * t * t * x2 + t * t * t
        fun cy(t: Double) = 3 * (1 - t) * (1 - t) * t * y1 + 3 * (1 - t) * t * t * y2 + t * t * t
        var lo = 0.0; var hi = 1.0
        repeat(40) { val m = (lo + hi) / 2; if (cx(m) < x) lo = m else hi = m }
        return cy((lo + hi) / 2)
    }

    /** A number in 0..1 for this seed and slot (iOS CutStyleRenderer.rand, 64-bit wrapping). */
    fun rand(seed: Int, slot: Int): Double {
        var h = ((seed.toLong() * 73_856_093) xor (slot.toLong() * 19_349_663) xor 0x5bd1e995L).toULong()
        h = h xor (h shr 33); h *= 0xff51afd7ed558ccdUL
        h = h xor (h shr 33); h *= 0xc4ceb9fe1a85ec53UL
        h = h xor (h shr 33)
        return (h % 1_000_000UL).toDouble() / 1_000_000
    }

    private fun noise(u: Double, seed: Int, ch: Int): Double {
        val a = sin(u + rand(seed, ch * 3) * 2 * PI)
        val b = sin(u * 2.31 + rand(seed, ch * 3 + 1) * 2 * PI) * 0.5
        val c = sin(u * 5.17 + rand(seed, ch * 3 + 2) * 2 * PI) * 0.25
        return (a + b + c) / 1.75
    }

    data class ShakePose(val dx: Double, val dy: Double, val turn: Double, val zoom: Double)

    /** The shake's move `u` seconds into the transition (iOS CutStyleRenderer.shakePose). */
    fun shakePose(s: ShakeCut, u: Double, length: Double, aspect: Double): ShakePose {
        val env = shake(u / maxOf(length, 1e-3))
        val amp = s.intensity.coerceIn(0.0, 1.0) * env
        if (amp <= 0.0001) return ShakePose(0.0, 0.0, 0.0, 1.0)
        val hz = 6 + s.frequency.coerceIn(0.0, 1.0) * 14
        val reach = 0.06
        val maxTurn = 4 * PI / 180 * s.rotation.coerceIn(0.0, 1.0)
        val a = maxOf(aspect, 1 / maxOf(aspect, 0.01))
        val cover = cos(maxTurn * amp) + a * sin(maxTurn * amp)
        return ShakePose(noise(u * hz, s.seed, 0) * reach * amp, noise(u * hz * 1.07, s.seed, 1) * reach * amp,
                         noise(u * hz * 0.8, s.seed, 2) * maxTurn * amp, (1 + 2 * reach * amp) * cover)
    }

    /** Glitch's chaos: 0 at both ends, 1 at the switch. */
    fun chaos(p: Double) = (1 - abs(p - 0.5) / 0.5).coerceAtLeast(0.0).pow(1.4)
}
