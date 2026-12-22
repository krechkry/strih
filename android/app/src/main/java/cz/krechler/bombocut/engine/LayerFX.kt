// Effects on texts and pictures above the clips (iOS 1.4.1 OverlayRenderer.layer, FXRenderer, DadcamRenderer), drawn on
// the CPU like the rest of TextLayer: the squares, the tape and the camcorder looks on the layer's own picture before it
// is placed (its see-through parts stay see-through), Camera Shake and the held frames in its placement, the shadow under
// it. Video layers get the same effects as GL passes (CompositionBuilder.layerItem). The numbers are the shaders' own.
package cz.krechler.bombocut.engine

import cz.krechler.bombocut.model.steps
import cz.krechler.bombocut.model.shake
import cz.krechler.bombocut.model.first
import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Paint
import cz.krechler.bombocut.model.ClipFX
import cz.krechler.bombocut.model.ClipTransform
import cz.krechler.bombocut.model.DadcamColor
import cz.krechler.bombocut.model.DadcamFX
import cz.krechler.bombocut.model.DadcamLook
import cz.krechler.bombocut.model.DropShadowFX
import cz.krechler.bombocut.model.FXKind
import cz.krechler.bombocut.model.Overlay
import cz.krechler.bombocut.model.ShakeMotion
import cz.krechler.bombocut.model.VHSFX
import kotlin.math.abs
import kotlin.math.cos
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.sin

object LayerFX {
    /** The moment the layer's moves are read at: `t`, or the start of its held frame (Stop Motion, Slow Shutter: the
     *  middle of the open shutter), counted from the layer's own start. */
    fun held(o: Overlay, t: Double): Double = o.shownFXs.steps?.let { o.start + it.held(t - o.start) } ?: t

    /** Camera Shake: the layer shakes where it is (no zoom: its edges show anyway). */
    fun shake(o: Overlay, t: Double): ShakeMotion.Offset? =
        o.shownFXs.shake?.let { ShakeMotion.offset(it, t - o.start) }

    /** How much of the canvas-size frame a video layer fills, so its shadow has room inside the frame. */
    fun pad(o: Overlay): Double = when {
        !o.kind.isVideo -> 1.0
        // room under it for the shadow on the floor (it may fall farther than the frame: then it is cut)
        o.shownFXs.first(FXKind.contactShadow) != null -> 0.5
        o.shownFXs.first(FXKind.dropShadow) != null -> 0.7
        else -> 1.0
    }

    // MARK: On the layer's own picture (straight ARGB, row 0 at the top)

    /** EFF-04: big squares around the middle, each the color of the picture at its middle (a see-through spot stays so). */
    fun mosaic(px: IntArray, w: Int, h: Int, m: Double, average: Boolean = false): IntArray {
        val b = MosaicEffect.block(w, m).toDouble()
        fun cell(v: Int, n: Int) = floor((v + 0.5 - n / 2.0) / b)
        val out = IntArray(px.size)
        // a text's thin strokes: the square's mean (its middle alone would miss most letters)
        val sums = if (average) HashMap<Long, LongArray>() else null
        fun key(x: Int, y: Int) = (cell(x, w).toLong() shl 32) xor (cell(y, h).toLong() and 0xFFFFFFFFL)
        if (sums != null) for (y in 0 until h) for (x in 0 until w) {
            val p = px[y * w + x]; val a = (p ushr 24).toLong()
            val s = sums.getOrPut(key(x, y)) { LongArray(5) }
            s[0] += a; s[1] += a * (p shr 16 and 255); s[2] += a * (p shr 8 and 255); s[3] += a * (p and 255); s[4] += 1L
        }
        for (y in 0 until h) for (x in 0 until w) {
            out[y * w + x] = if (sums != null) {
                val s = sums.getValue(key(x, y))
                if (s[0] == 0L) 0 else ((s[0] / s[4]).toInt() shl 24) or ((s[1] / s[0]).toInt() shl 16) or ((s[2] / s[0]).toInt() shl 8) or (s[3] / s[0]).toInt()
            } else {
                val sx = ((cell(x, w) + 0.5) * b + w / 2.0).toInt().coerceIn(0, w - 1)
                val sy = ((cell(y, h) + 0.5) * b + h / 2.0).toInt().coerceIn(0, h - 1)
                px[sy * w + sx]
            }
        }
        return out
    }

    private fun hash(x: Double, y: Double): Double { val v = sin(x * 127.1 + y * 311.7) * 43758.5453; return v - floor(v) }

    /** EFF-03 (VhsEffect's shader) `t` seconds into the layer; the screen text is drawn over it apart. */
    fun vhs(px: IntArray, w: Int, h: Int, v: VHSFX, t: Double): IntArray {
        val frame = (max(0.0, t) * 30).toInt()
        val k = v.intensity.coerceIn(0.0, 1.0)
        val jit = v.jitter.coerceIn(0.0, 1.0) * k
        val bleed = 0.007 * v.bleed.coerceIn(0.0, 1.0) * k
        val noise = v.noise.coerceIn(0.0, 1.0) * k; val scan = v.scanlines.coerceIn(0.0, 1.0) * k
        val wobble = (Vhs.rand(frame, 1) - 0.5) * 0.004 * jit
        val tears = (0 until (Vhs.rand(frame, 2) * 3.0 * jit + 0.35).toInt().coerceAtMost(3)).map { i ->
            Triple(Vhs.rand(frame, 10 + i), 0.006 + 0.03 * Vhs.rand(frame, 20 + i), (Vhs.rand(frame, 30 + i) - 0.5) * 0.05 * jit) }
        val track = if (v.tracking) v.trackingAmount.coerceIn(0.0, 1.0) * k else 0.0
        val bandY = 0.01 + 0.14 * (0.5 + 0.5 * sin(t * 0.8) * cos(t * 0.31)); val bandH = 0.035 + 0.07 * track
        val rows = DoubleArray(5) { (Vhs.rand(frame, 40 + it) - 0.3) * 0.06 * track }
        val seed = (frame % 997).toDouble()
        val out = IntArray(px.size)
        val tap = DoubleArray(5) { (it - 2) * 0.0011 * k * w }
        for (y in 0 until h) {
            // like the shader: up from the bottom
            val uy = 1 - (y + 0.5) / h
            var shift = wobble
            for ((ty, tb, dx) in tears) if (uy >= ty && uy < ty + tb) shift += dx
            val inBand = track > 0.001 && uy >= bandY && uy < bandY + bandH
            if (inBand) shift += rows[((uy - bandY) / bandH * 5).toInt().coerceIn(0, 4)]
            val pair = max(2.0, h / 240.0)
            val phase = ((y + 0.5) % pair) / pair
            val line = if (scan > 0.001) { val s = ((abs(phase * 2 - 1) - 0.3) / 0.4).coerceIn(0.0, 1.0); val dark = 1 - 0.45 * scan; dark + (1 - dark) * s * s * (3 - 2 * s) } else 1.0
            fun at(x: Double) = px[y * w + x.toInt().coerceIn(0, w - 1)]
            for (x in 0 until w) {
                val a0 = px[y * w + x] ushr 24
                if (a0 == 0) continue
                val sx = x + 0.5 + shift * w
                var r = 0.0; var g = 0.0; var b = 0.0
                for (d in tap) { val p = at(sx + d); r += p shr 16 and 255; g += p shr 8 and 255; b += p and 255 }
                r /= 1275.0; g /= 1275.0; b /= 1275.0
                if (bleed > 0) {
                    var red = 0; var blue = 0
                    for (i in 0 until 4) {
                        red = max(red, at(sx - bleed * w * (1 + i * 0.5)) shr 16 and 255)
                        blue = max(blue, at(sx + bleed * w * (0.5 + i * 0.3)) and 255)
                    }
                    r = max(r, red / 255.0 * 0.95); b = max(b, blue / 255.0 * 0.9)
                }
                if (noise > 0.001) {
                    val cell = max(1.0, h / 400.0)
                    val n = 0.2 + 0.6 * hash(floor(sx / 2.5 / cell) + seed * 0.37, floor(y / cell) + seed * 0.73)
                    val m = min(1.0, noise * 0.6)
                    fun over(c: Double): Double { val o = if (c < 0.5) 2 * c * n else 1 - 2 * (1 - c) * (1 - n); return c + (o - c) * m }
                    r = over(r); g = over(g); b = over(b)
                }
                if (inBand) {
                    val s = hash(floor(sx / w * 18) + 7 + seed, floor(y / max(1.0, h / 300.0)))
                    val streak = ((s - (0.88 - 0.1 * track)) / max(0.12 + 0.1 * track, 0.002)).coerceIn(0.0, 1.0) * 0.9 * track
                    r = 1 - (1 - r) * (1 - streak); g = 1 - (1 - g) * (1 - streak); b = 1 - (1 - b) * (1 - streak)
                }
                out[y * w + x] = argb(a0, r * line, g * line, b * line)
            }
        }
        return out
    }

    /** EFF-05 (DadcamEffect's shader) on a picture already shrunk to the camcorder's lines; its noise comes apart. */
    fun dadcam(px: IntArray, w: Int, h: Int, d: DadcamFX): IntArray {
        val k = d.strength.coerceIn(0.0, 1.0)
        val (black, white) = DadcamLook.clip(k)
        val unit = min(w, h) / 480.0
        val warm = d.color == DadcamColor.warm
        val n = w * h
        val cr = FloatArray(n); val cg = FloatArray(n); val cb = FloatArray(n); val hot = FloatArray(n)
        val gain = 1 / (white - black)
        for (i in 0 until n) {
            val p = px[i]
            val r = (p shr 16 and 255) / 255.0; val g = (p shr 8 and 255) / 255.0; val b = (p and 255) / 255.0
            val l = 0.2126 * r + 0.7152 * g + 0.0722 * b
            hot[i] = (((l - 0.985) / 0.015).coerceIn(0.0, 1.0) * (p ushr 24) / 255).toFloat()
            val s = 1 + 0.08 * k
            cr[i] = (((l + (r - l) * s) - black) * gain).coerceIn(0.0, 1.0).toFloat()
            cg[i] = (((l + (g - l) * s) * (if (warm) 1 - 0.01 * k else 1.0) - black) * gain).coerceIn(0.0, 1.0).toFloat()
            cb[i] = (((l + (b - l) * s) * (if (warm) 1 - 0.07 * k else 1.0) - black) * gain).coerceIn(0.0, 1.0).toFloat()
        }
        fun at(c: FloatArray, x: Double, y: Double): Float = c[y.toInt().coerceIn(0, h - 1) * w + x.toInt().coerceIn(0, w - 1)]
        // a small light, not a big bright area: how much of the surroundings is blown out too
        val point = FloatArray(n)
        val reach = 20 * unit
        for (y in 0 until h) for (x in 0 until w) {
            val v = hot[y * w + x]; if (v <= 0f) continue
            val crowd = (at(hot, x + reach, y + reach) + at(hot, x - reach, y - reach) + at(hot, x + reach, y - reach) + at(hot, x - reach, y + reach)) / 4
            point[y * w + x] = v * (1 - ((crowd - 0.22f) * 5).coerceIn(0f, 1f))
        }
        val b = max(1.0, 2 * unit * k); val sharp = 2.2 * d.sharpen.coerceIn(0.0, 1.0) * k
        val sides = listOf(cr, cg, cb).map { c ->
            FloatArray(n) { i ->
                val x = (i % w).toDouble(); val y = (i / w).toDouble()
                val soft = (at(c, x + b, y) + at(c, x - b, y) + at(c, x, y + b) + at(c, x, y - b)) / 4
                val m = (c[i] + soft) / 2
                (m + (m - soft) * sharp).coerceIn(0.0, 1.0).toFloat()
            }
        }
        val glow = 0.8 * d.glow.coerceIn(0.0, 1.0) * k; val stars = d.stars.coerceIn(0.0, 1.0) * k; val dirt = d.dirt.coerceIn(0.0, 1.0) * k
        val ring = (0 until 8).map { val a = it * 0.7854 + 0.39; cos(a) * max(1.0, 3.5 * unit) to sin(a) * max(1.0, 3.5 * unit) }
        val raw = listOf(cr, cg, cb)
        val out = IntArray(n)
        val lit = DoubleArray(3)
        val c = DoubleArray(3)
        for (i in 0 until n) {
            val a = px[i] ushr 24
            if (a == 0) continue
            val x = (i % w).toDouble(); val y = (i / w).toDouble()
            for (j in 0..2) {
                c[j] = sides[j][i].toDouble()
                if (glow > 0.001) {
                    var blur = c[j] * 0.2
                    for ((dx, dy) in ring) blur += at(raw[j], x + dx, y + dy) * 0.07 + at(raw[j], x + 2 * dx, y + 2 * dy) * 0.03
                    c[j] += (max(c[j], blur) - c[j]) * glow
                }
            }
            if (stars > 0.001) {
                var sx = 0f; var sy = 0f
                for (q in 1..4) {
                    val dx = 16 * unit * q / 4; val dy = 26 * unit * q / 4
                    sx += at(point, x + dx, y) + at(point, x - dx, y); sy += at(point, x, y + dy) + at(point, x, y - dy)
                }
                val add = (sx / 9 * 2.2 + sy / 9 * 2.8) * stars
                for (j in 0..2) c[j] += add
            }
            if (dirt > 0.001) {
                for (j in 0..2) lit[j] = (at(raw[j], w * 0.3, h * 0.7) + at(raw[j], w * 0.7, h * 0.3) + c[j] * 2) / 4
                val overall = (((lit[0] + lit[1] + lit[2]) / 3 - 0.6) * 1.4).coerceIn(0.0, 1.0)
                val u = x / h; val v = 1 - y / h
                val s = ((value(u * 3, v * 3) * 0.7 + value(u * 9, v * 9) * 0.3 - 0.55) / 0.35).coerceIn(0.0, 1.0)
                for (j in 0..2) c[j] += lit[j] * (s * s * (3 - 2 * s) * 0.8 + 0.18) * overall * dirt * 0.3
            }
            // colors a pixel off toward the edges
            val ex = (x / w - 0.5) * 1.5 * k; val ey = (y / h - 0.5) * 1.5 * k
            c[0] += (at(cr, x + ex, y + ey) - c[0]) * 0.6; c[2] += (at(cb, x - ex, y - ey) - c[2]) * 0.6
            out[i] = argb(a, c[0], c[1], c[2])
        }
        return out
    }

    /** Dadcam's fine noise, pattern `seed` (a new one 30 times a second, a few take turns). */
    fun dadcamNoise(px: IntArray, w: Int, strength: Double, seed: Int): IntArray = IntArray(px.size) { i ->
        val p = px[i]
        val n = (hash((i % w).toDouble() + seed * 17, (i / w).toDouble() + seed * 31) - 0.5) * 0.027 * strength.coerceIn(0.0, 1.0)
        argb(p ushr 24, (p shr 16 and 255) / 255.0 + n, (p shr 8 and 255) / 255.0 + n, (p and 255) / 255.0 + n)
    }

    private fun value(x: Double, y: Double): Double {
        val ix = floor(x); val iy = floor(y)
        var fx = x - ix; var fy = y - iy
        fx = fx * fx * (3 - 2 * fx); fy = fy * fy * (3 - 2 * fy)
        val a = hash(ix, iy); val b = hash(ix + 1, iy); val c = hash(ix, iy + 1); val d = hash(ix + 1, iy + 1)
        return a + (b - a) * fx + (c - a) * fy + (a - b - c + d) * fx * fy
    }

    private fun argb(a: Int, r: Double, g: Double, b: Double): Int {
        fun c(v: Double) = (v.coerceIn(0.0, 1.0) * 255 + 0.5).toInt()
        return (a shl 24) or (c(r) shl 16) or (c(g) shl 8) or c(b)
    }

    // MARK: Bitmaps

    private val kept = HashMap<Triple<Bitmap, ClipFX, Int>, Bitmap>()
    private val shrunk = HashMap<Pair<Bitmap, Int>, Bitmap>()
    private val shadows = HashMap<Triple<Bitmap, Int, Int>, Bitmap>()

    /** Which of its frames an effect is on at `t` (0: it stands still): part of TextLayer's key, so it redraws in time. */
    fun frame(o: Overlay, t: Double): Int = frame(o.shownFXs, o.start, t)

    /** The same for effects `fxs` that start at `start` (a Stack of layers' effects on its group, iOS 1.5 24). */
    fun frame(fxs: List<ClipFX>, start: Double, t: Double): Int {
        val kinds = fxs.map { it.kind }
        return when {
            FXKind.vhs in kinds || FXKind.lowQuality in kinds && fxs.first(FXKind.lowQuality)!!.lowQualitySettings.noise > 0.01 ->
                (max(0.0, t - start) * 30).toInt()
            FXKind.dadcam in kinds -> PictureFX.grainPattern(t)
            else -> 0
        }
    }

    private inline fun mapped(src: Bitmap, f: (IntArray, Int, Int) -> IntArray): Bitmap {
        val w = src.width; val h = src.height
        val px = IntArray(w * h); src.getPixels(px, 0, w, 0, 0, w, h)
        return Bitmap.createBitmap(f(px, w, h), w, h, Bitmap.Config.ARGB_8888)
    }

    /** The picture with at most `lines` on its short side. */
    private fun small(src: Bitmap, lines: Int): Bitmap = shrunk.getOrPut(src to lines) {
        if (shrunk.size > 6) shrunk.clear()
        val k = min(1.0, lines.toDouble() / min(src.width, src.height))
        if (k >= 1) src else Bitmap.createScaledBitmap(src, max(8, (src.width * k).toInt()), max(8, (src.height * k).toInt()), true)
    }

    /** The layer's own picture with the squares, the tape or the camcorder look (other effects: `src` as it is). The
     *  result may have fewer pixels: it is drawn at the same size. */
    @Synchronized
    fun pictures(src: Bitmap, fxs: List<ClipFX>, frame: Int, text: Boolean, canvasShort: Double, keep: (cz.krechler.bombocut.model.SubjectMask.Kind) -> Triple<FloatArray, Int, Int>?): Bitmap =
        fxs.fold(src) { b, fx -> picture(b, fx, frame, text, canvasShort * b.width / maxOf(1, src.width), keep) }

    @Synchronized
    fun picture(src: Bitmap, fx: ClipFX, frame: Int, text: Boolean, canvasShort: Double = minOf(src.width, src.height).toDouble(),
                keep: (cz.krechler.bombocut.model.SubjectMask.Kind) -> Triple<FloatArray, Int, Int>? = { null }): Bitmap = when (fx.kind) {
        FXKind.censor, FXKind.censorBar -> fx.censorRendered?.takeIf { it.coversWhole || it.area.drawn }?.let { c ->
            kept.getOrPut(Triple(src, fx, 0)) {
                if (kept.size > 12) kept.clear()
                CpuFX.censor(if (text) src else small(src, 720), c, text)
            }
        } ?: src
        FXKind.lowQuality -> kept.getOrPut(Triple(src, fx, if (fx.lowQualitySettings.noise > 0.01) frame + 1 else 0)) {
            if (kept.size > 12) kept.clear()
            CpuFX.lowQuality(src, fx.lowQualitySettings, canvasShort, frame)
        }
        FXKind.lensBlur, FXKind.helios -> fx.bokeh?.let { b ->
            val m = b.subject?.let { keep(it.maskKind) }
            kept.getOrPut(Triple(src, fx, if (m != null) -2 else 0)) {
                if (kept.size > 12) kept.clear()
                CpuFX.bokeh(src, b, m?.first, m?.second ?: 1, m?.third ?: 1)
            }
        } ?: src
        FXKind.vhs -> {
            // a new picture every frame: fewer lines than the canvas (a tape has 240)
            val b = mapped(small(src, 400)) { px, w, h -> vhs(px, w, h, fx.vhsSettings, frame / 30.0) }.copy(Bitmap.Config.ARGB_8888, true)
            Canvas(b).let { c -> Vhs.osd(fx.vhsSettings, frame / 30.0, null, b.width, b.height, min(b.width, b.height) / 240f).forEach { VhsFont.draw(c, it) } }
            b
        }
        FXKind.dadcam -> kept.getOrPut(Triple(src, fx, frame + 1)) {
            if (kept.size > 12) kept.clear()
            val d = fx.dadcamSettings
            val still = kept.getOrPut(Triple(src, fx, 0)) { mapped(small(src, d.resolution.lines)) { px, w, h -> dadcam(px, w, h, d) } }
            mapped(still) { px, w, _ -> dadcamNoise(px, w, d.strength, frame) }
        }
        else -> src
    }

    /**
     * EFF-06: the shadow of `b`, drawn `k` times its size and turned by `turn` degrees with its middle at (x, y) of a
     * w x h canvas; it falls the same way however the layer is turned, sized to the layer (iOS), under it.
     */
    @Synchronized
    fun shadow(c: Canvas, b: Bitmap, s: DropShadowFX, x: Float, y: Float, k: Float, turn: Float, flipX: Boolean, flipY: Boolean, w: Int, h: Int, alpha: Float) {
        val side = min(b.width, b.height) * k / min(w, h)
        val (dx, dy, sigma) = s.geometry(w.toDouble(), h.toDouble(), side.toDouble())
        // worked out on a small copy: it is blurred anyway
        val f = min(1f, 320f / max(b.width, b.height))
        val r = (min(sigma, 200.0) / max(k, 1e-3f) * f / 0.577).toFloat()
        val off = IntArray(2)
        val shape = shadows.getOrPut(Triple(b, (r * 8).toInt(), 0)) {
            if (shadows.size > 12) shadows.clear()
            val sm = if (f < 1) Bitmap.createScaledBitmap(b, max(1, (b.width * f).toInt()), max(1, (b.height * f).toInt()), true) else b
            sm.extractAlpha(if (r > 0.3f) Paint().apply { maskFilter = BlurMaskFilter(r, BlurMaskFilter.Blur.NORMAL) } else null, off)
        }
        val p = Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.rgb((s.color.r * 255).toInt(), (s.color.g * 255).toInt(), (s.color.b * 255).toInt())
            this.alpha = (s.opacity.coerceIn(0.0, 1.0) * s.color.a.coerceIn(0.0, 1.0) * alpha * 255).toInt()
        }
        c.save()
        c.translate(x + dx.toFloat(), y + dy.toFloat())
        c.rotate(turn)
        c.scale(k / f * (if (flipX) -1 else 1), k / f * (if (flipY) -1 else 1))
        c.drawBitmap(shape, -shape.width / 2f, -shape.height / 2f, p)
        c.restore()
    }

    private val floors = HashMap<Bitmap, Pair<Int, Int>?>()

    /** The lowest and highest rows of `b` that show (iOS ContactFloor threshold), row 0 at the top. */
    private fun span(b: Bitmap): Pair<Int, Int>? = floors.getOrPut(b) {
        if (floors.size > 16) floors.clear()
        val w = b.width; val h = b.height
        val row = IntArray(w)
        var lo = -1; var hi = -1
        for (y in 0 until h) {
            b.getPixels(row, 0, w, 0, y, w, 1)
            if (row.any { (it ushr 24) >= 102 }) { if (hi < 0) hi = y; lo = y }
        }
        if (lo < 0) null else hi to lo
    }

    /**
     * iOS 1.5 07 Contact Shadow under a text or picture: its shape flipped down at its lowest row (or laid back),
     * squashed and leaned, black, fading and softer toward the far end. Drawn in the layer's own frame (it turns with
     * the layer; iOS works on the turned shape), `k` its size on the canvas, centered at (x, y).
     */
    @Synchronized
    fun contact(c: Canvas, b: Bitmap, s: cz.krechler.bombocut.model.ContactShadowFX, x: Float, y: Float, k: Float, turn: Float,
                flipX: Boolean, flipY: Boolean, w: Int, h: Int, alpha: Float) {
        val (top, bottom) = span(b) ?: return
        val floorY = bottom + 1f - b.height / 2f
        val height = (bottom + 1 - top).toFloat()
        if (height < 1 || s.opacity <= 0.001) return
        val stretch = s.stretch.toFloat()
        val ky = if (s.behind) stretch else -stretch
        val kx = (-s.lean * stretch).toFloat()
        val far = floorY + (if (s.behind) -1 else 1) * height * stretch
        val radius = (s.radius(height * k.toDouble(), minOf(w, h).toDouble()) / maxOf(k, 1e-3f)).toFloat()
        val m = android.graphics.Matrix().apply { setValues(floatArrayOf(1f, kx, -kx * floorY, 0f, ky, floorY - ky * floorY, 0f, 0f, 1f)) }
        c.save()
        c.translate(x, y); c.rotate(turn)
        c.scale(k * (if (flipX) -1 else 1), k * (if (flipY) -1 else 1))
        val layer = c.saveLayer(null, null)
        val off = IntArray(2)
        val shape = b.extractAlpha(if (radius * 0.6f > 0.3f) Paint().apply { maskFilter = BlurMaskFilter(minOf(radius * 0.6f, 120f), BlurMaskFilter.Blur.NORMAL) } else null, off)
        c.save()
        c.concat(m)
        // only what is above the floor casts (a soft edge below it would flip up into the object)
        c.clipRect(-b.width.toFloat(), -b.height / 2f + top - radius, b.width.toFloat(), floorY)
        c.drawBitmap(shape, -b.width / 2f + off[0], -b.height / 2f + off[1], Paint(Paint.FILTER_BITMAP_FLAG or Paint.ANTI_ALIAS_FLAG).apply {
            color = android.graphics.Color.BLACK
            this.alpha = (s.opacity.coerceIn(0.0, 1.0) * alpha * 255).toInt()
        })
        c.restore()
        // fading toward the far end
        val keep = (1 - s.fade.coerceIn(0.0, 1.0)).toFloat()
        c.drawRect(-b.width * 2f, -b.height * 2f, b.width * 2f, b.height * 3f, Paint().apply {
            xfermode = android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.DST_IN)
            shader = android.graphics.LinearGradient(0f, floorY, 0f, far, android.graphics.Color.WHITE,
                android.graphics.Color.argb((keep * 255).toInt(), 255, 255, 255), android.graphics.Shader.TileMode.CLAMP)
        })
        c.restoreToCount(layer)
        c.restore()
        shape.recycle()
    }

    /** Where the layer is across the long exposure of Slow Shutter (timeline times), one when nothing is smeared. */
    fun shutter(o: Overlay, t: Double, live: Boolean, pose: (Double) -> ClipTransform): List<Double> {
        val steps = o.shownFXs.steps?.takeIf { it.open > 0.0001 } ?: return listOf(held(o, t))
        val times = steps.shutterTimes(t - o.start, if (live) 8 else 16).map { o.start + it }
        val first = pose(times[0])
        return if (times.all { pose(it) == first }) listOf(held(o, t)) else times
    }
}
