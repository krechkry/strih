// Text layers and captions over the picture (iOS: OverlayRenderer text + CaptionRenderer in FrameCompositor),
// as one Media3 BitmapOverlay the size of the canvas, used by the preview and the export alike. The frame is
// drawn again only when what shows changes (a new line, a layer coming in, a keyframe or an animation moving).
// Pictures are drawn too (fit, keyframes, animations); video layers play in the compositor. Pinned (Track) layers move with their point
// (PinPath). Not yet: crop / mask / effects on pictures.
@file:OptIn(androidx.media3.common.util.UnstableApi::class)
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.steps
import cz.krechler.bombocut.model.shake
import cz.krechler.bombocut.model.ShakeMotion
import cz.krechler.bombocut.model.first
import cz.krechler.bombocut.model.shownPose
import cz.krechler.bombocut.model.drawnPose
import cz.krechler.bombocut.model.stack
import cz.krechler.bombocut.model.stackCut
import cz.krechler.bombocut.model.stackFlip
import cz.krechler.bombocut.model.layerAnim

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.PorterDuff
import androidx.media3.effect.BitmapOverlay
import androidx.media3.effect.OverlayEffect
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import com.google.common.collect.ImmutableList
import kotlin.math.pow

/** The project the preview's text layer reads, so editing a text or a caption doesn't rebuild the composition. */
object LiveLayers { @Volatile var project: Project? = null }

/**
 * `only`: just this one text or picture (a layer with a blend mode, drawn by BlendLayer); otherwise everything
 * except such layers.
 */
class TextLayer(private val fixed: Project, private val w: Int, private val h: Int, private val live: Boolean,
                private val only: java.util.UUID? = null) : BitmapOverlay() {
    /** Goes up each time the frame is drawn again (BlendLayer uploads it only then). */
    var version = 0
        private set
    private val project: Project get() = if (live) LiveLayers.project ?: fixed else fixed
    private val frame: Bitmap = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
    private var drawn: String? = null
    /** Text blocks by text + style (they don't change while the project is the same). */
    private val blocks = HashMap<Triple<String, CaptionStyle, String>, Bitmap?>()

    private data class Piece(val key: String, val text: String, val style: CaptionStyle, val wrap: Boolean,
                             val cx: Float, val cy: Float, val scale: Float, val rotation: Float, val alpha: Float,
                             /** A picture layer: its file and the share of the canvas it fits in at scale 1. */
                             val file: String? = null, val base: Pair<Double, Double>? = null,
                             /** A picture's chroma key, before its look (iOS KeyRenderer), and Show matte. */
                             val chroma: cz.krechler.bombocut.model.ChromaKey? = null, val matte: Boolean = false,
                             /** A picture's own crop (iOS OverlayRenderer), after its look and cut-out. */
                             val crop: cz.krechler.bombocut.model.CropRect? = null,
                             /** The Crop panel is open on it: what the crop leaves out stays, faint. */
                             val ghost: Boolean = false,
                             /** A Bombo sticker: its id, color and which of its pictures (Stickers.step). */
                             val sticker: Triple<String, cz.krechler.bombocut.model.RGBA, Int>? = null,
                             /** An animated GIF picture: the moment of it shown (ms since the layer starts). */
                             val gifMs: Int? = null, val gifLoop: Double? = null,
                             /** The layer's effects in order, which of their frames, and where it is across a long exposure (LayerFX). */
                             val effects: List<cz.krechler.bombocut.model.ClipFX> = emptyList(), val effectFrame: Int = 0, val smear: List<Piece> = emptyList(),
                             /** A picture's own Adjust and filter (iOS OverlayLook). */
                             val look: Pair<cz.krechler.bombocut.model.Effects, cz.krechler.bombocut.model.LookFilter?>? = null,
                             /** Behind subject: hidden where the clip's subject is (iOS draws it under the subject). */
                             val behind: Boolean = false,
                             /** A picture's Cut-out (Mask): only the subject stays. */
                             val mask: cz.krechler.bombocut.model.SubjectMask? = null,
                             /** Captions' per-word state: spoken word, words shown, letters typed (iOS CaptionRenderer). */
                             val active: Int? = null, val visibleWords: Int? = null, val typed: Double? = null,
                             /** Bounce / Pop words: the word moving on its own and its phase (0..1, in steps). */
                             val fx: Pair<Int, Double>? = null,
                             /** Stacked emphasis marks, Box karaoke's slide, VHS retro's noise frame (iOS 27). */
                             val marks: List<Boolean?> = emptyList(), val slide: Pair<Int, Double>? = null, val vhsFrame: Int? = null,
                             /** Word colors run on along the whole track: words in the lines before this one. */
                             val wordOffset: Int = 0,
                             /** One of a Stack's layers: the Stack's look and filter on top of its own (iOS draws a
                             *  Stack's layers on its picture, then the Stack's look). */
                             val outer: Pair<cz.krechler.bombocut.model.Effects, cz.krechler.bombocut.model.LookFilter?>? = null,
                             /** One of a Stack's layers: the Stack's crop and where the Stack sits (iOS crops the
                              *  Stack's picture with its layers on it). */
                             val cut: Pair<cz.krechler.bombocut.model.CropRect, cz.krechler.bombocut.model.ClipTransform>? = null,
                             /** In a Stack whose crop mirrors: drawn flipped across / up and down (iOS mirrors the
                              *  Stack's picture with its layers on it). */
                             val flipX: Boolean = false, val flipY: Boolean = false,
                             /** A picture with grain: which of the grain patterns shows now (-1: no grain). */
                             val grain: Int = -1,
                             /** A layer of a Stack of layers only with effects (iOS 1.5 24): drawn with the Stack's
                              *  other layers on one sheet, the Stack's effects on that (its id, and the effects'
                              *  frame and shake for the signature). */
                             val group: java.util.UUID? = null, val groupKey: String = "",
                             /** Word rise: the words still on their way up, each with its own phase (in steps). */
                             val rise: Map<Int, Double> = emptyMap()) {
        val state: String get() = "$active|$visibleWords|$typed|${fx?.first}|${fx?.second}|$wordOffset|${marks.hashCode()}|${slide?.first}|${slide?.second}|$vhsFrame|${rise.toSortedMap()}"
    }

    /** What shows at timeline time t, top layer last. */
    private fun pieces(t: Double): List<Piece> {
        val project = this.project
        val out = mutableListOf<Piece>()
        // captions under the text layers (iOS draws them first)
        project.captionTracks.forEachIndexed { k, caps ->
            if (only != null || caps.isOff) return@forEachIndexed
            val cue = caps.cue(t)?.takeIf { it.disabled != true } ?: return@forEachIndexed
            val st = caps.style
            val local = t - cue.start
            val inT = minOf(1.0, local / 0.18); val outT = minOf(1.0, (cue.end - t) / 0.12)
            var alpha = 1.0; var scale = 1.0; var dy = 0.0
            when (st.anim) {
                CaptionAnim.fade, CaptionAnim.highlight, CaptionAnim.typewriter, CaptionAnim.bounce -> alpha = minOf(inT, outT)
                CaptionAnim.pop -> {
                    val p = minOf(1.0, local / 0.22)
                    scale = if (p < 0.6) 0.55 + (p / 0.6) * 0.6 else 1.15 - ((p - 0.6) / 0.4) * 0.15
                    alpha = minOf(1.0, local / 0.08)
                }
                CaptionAnim.slide -> {
                    val p = 1 - (1 - inT).pow(3)
                    dy = h * 0.035 * (1 - p)
                    alpha = minOf(p, outT)
                }
                CaptionAnim.words, CaptionAnim.popWords, CaptionAnim.popRows, CaptionAnim.wordRise, CaptionAnim.none -> {}
            }
            if (alpha <= 0.004) return@forEachIndexed
            val spoken = cue.words.indexOfLast { it.start <= t }
            val dur = maxOf(cue.end - cue.start, 0.01)
            val typed = if (st.anim == CaptionAnim.typewriter)
                Math.round(minOf(1.0, local / maxOf(minOf(dur * 0.7, 1.6), 0.2)) * 40) / 40.0 else null
            // one word moving on its own: Bounce (the spoken word jumps), Pop words (the newest word pops in),
            // Highlight with a word box (box and word pop onto the spoken word)
            var fx: Pair<Int, Double>? = null
            val boxPop = st.anim == CaptionAnim.highlight && st.wordBox == true && st.wordBoxSlide != true
            val marks = cue.words.map { it.big }
            // Pop rows: the row of the spoken word and the ones before it (Stacked emphasis: its rows, else the lines)
            val starts = if (st.anim == CaptionAnim.popRows) TextRenderer.rowStarts(cue.text, marks, st) else emptyList()
            val row = starts.indexOfLast { it <= maxOf(0, spoken) }.coerceAtLeast(0)
            if (st.anim == CaptionAnim.popRows && st.stacked == true) {
                // Stacked emphasis: the newest row pops in (fx counts rows here, not words)
                val since = t - (cue.words.getOrNull(starts.getOrElse(row) { 0 })?.start ?: cue.start)
                if (since >= 0 && since < TextRenderer.popTime) {
                    fx = row to (minOf(TextRenderer.fxSteps - 1, (since / TextRenderer.popTime * TextRenderer.fxSteps).toInt()) + 0.5) / TextRenderer.fxSteps
                }
            } else if (st.anim == CaptionAnim.bounce || st.anim == CaptionAnim.popWords || boxPop) {
                val since = t - (if (spoken >= 0 && spoken < cue.words.size) cue.words[spoken].start else cue.start)
                val length = if (st.anim == CaptionAnim.bounce) TextRenderer.bounceTime else if (boxPop) TextRenderer.boxPopTime else TextRenderer.popTime
                if (since >= 0 && since < length) {
                    val step = minOf(TextRenderer.fxSteps - 1, (since / length * TextRenderer.fxSteps).toInt())
                    fx = maxOf(0, spoken) to (step + 0.5) / TextRenderer.fxSteps
                }
            }
            // Box karaoke: the word box slides over from the word before
            var slide: Pair<Int, Double>? = null
            if (st.anim == CaptionAnim.highlight && st.wordBox == true && st.wordBoxSlide == true && spoken >= 1 && spoken < cue.words.size) {
                val since = t - cue.words[spoken].start
                if (since >= 0 && since < TextRenderer.slideTime)
                    slide = (spoken - 1) to (minOf(TextRenderer.fxSteps - 1, (since / TextRenderer.slideTime * TextRenderer.fxSteps).toInt()) + 1.0) / TextRenderer.fxSteps
            }
            // Word rise: the words still on their way up, each with its own step along the rise (iOS CaptionRenderer)
            val rise = HashMap<Int, Double>()
            if (st.anim == CaptionAnim.wordRise && st.stacked != true) {
                fun step(since: Double) = (minOf(TextRenderer.riseSteps - 1, (since / TextRenderer.riseTime * TextRenderer.riseSteps).toInt()) + 0.5) / TextRenderer.riseSteps
                if (cue.words.isEmpty()) {
                    // no word timings: the whole line rises at once, word by word drawn the same
                    val n = cue.text.split(' ', '\n').count { it.isNotEmpty() }
                    val since = t - cue.start
                    if (since >= 0 && since < TextRenderer.riseTime) for (i in 0 until n) rise[i] = step(since)
                } else {
                    for (i in 0..maxOf(0, spoken)) {
                        if (i >= cue.words.size) break
                        // the first word shows from the caption's start (like Word by word), the rest when said
                        val since = t - (if (i == 0) minOf(cue.start, cue.words[0].start) else cue.words[i].start)
                        if (since >= 0 && since < TextRenderer.riseTime) rise[i] = step(since)
                    }
                }
            }
            val vhs = st.vhs == true
            val jitter = if (vhs) TextRenderer.vhsJitter(t, st.size * minOf(w, h)) else 0.0
            // word colors and spoken word colors run on along the whole track
            var offset = 0
            if (st.wordColors != null || st.activeColors != null) {
                val ci = caps.cues.indexOfFirst { it.id == cue.id }
                for (j in 0 until maxOf(ci, 0)) offset += caps.cues[j].words.size
            }
            out.add(Piece("c$k|${cue.id}", cue.text, st, false, (w / 2 + st.x * w + jitter).toFloat(), (h * st.y + dy).toFloat(),
                          scale.toFloat(), Math.toDegrees(st.rotation).toFloat(), alpha.toFloat(),
                          active = if (TextRenderer.tracksSpoken(st)) maxOf(0, spoken) else null,
                          visibleWords = if (st.anim == CaptionAnim.words || st.anim == CaptionAnim.popWords || (st.anim == CaptionAnim.wordRise && cue.words.isNotEmpty())) maxOf(1, spoken + 1)
                                         else if (st.anim == CaptionAnim.popRows) starts.getOrElse(row + 1) { Int.MAX_VALUE } else null,
                          typed = typed, fx = fx, wordOffset = offset, behind = st.behindSubject,
                          marks = marks, slide = slide, vhsFrame = if (vhs) kotlin.math.floor(t * 15).toInt() else null, rise = rise))
        }
        for (o in project.overlays) {
            val pic = o.kind as? OverlayKind.Image
            // video layers play as their own compositor inputs (CompositionBuilder.layerSequence)
            val text = (o.kind as? OverlayKind.Text)?.text
            // a Bombo sticker (iOS 1.5 05): drawn at its own moment, like a picture
            val sticker = (o.kind as? OverlayKind.Unknown)?.let { Stickers.parse(it.raw) }
            if (text == null && pic == null && sticker == null || o.isOff) continue
            if (if (only != null) o.id != only else o.blend != cz.krechler.bombocut.model.BlendMode.normal) continue
            if (t < o.start - 1e-4 || t >= o.end) continue
            // Stop Motion / Slow Shutter: its moves read at the held moment; Camera Shake on top, where it is
            val u = LayerFX.held(o, t)
            val (tr, opacity) = project.drawnPose(o, u)
            val a = project.layerAnim(o, u)
            val shake = LayerFX.shake(o, t)
            val alpha = opacity * a.opacity
            if (alpha <= 0.004) continue
            // a Stack's layer: the Stack's colors, filter and (pictures) film effects too
            val st = project.stack(ofLayer = o.id)?.let { s -> project.stackTime(s)?.let { (a, _) -> s.look(maxOf(0.0, t - a)).effects to s.filter } }
                ?.takeIf { (e, f) -> e.hasColor || e.hasCanvasFX || f != null }
            out.add(Piece("o${o.id}", text ?: "", o.style, true, (w / 2 + (tr.x + a.dx + (shake?.x ?: 0.0)) * w).toFloat(), (h / 2 + (tr.y + a.dy + (shake?.y ?: 0.0)) * h).toFloat(),
                          (tr.scale * a.scale).toFloat(), Math.toDegrees(tr.rotation + (shake?.rotation ?: 0.0)).toFloat(), alpha.toFloat(),
                          effects = o.shownFXs, effectFrame = LayerFX.frame(o, t),
                          file = pic?.file, look = if (pic != null) o.effects to o.filter else if (o.isText && o.effects.hasColor) o.effects to null else null,
                          chroma = if (pic != null) KeyView.key(o.key, live) else null, matte = pic != null && KeyView.showMatte(o.id, live),
                          crop = if (pic != null) o.cropAt(t)?.takeIf { !it.isEmpty } else null, ghost = pic != null && KeyView.ghost(o.id, live) > 0,
                          mask = if (pic != null) o.mask?.takeIf { SubjectMasks.track(o.maskSource) != null } else null,
                          behind = o.behindSubject,
                          base = if (pic != null || sticker != null) o.baseFraction(w.toDouble() / h) else null, outer = st,
                          sticker = sticker?.let { (id, c) -> Triple(id, c, Stickers.step(id, t - o.start)) },
                          // an animated GIF (iOS 1.5 05): its frame at the layer's own time, 30 steps a second
                          gifMs = pic?.file?.takeIf { Gifs.animated(it) }?.let { (Math.floor(maxOf(0.0, t - o.start) * o.speed * 30) * 1000 / 30).toInt() },
                          gifLoop = o.loop,
                          cut = project.stackCut(o, t),
                          group = groupOf(o), groupKey = groupOf(o)?.let { groupKey(it, t) } ?: "").let { pc ->
                val (fx, fy) = project.stackFlip(o, t)
                // its grain moves (iOS draws a new grain every frame)
                val grainy = pic != null && (cz.krechler.bombocut.model.FilterEffects.effects(o.effects, o.filter).grain > 0 ||
                    st?.let { (e, f) -> cz.krechler.bombocut.model.FilterEffects.effects(e, f).grain > 0 } == true)
                val placed = pc.copy(flipX = fx, flipY = fy, grain = if (grainy) PictureFX.grainPattern(t) else -1)
                // Slow Shutter: its own moves smeared across the long exposure (only when something moves)
                val times = LayerFX.shutter(o, t, live) { v -> project.drawnPose(o, v).first.let { p -> val q = project.layerAnim(o, v); p.copy(x = p.x + q.dx, y = p.y + q.dy, scale = p.scale * q.scale) } }
                if (times.size < 2) placed else placed.copy(smear = times.map { v ->
                    val (p, op) = project.drawnPose(o, v); val q = project.layerAnim(o, v)
                    placed.copy(cx = (w / 2 + (p.x + q.dx) * w).toFloat(), cy = (h / 2 + (p.y + q.dy) * h).toFloat(), scale = (p.scale * q.scale).toFloat(),
                                rotation = Math.toDegrees(p.rotation).toFloat(), alpha = (op * q.opacity).toFloat())
                })
            })
        }
        return out
    }

    private val pictures = HashMap<String, Bitmap?>()
    /** Pictures with their look, made once per look. */
    private val looks = HashMap<Triple<String, cz.krechler.bombocut.model.Effects, cz.krechler.bombocut.model.LookFilter?>, Bitmap>()

    /** A picture layer's file, at most 2400 px on its long side (iOS keeps big photos manageable the same way). */
    private fun picture(file: String): Bitmap? = pictures.getOrPut(file) {
        runCatching {
            val f = cz.krechler.bombocut.model.Paths.mediaFile(file)
            val o = android.graphics.BitmapFactory.Options().apply { inJustDecodeBounds = true }
            android.graphics.BitmapFactory.decodeFile(f.path, o)
            var sample = 1
            while (maxOf(o.outWidth, o.outHeight) / sample > 2400) sample *= 2
            android.graphics.BitmapFactory.decodeFile(f.path, android.graphics.BitmapFactory.Options().apply { inSampleSize = sample })
        }.getOrNull()
    }

    private val stackTexts = HashMap<Triple<String, cz.krechler.bombocut.model.CaptionStyle, String>, Bitmap>()

    /** A picture's look with one of its grain patterns on top. */
    private val grains = HashMap<Pair<Any, Int>, Bitmap>()

    private val crops = HashMap<Triple<String, Any?, cz.krechler.bombocut.model.CropRect>, Bitmap>()
    private val keys = HashMap<Triple<String, cz.krechler.bombocut.model.ChromaKey, Boolean>, Bitmap>()

    /** The picture with its chroma key, worked out at most 1200 px on its long side (a slider drag stays quick). */
    private fun keyed(src: Bitmap, file: String, k: cz.krechler.bombocut.model.ChromaKey, matte: Boolean): Bitmap = keys.getOrPut(Triple(file, k, matte)) {
        if (keys.size > 8) keys.clear()
        val f = minOf(1.0, 1200.0 / maxOf(src.width, src.height))
        val b = if (f < 1) Bitmap.createScaledBitmap(src, maxOf(1, (src.width * f).toInt()), maxOf(1, (src.height * f).toInt()), true) else src
        val w = b.width; val h = b.height
        val px = IntArray(w * h); b.getPixels(px, 0, w, 0, 0, w, h)
        Bitmap.createBitmap(cz.krechler.bombocut.model.KeyMath.apply(px, w, h, k, matte), w, h, Bitmap.Config.ARGB_8888)
    }

    private val cutouts = HashMap<Triple<String, Any?, cz.krechler.bombocut.model.SubjectMask>, Bitmap>()

    /** The picture with only its subject left: the stored mask refined and stretched over it as its alpha. */
    private fun cutout(src: Bitmap, file: String, m: cz.krechler.bombocut.model.SubjectMask): Bitmap? {
        val t = SubjectMasks.track(SubjectMasks.pictureSource(file, m)) ?: return null
        val mask = cz.krechler.bombocut.model.MaskMath.refine(t.frame(0), t.w, t.h, m)
        val w = src.width; val h = src.height
        val full = cz.krechler.bombocut.model.MaskMath.resize(mask, t.w, t.h, w, h)
        val px = IntArray(w * h)
        src.getPixels(px, 0, w, 0, 0, w, h)
        for (i in px.indices) {
            val a = ((px[i] ushr 24) * full[i] + 0.5f).toInt().coerceIn(0, 255)
            px[i] = (a shl 24) or (px[i] and 0xFFFFFF)
        }
        return Bitmap.createBitmap(px, w, h, Bitmap.Config.ARGB_8888)
    }

    /** The piece's picture with its effect on its own picture (the squares, the tape, the camcorder). */
    private val stickers = HashMap<Triple<String, cz.krechler.bombocut.model.RGBA, Int>, Bitmap>()

    private fun block(p: Piece): Bitmap? = plain(p)?.let { b ->
        if (p.effects.isEmpty()) return@let b
        // the canvas's short side in the picture's own pixels (Low Quality measures its blocks on the canvas)
        val fit0 = p.base?.let { (bw, bh) -> minOf(bw * w / b.width, bh * h / b.height) } ?: 1.0
        val short = minOf(w, h) / maxOf(fit0, 1e-3)
        LayerFX.pictures(b, p.effects, p.effectFrame, text = p.file == null, canvasShort = short) { kind ->
            p.file?.let { f -> SubjectMasks.track(SubjectMasks.pictureSource(f, cz.krechler.bombocut.model.SubjectMask(kind))) }
                ?.let { t -> Triple(t.frame(0), t.w, t.h) }
        }
    }

    private fun plain(p: Piece): Bitmap? {
        p.sticker?.let { (id, c, frame) ->
            if (stickers.size > 24) stickers.clear()
            return stickers.getOrPut(Triple(id, c, frame)) { Stickers.bitmap(id, c, Stickers.moment(id, frame), minOf(1080, (maxOf(w, h) * 0.75).toInt())) ?: return null }
        }
        p.file?.let { f ->
            // an animated GIF: its frame as it is (its look and crop are for still pictures)
            p.gifMs?.let { ms -> Gifs.frame(f, ms, p.gifLoop)?.let { return it } }
            val src = picture(f) ?: return null
            val raw = p.chroma?.let { k -> keyed(src, f, k, p.matte) } ?: src
            val l = p.look
            val ou = p.outer
            // its lens and film effects (its filter's, then its Stack's on top), worked out on the CPU: all but the
            // grain once per look, the grain once per pattern on top
            val fx = l?.let {
                var e = cz.krechler.bombocut.model.FilterEffects.effects(it.first, it.second)
                if (ou != null) e = cz.krechler.bombocut.model.FilterEffects.merged(e, cz.krechler.bombocut.model.FilterEffects.effects(ou.first, ou.second), 1.0)
                e
            }
            val (rest, grainOnly) = fx?.let { PictureFX.split(it) } ?: (null to null)
            val lookKey = l?.let { Triple(f + "|" + p.chroma.hashCode() + p.matte + "|" + ou.hashCode(), it.first, it.second) }
            val base = if (l == null || lookKey == null) raw else looks.getOrPut(lookKey) {
                val colored = LookLut.picture(raw, l.first, l.second, ou?.first, ou?.second) ?: raw
                if (rest?.hasCanvasFX == true) PictureFX.picture(colored, rest) else colored
            }
            val pattern = if (grainOnly != null) maxOf(0, p.grain) else -1
            if (grains.size > 2 * PictureFX.grainPatterns) grains.clear()
            val looked = if (grainOnly == null || lookKey == null) base
                         else grains.getOrPut(lookKey to pattern) { PictureFX.picture(base, grainOnly, seed = pattern) }
            val m = p.mask
            if (cutouts.size > 12) cutouts.clear()
            val cut = if (m == null) looked else cutouts.getOrPut(Triple(f, l to pattern, m)) { cutout(looked, f, m) ?: looked }
            val c = p.crop ?: return cut
            if (crops.size > 8 + PictureFX.grainPatterns) crops.clear()
            return crops.getOrPut(Triple(f, Triple(l to pattern, m, p.chroma to p.ghost), c)) {
                val w = cut.width; val h = cut.height
                val px = IntArray(w * h); cut.getPixels(px, 0, w, 0, 0, w, h)
                Bitmap.createBitmap(cz.krechler.bombocut.model.CropMath.apply(px, w, h, c, if (p.ghost) KeyView.ghost else 0f), w, h, Bitmap.Config.ARGB_8888)
            }
        }
        // typing makes a new block per letter: keep the cache small
        if (blocks.size > 48) blocks.clear()
        val text = blocks.getOrPut(Triple(p.text, p.style, p.state)) {
            TextRenderer.render(p.text, p.style, w, h, p.wrap, p.active, p.visibleWords, p.typed, p.fx, p.wordOffset, p.marks, p.slide, p.vhsFrame, p.rise)
        } ?: return null
        // a text's own Adjust (iOS 1.5: Adjust on a text), and a Stack's text: the Stack's colors and filter on it too
        val own = p.look?.first
        val ou = p.outer
        if (own == null && ou == null) return text
        if (stackTexts.size > 24) stackTexts.clear()
        return stackTexts.getOrPut(Triple(p.text, p.style, p.state + "|" + own.hashCode() + "|" + ou.hashCode())) {
            LookLut.picture(text, own ?: cz.krechler.bombocut.model.Effects(), null, ou?.first, ou?.second) ?: text
        }
    }

    override fun getBitmap(presentationTimeUs: Long): Bitmap {
        val t = presentationTimeUs / 1_000_000.0
        val ps = pieces(t)
        // Behind subject: the subject on the canvas now (a quarter of its size, plenty for the soft edge)
        val subject = if (ps.any { it.behind }) SubjectMasks.onCanvas(project, t, maxOf(1, w / 4), maxOf(1, h / 4)) else null
        // rounded, so a still layer doesn't redraw every frame
        val sig = (subject?.let { "s${Math.round(it.second * 30)}|" } ?: "") + ps.joinToString(";") { "${it.key}|${it.text.hashCode()}|${it.style.hashCode()}|${it.state}|${(it.cx * 2).toInt()}|${(it.cy * 2).toInt()}|${(it.scale * 500).toInt()}|${(it.rotation * 10).toInt()}|${(it.alpha * 255).toInt()}|${it.look.hashCode()}|${it.mask.hashCode()}|${it.chroma.hashCode()}${it.matte}|${it.crop.hashCode()}${it.ghost}|${it.outer.hashCode()}|${cutKey(it.cut)}|${it.flipX}${it.flipY}|${it.grain}|${it.effects.hashCode()}${it.effectFrame}|${it.smear.hashCode()}|${it.sticker}|${it.gifMs}|${it.groupKey}" }
        if (sig == drawn) return frame
        drawn = sig
        version++
        val c = Canvas(frame)
        c.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
        if (subject != null) {
            // what goes behind the subject first, on its own sheet, cut where the subject is
            val sheet = under ?: Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { under = it }
            val uc = Canvas(sheet)
            uc.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
            for (p in ps) if (p.behind) drawCut(uc, p, paint)
            val mw = maxOf(1, w / 4); val mh = maxOf(1, h / 4)
            val px = IntArray(mw * mh) { ((subject.first[it].coerceIn(0f, 1f) * 255).toInt() shl 24) }
            val cut = Bitmap.createBitmap(px, mw, mh, Bitmap.Config.ARGB_8888)
            uc.drawBitmap(cut, null, android.graphics.Rect(0, 0, w, h),
                          Paint(Paint.FILTER_BITMAP_FLAG).apply { xfermode = android.graphics.PorterDuffXfermode(PorterDuff.Mode.DST_OUT) })
            paint.alpha = 255
            c.drawBitmap(sheet, 0f, 0f, paint)
        }
        val groupsDone = HashSet<java.util.UUID>()
        for (p in ps) {
            val g = p.group
            if (g != null) {
                // a Stack of layers: all its layers at once, where the first of them is
                if (groupsDone.add(g)) drawGroup(c, g, ps.filter { it.group == g }, t, paint)
                continue
            }
            if (subject != null && p.behind) continue
            drawCut(c, p, paint)
        }
        return frame
    }

    /** The Stack of layers only that `o` belongs to, when it has effects (iOS 1.5 24). */
    private fun groupOf(o: cz.krechler.bombocut.model.Overlay): java.util.UUID? =
        project.stack(ofLayer = o.id)?.takeIf { it.isLayersOnly && it.shownFXs.isNotEmpty() }?.id

    /** The group's effects and where it is in time: (effects, start). */
    private fun groupFX(id: java.util.UUID): Pair<List<cz.krechler.bombocut.model.ClipFX>, Double>? {
        val st = project.stacks.firstOrNull { it.id == id } ?: return null
        val (a, _) = project.stackTime(st) ?: return null
        return st.shownFXs to a
    }

    /** What changes the group's picture over time: its effects, their frame and its shake (rounded like the rest). */
    private fun groupKey(id: java.util.UUID, t: Double): String {
        val (fxs, a) = groupFX(id) ?: return ""
        val sh = fxs.shake?.let { ShakeMotion.offset(it, t - a) }
        return "g${fxs.hashCode()}|${LayerFX.frame(fxs, a, t)}|${sh?.let { "${(it.x * 2000).toInt()},${(it.y * 2000).toInt()},${(it.rotation * 2000).toInt()}" } ?: ""}"
    }

    /** A Stack of layers only (iOS 1.5 24 OverlayRenderer): its layers drawn together on a see-through sheet, the
     *  Stack's effects on that sheet as one picture (looks, lens, shadows), shaken as a whole, then onto the canvas. */
    private fun drawGroup(c: Canvas, id: java.util.UUID, pieces: List<Piece>, t: Double, paint: Paint) {
        val (fxs, a) = groupFX(id) ?: return pieces.forEach { drawCut(c, it, paint) }
        // a new sheet each time: the effects keep what they made by the picture they got
        val sheet = Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888)
        val sc = Canvas(sheet)
        for (p in pieces) drawCut(sc, p, Paint(paint))
        val looks = fxs.filter { it.kind != cz.krechler.bombocut.model.FXKind.cameraShake &&
                                 it.kind != cz.krechler.bombocut.model.FXKind.dropShadow && it.kind != cz.krechler.bombocut.model.FXKind.contactShadow }
        val done = if (looks.isEmpty()) sheet else LayerFX.pictures(sheet, looks, LayerFX.frame(fxs, a, t), text = false, canvasShort = minOf(w, h).toDouble()) { null }
        val sh = fxs.shake?.let { ShakeMotion.offset(it, t - a) }
        val cx = (w / 2 + (sh?.x ?: 0.0) * w).toFloat(); val cy = (h / 2 + (sh?.y ?: 0.0) * h).toFloat()
        val turn = Math.toDegrees(sh?.rotation ?: 0.0).toFloat()
        // an effect may hand back fewer pixels: the same size on the canvas
        val k = w.toFloat() / done.width
        fxs.first(cz.krechler.bombocut.model.FXKind.contactShadow)?.let { cs ->
            LayerFX.contact(c, done, cs.contactSettings, cx, cy, k, turn, false, false, w, h, 1f) }
        fxs.first(cz.krechler.bombocut.model.FXKind.dropShadow)?.let { s ->
            LayerFX.shadow(c, done, s.shadowSettings, cx, cy, k, turn, false, false, w, h, 1f) }
        val p0 = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
        c.save()
        c.translate(cx, cy); c.rotate(turn); c.scale(k, k)
        c.drawBitmap(done, -done.width / 2f, -done.height / 2f, p0)
        c.restore()
    }

    private var under: Bitmap? = null
    private var cutSheet: Bitmap? = null
    private val cutMasks = HashMap<String, Bitmap>()

    /** The Stack crop's key, rounded like the rest of the signature (a still Stack doesn't redraw). */
    private fun cutKey(cut: Pair<cz.krechler.bombocut.model.CropRect, cz.krechler.bombocut.model.ClipTransform>?): String {
        val (c, s) = cut ?: return ""
        return "${c.hashCode()}|${(s.x * 500).toInt()}|${(s.y * 500).toInt()}|${(s.scale * 500).toInt()}|${(s.rotation * 500).toInt()}"
    }

    /** A piece, and a Stack layer cut by the Stack's crop: drawn on its own sheet, the crop's mask (a quarter of the
     *  canvas, smoothed when stretched) keeps what stays, then onto the canvas. */
    private fun drawCut(c: Canvas, p: Piece, paint: Paint) {
        val cut = p.cut ?: return draw(c, p, paint)
        val sheet = cutSheet ?: Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { cutSheet = it }
        val sc = Canvas(sheet)
        sc.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
        draw(sc, p, paint)
        val key = cutKey(cut)
        if (cutMasks.size > 6 && key !in cutMasks) cutMasks.clear()
        val mask = cutMasks.getOrPut(key) {
            val mw = maxOf(1, w / 4); val mh = maxOf(1, h / 4)
            val k = cz.krechler.bombocut.model.StackLayers.cutMask(cut.first, cut.second, mw, mh)
            Bitmap.createBitmap(IntArray(mw * mh) { (k[it].coerceIn(0f, 1f) * 255).toInt() shl 24 }, mw, mh, Bitmap.Config.ARGB_8888)
        }
        sc.drawBitmap(mask, null, android.graphics.Rect(0, 0, w, h),
                      Paint(Paint.FILTER_BITMAP_FLAG).apply { xfermode = android.graphics.PorterDuffXfermode(PorterDuff.Mode.DST_IN) })
        val a = paint.alpha
        paint.alpha = 255
        c.drawBitmap(sheet, 0f, 0f, paint)
        paint.alpha = a
    }

    private var smearSheet: Bitmap? = null

    private fun draw(c: Canvas, p: Piece, paint: Paint) {
        if (p.smear.isNotEmpty()) {
            // Slow Shutter: the moments of the exposure added up, each its share
            val sheet = smearSheet ?: Bitmap.createBitmap(w, h, Bitmap.Config.ARGB_8888).also { smearSheet = it }
            val sc = Canvas(sheet)
            sc.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
            val add = Paint(paint).apply { xfermode = android.graphics.PorterDuffXfermode(PorterDuff.Mode.ADD) }
            for (q in p.smear) draw(sc, q.copy(alpha = q.alpha / p.smear.size, smear = emptyList()), add)
            paint.alpha = 255
            c.drawBitmap(sheet, 0f, 0f, paint)
            return
        }
        run {
            val raw = plain(p) ?: return
            val b = block(p) ?: return
            paint.alpha = (p.alpha * 255).toInt().coerceIn(0, 255)
            // a picture fits its share of the canvas (Overlay.baseFraction); text is drawn at the canvas' own size
            val fit0 = p.base?.let { (bw, bh) -> minOf(bw * w / raw.width, bh * h / raw.height).toFloat() } ?: 1f
            // an effect may hand back fewer pixels: the same size on the canvas
            val grow = raw.width.toFloat() / b.width
            val fit = fit0 * grow
            p.effects.firstOrNull { it.kind == cz.krechler.bombocut.model.FXKind.contactShadow }?.let { cs ->
                LayerFX.contact(c, b, cs.contactSettings, p.cx, p.cy, p.scale * fit, p.rotation, p.flipX, p.flipY, w, h, p.alpha) }
            p.effects.firstOrNull { it.kind == cz.krechler.bombocut.model.FXKind.dropShadow }?.let { sh ->
                LayerFX.shadow(c, b, sh.shadowSettings, p.cx, p.cy, p.scale * fit, p.rotation, p.flipX, p.flipY, w, h, p.alpha) }
            c.save()
            c.translate(p.cx, p.cy)
            c.rotate(p.rotation)
            c.scale(p.scale * fit * (if (p.flipX) -1 else 1), p.scale * fit * (if (p.flipY) -1 else 1))
            c.drawBitmap(b, -b.width / 2f, -b.height / 2f, paint)
            c.restore()
        }
    }

    companion object {
        /** The layer as an effect, or null when the project has no text and no captions. */
        fun hasAny(project: Project): Boolean =
            project.captionTracks.any { it.cues.isNotEmpty() } ||
                project.overlays.any { it.kind !is OverlayKind.Adjustment && it.kind !is OverlayKind.Video && it.blend == cz.krechler.bombocut.model.BlendMode.normal }

        /** `live`: the preview, reading LiveLayers; export takes the project as it is. */
        fun effect(project: Project, w: Int, h: Int, live: Boolean = false): OverlayEffect? {
            if (!hasAny(project)) return null
            return OverlayEffect(ImmutableList.of<androidx.media3.effect.TextureOverlay>(TextLayer(project, w, h, live)))
        }
    }
}
