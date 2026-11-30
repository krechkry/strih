// What the layers look like at one moment (iOS OverlayRenderer.draw + CaptionRenderer in FrameCompositor.complete):
// the project's layers bottom to top, in its list order, then the captions over everything. Texts and pictures are
// drawn with Canvas into canvas-size bitmaps; neighbours that just lie on top of each other (Normal, no look) share
// one bitmap, a layer with its own blend mode or look gets its own. Video layers are a tile of the compositor's frame
// (CompositionBuilder). LayerCompositor then mixes the steps onto the clips on the GPU. A bitmap is drawn again
// only when what shows on it changes (a new line, a layer coming in, a keyframe or an animation moving).
// A picture's Effects (iOS 1.4 OverlayRenderer): Mosaic on its own pixels, VHS in one GL pass on its own picture
// (PictureFX, read back to a bitmap), Camera Shake moves where it sits and its motion blur is the picture drawn at
// a few moments of the shutter (a running average, like a clip's samples).
// Not yet: per-word animations of texts, pinned (tracked) layers, subject masks (Mask), adjustment layers.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.PorterDuff
import cz.krechler.bombocut.model.Affine
import cz.krechler.bombocut.model.BlendMode
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.CropRect
import cz.krechler.bombocut.model.CropShape
import cz.krechler.bombocut.model.Effects
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.LayerPlacement
import cz.krechler.bombocut.model.LookFilter
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.OverlayKind
import cz.krechler.bombocut.model.Project
import cz.krechler.bombocut.model.effectsAt
import cz.krechler.bombocut.model.ShakeMotion
import cz.krechler.bombocut.model.shutterTimes
import java.util.UUID
import kotlin.math.floor
import kotlin.math.pow

/** The project the preview's layers read, so editing a text or a caption doesn't rebuild the composition. */
object LiveLayers { @Volatile var project: Project? = null }

class LayerPainter(private val fixed: Project, private val w: Int, private val h: Int, private val live: Boolean) {
    private val project: Project get() = if (live) LiveLayers.project ?: fixed else fixed

    /** Text blocks by text + style + per-word state (they don't change while the project is the same). */
    private val blocks = HashMap<Triple<String, CaptionStyle, String>, Bitmap?>()
    private val pictures = HashMap<String, Bitmap?>()
    private val cropped = HashMap<Pair<String, CropRect>, Bitmap?>()

    /** One thing to draw on a bitmap: a text, a caption line or a picture, and where. */
    data class Piece(val key: String, val text: String, val style: CaptionStyle, val wrap: Boolean, val alpha: Float,
                     /** A layer: the overlay and its shown transform (texts and pictures, LayerPlacement). */
                     val overlay: Overlay? = null, val tr: ClipTransform? = null,
                     /** A caption: its middle, scale and turn (iOS CaptionRenderer). */
                     val cx: Float = 0f, val cy: Float = 0f, val scale: Float = 1f, val rotation: Float = 0f,
                     /** Captions' per-word state: spoken word, words shown, letters typed (iOS CaptionRenderer). */
                     val active: Int? = null, val visibleWords: Int? = null, val typed: Double? = null,
                     /** A layer of a Stack (iOS 1.4): the Stack's placement on top of its own (canvas pixels). */
                     val stack: cz.krechler.bombocut.model.Affine? = null,
                     /** A layer: seconds into it (a picture's Effects move with it). */
                     val own: Double = 0.0) {
        val file: String? get() = (overlay?.kind as? OverlayKind.Image)?.file
        /** A picture's effect (iOS 1.4: pictures and videos take one, texts don't). */
        val fx: ClipFX? get() = overlay?.takeIf { it.kind is OverlayKind.Image }?.fx
        /** What makes the bitmap different, rounded so a still layer doesn't redraw every frame. */
        val sig: String get() {
            val t = tr
            val place = if (t != null) "${r(t.x, 2000)}|${r(t.y, 2000)}|${r(t.scale, 1000)}|${r(t.rotation, 1000)}|${r(t.stretchX, 1000)}|${r(t.stretchY, 1000)}|${r(t.anchorX, 1000)}|${r(t.anchorY, 1000)}|${overlay?.crop.hashCode()}|${overlay?.desqueeze}"
                        else "${(cx * 2).toInt()}|${(cy * 2).toInt()}|${(scale * 500).toInt()}|${(rotation * 10).toInt()}"
            val st = stack?.let { "${r(it.a, 1000)}|${r(it.b, 1000)}|${r(it.tx, 2)}|${r(it.ty, 2)}" } ?: ""
            // an effect that moves (VHS, a shake) draws again every frame (30 a second, like the shaders)
            val e = fx?.let { f ->
                val moves = f.kind == FXKind.vhs || (f.kind == FXKind.cameraShake && f.shakeSettings.intensity > 0.001)
                "${f.hashCode()}|${if (moves) floor(own * 30).toInt() else 0}|${LiveEdit.dragging}"
            } ?: ""
            return "$key|${text.hashCode()}|${style.hashCode()}|$active|$visibleWords|$typed|$place|$st|${(alpha * 255).toInt()}|$e"
        }
        private fun r(v: Double, k: Int) = Math.round(v * k)
    }

    /** Layers of Stacks (iOS 1.4), worked out again when the project changes. */
    private var membersOf: Project? = null
    private var members: Map<UUID, StackSpan> = emptyMap()

    /**
     * One step of the mix, bottom to top: `tile` >= 0 is a video layer's tile, else `pieces` on a bitmap.
     * `opacity`: a video layer's (bitmaps carry theirs in their pixels); `look`: Adjust and filter of a picture.
     */
    data class Step(val pieces: List<Piece>, val tile: Int, val mode: BlendMode, val opacity: Double,
                    val look: Pair<Effects, LookFilter?>?) {
        val sig: String get() = pieces.joinToString(";") { it.sig }
    }

    /** The steps at timeline time t. `tileOf`: the video layers that have a tile (the rest wait for a rebuild). */
    fun plan(t: Double, tileOf: Map<UUID, Int>): List<Step> {
        val project = this.project
        if (membersOf !== project) { members = StackSpan.members(project); membersOf = project }
        val out = mutableListOf<Step>()
        val run = mutableListOf<Piece>()
        fun flush() { if (run.isNotEmpty()) { out.add(Step(run.toList(), -1, BlendMode.normal, 1.0, null)); run.clear() } }
        for (o in project.overlays) {
            // disabled: keeps its place on the timeline, isn't drawn (iOS OverlayRenderer)
            if (o.isOff || o.kind is OverlayKind.Adjustment) continue
            if (t < o.start - 1e-4 || t >= o.end) continue
            val (tr, opacity0) = LayerPlacement.shown(o, t)
            // a layer of a Stack: the Stack's placement and opacity go on top while it plays
            val stacked = members[o.id]?.place(t, w.toDouble(), h.toDouble())
            val opacity = opacity0 * (stacked?.second ?: 1.0)
            if (opacity <= 0.004) continue
            if (o.kind is OverlayKind.Video) {
                val tile = tileOf[o.id] ?: continue
                flush()
                out.add(Step(emptyList(), tile, o.blend, opacity.coerceIn(0.0, 1.0), null))
                continue
            }
            val text = (o.kind as? OverlayKind.Text)?.text ?: ""
            val p = Piece("o${o.id}", text, o.style, true, opacity.toFloat(), overlay = o, tr = tr, stack = stacked?.first,
                          own = maxOf(0.0, t - o.start))
            // its own colors (iOS OverlayRenderer.look: Adjust on texts and pictures, a filter on pictures)
            val look = LookColor.colorPart(o.effectsAt(t)) to (if (o.kind is OverlayKind.Image) LookColor.colorFilter(o.filter) else null)
            val looked = LookColor.changes(look.first, look.second)
            if (o.blend == BlendMode.normal && !looked) { run.add(p); continue }
            flush()
            out.add(Step(listOf(p), -1, o.blend, 1.0, if (looked) look else null))
        }
        flush()
        captions(t).takeIf { it.isNotEmpty() }?.let { out.add(Step(it, -1, BlendMode.normal, 1.0, null)) }
        return out
    }

    /** The caption lines at t, over everything (iOS draws them after the overlays). */
    private fun captions(t: Double): List<Piece> {
        val out = mutableListOf<Piece>()
        project.captionTracks.forEachIndexed { k, caps ->
            // a track or a line switched off keeps its place but isn't drawn (iOS CaptionRenderer.overlay)
            if (caps.isOff) return@forEachIndexed
            val cue = caps.cue(t) ?: return@forEachIndexed
            if (cue.disabled == true) return@forEachIndexed
            val st = caps.style
            val local = t - cue.start
            val inT = minOf(1.0, local / 0.18); val outT = minOf(1.0, (cue.end - t) / 0.12)
            var alpha = 1.0; var scale = 1.0; var dy = 0.0
            when (st.anim) {
                CaptionAnim.fade, CaptionAnim.highlight, CaptionAnim.typewriter -> alpha = minOf(inT, outT)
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
                CaptionAnim.words, CaptionAnim.none -> {}
            }
            if (alpha <= 0.004) return@forEachIndexed
            val spoken = cue.words.indexOfLast { it.start <= t }
            val dur = maxOf(cue.end - cue.start, 0.01)
            val typed = if (st.anim == CaptionAnim.typewriter)
                Math.round(minOf(1.0, local / maxOf(minOf(dur * 0.7, 1.6), 0.2)) * 40) / 40.0 else null
            out.add(Piece("c$k|${cue.id}", cue.text, st, false, alpha.toFloat(),
                          cx = (w / 2 + st.x * w).toFloat(), cy = (h * st.y + dy).toFloat(),
                          scale = scale.toFloat(), rotation = Math.toDegrees(st.rotation).toFloat(),
                          active = if (st.anim == CaptionAnim.highlight) maxOf(0, spoken) else null,
                          visibleWords = if (st.anim == CaptionAnim.words) maxOf(1, spoken + 1) else null,
                          typed = typed))
        }
        return out
    }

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

    /** The picture with its crop cut out (made once per crop): see-through where the crop takes it away. */
    private fun croppedPicture(file: String, crop: CropRect?): Bitmap? {
        val pic = picture(file) ?: return null
        if (crop == null || crop.keepsAll) return pic
        if (cropped.size > 8) cropped.clear()
        return cropped.getOrPut(file to crop) {
            val pw = pic.width; val ph = pic.height
            val shape = CropShape(crop, pw.toDouble(), ph.toDouble())
            val px = IntArray(pw * ph)
            val src = if (pic.config == Bitmap.Config.ARGB_8888) pic else pic.copy(Bitmap.Config.ARGB_8888, false)
            src.getPixels(px, 0, pw, 0, 0, pw, ph)
            for (y in 0 until ph) for (x in 0 until pw) {
                val i = y * pw + x
                val k = shape.alpha(x + 0.5, y + 0.5)
                if (k >= 0.999) continue
                val a = ((px[i] ushr 24) * k).toInt().coerceIn(0, 255)
                px[i] = (a shl 24) or (px[i] and 0xFFFFFF)
            }
            Bitmap.createBitmap(px, pw, ph, Bitmap.Config.ARGB_8888)
        }
    }

    private fun block(p: Piece): Bitmap? {
        p.file?.let { return croppedPicture(it, p.overlay?.crop) }
        // typing makes a new block per letter: keep the cache small
        if (blocks.size > 48) blocks.clear()
        return blocks.getOrPut(Triple(p.text, p.style, "${p.active}|${p.visibleWords}|${p.typed}")) {
            TextRenderer.render(p.text, p.style, w, h, p.wrap, p.active, p.visibleWords, p.typed)
        }
    }

    /** Draws the step's pieces onto `frame` (canvas size), from clear. */
    fun paint(step: Step, frame: Bitmap) {
        val c = Canvas(frame)
        c.drawColor(Color.TRANSPARENT, PorterDuff.Mode.CLEAR)
        val paint = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG)
        val m = Matrix()
        for (p in step.pieces) {
            val b = block(p) ?: continue
            paint.alpha = (p.alpha * 255).toInt().coerceIn(0, 255)
            val o = p.overlay
            val tr = p.tr
            if (o != null && tr != null) {
                val fx = p.fx
                // Mosaic and VHS on the picture's own pixels (VHS comes back upside down: drawn flipped)
                val (pic, flipped) = fx?.let { pictureFX.apply(p.file ?: "", o.crop, b, it, p.own) } ?: (b to false)
                val shake = fx?.takeIf { it.kind == FXKind.cameraShake }?.shakeSettings
                val bw = b.width.toDouble(); val bh = b.height.toDouble()
                fun place(u: Double) {
                    val q = if (shake == null) tr else ShakeMotion.offset(shake, u).let { s ->
                        tr.copy(x = tr.x + s.x, y = tr.y + s.y, rotation = tr.rotation + s.rotation,
                                scale = tr.scale * ShakeMotion.zoom(shake, w.toDouble() / h))
                    }
                    // iOS OverlayRenderer.layer: a picture fits its share of the canvas, a text keeps its drawn size
                    val a0: Affine = LayerPlacement.sourceToCanvas(o, q, bw, bh, w.toDouble(), h.toDouble(),
                                                                  natural = o.kind is OverlayKind.Text)
                    val a = p.stack?.let { a0.then(it) } ?: a0
                    m.setValues(floatArrayOf(a.a.toFloat(), a.c.toFloat(), a.tx.toFloat(), a.b.toFloat(), a.d.toFloat(), a.ty.toFloat(), 0f, 0f, 1f))
                    if (pic !== b) m.preScale((bw / pic.width).toFloat(), (bh / pic.height).toFloat())
                    if (flipped) { m.preTranslate(0f, pic.height.toFloat()); m.preScale(1f, -1f) }
                }
                val times = if (shake != null && shake.shutter > 1 && shake.intensity > 0.001)
                    shutterTimes(p.own, shake.shutter, if (live) LiveEdit.previewSamples(3) else ClipPicture.MAX_SAMPLES) else listOf(p.own)
                if (times.size > 1) {
                    // the shutter's moments averaged (each one over the ones before at 1 / k), then the layer's opacity
                    c.saveLayerAlpha(null, paint.alpha)
                    val each = Paint(paint)
                    for ((k, u) in times.withIndex()) {
                        each.alpha = (255.0 / (k + 1)).toInt().coerceIn(1, 255)
                        place(u)
                        c.drawBitmap(pic, m, each)
                    }
                    c.restore()
                } else {
                    place(times[0])
                    c.drawBitmap(pic, m, paint)
                }
            } else {
                c.save()
                c.translate(p.cx, p.cy)
                c.rotate(p.rotation)
                c.scale(p.scale, p.scale)
                c.drawBitmap(b, -b.width / 2f, -b.height / 2f, paint)
                c.restore()
            }
        }
    }

    /** Mosaic and VHS of pictures (made on the GL thread, where paint runs). */
    private val pictureFX = PictureFX()

    /** Lets go of the GL things the pictures' Effects made (on the GL thread). */
    fun release() = pictureFX.release()

    companion object {
        /** Whether the project has anything drawn over the clips (texts, pictures, captions). */
        fun hasAny(project: Project): Boolean =
            project.captionTracks.any { it.cues.isNotEmpty() } || project.overlays.any { it.kind !is OverlayKind.Adjustment && it.kind !is OverlayKind.Video }
    }
}
