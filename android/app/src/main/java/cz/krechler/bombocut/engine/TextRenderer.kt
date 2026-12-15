// Ported from Bombocut/Engine/CaptionRenderer.swift (iOS ad3827a): the text block of a caption line or a text
// layer, drawn with Android's Canvas instead of Core Text. Same measures: size from the canvas' short side,
// 88 % of the width at most, padding, box per line, outline (outside only or centered) and a soft shadow.
// Per word too: Highlight (the spoken word lit), Word by word, Typewriter. The fonts that come with the app
// (FontCatalog, fontName + fontWeight) draw from their files; without one the nearest built-in look.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import android.graphics.BlurMaskFilter
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.Paint
import android.graphics.RectF
import android.graphics.Typeface
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionFont
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.RGBA
import kotlin.math.abs
import kotlin.math.ceil
import kotlin.math.cos
import kotlin.math.max
import kotlin.math.sin

object TextRenderer {
    private fun argb(c: RGBA, alpha: Double = c.a): Int = Color.argb(
        (alpha.coerceIn(0.0, 1.0) * 255).toInt(), (c.r.coerceIn(0.0, 1.0) * 255).toInt(),
        (c.g.coerceIn(0.0, 1.0) * 255).toInt(), (c.b.coerceIn(0.0, 1.0) * 255).toInt())

    /** The nearest Android face to each iOS caption font. */
    fun typeface(f: CaptionFont): Typeface = when (f) {
        CaptionFont.heavy -> Typeface.create(Typeface.DEFAULT, 800, false)
        CaptionFont.rounded -> Typeface.create(Typeface.DEFAULT, 900, false)
        CaptionFont.condensed -> Typeface.create(Typeface.create("sans-serif-condensed", Typeface.BOLD), 900, false)
        CaptionFont.avenir -> Typeface.create(Typeface.DEFAULT, 800, false)
        CaptionFont.futura -> Typeface.create(Typeface.DEFAULT, 700, false)
        CaptionFont.serif -> Typeface.create(Typeface.SERIF, 700, false)
        CaptionFont.typewriter -> Typeface.create(Typeface.MONOSPACE, 700, false)
        CaptionFont.mono -> Typeface.create(Typeface.MONOSPACE, 700, false)
    }

    /** The style's typeface: its app font (fontName, fontWeight) when there is one, else the built-in look. */
    fun typeface(style: CaptionStyle): Typeface = Fonts.typeface(style.fontName, style.fontWeight) ?: typeface(style.font)

    /** How far a moving word is lifted (fraction of the font size) and how big it is, at phase 0..1 (iOS wordFx). */
    fun wordFx(anim: CaptionAnim, p: Double): Pair<Double, Double> = when (anim) {
        CaptionAnim.bounce -> { val s = sin(Math.PI * p.coerceIn(0.0, 1.0)); (0.22 * s) to (1 + 0.16 * s) }
        // the word box and its word pop: quick growth past full size, then a smooth settle
        CaptionAnim.highlight -> {
            val q = p.coerceIn(0.0, 1.0)
            if (q < 0.4) { val a = q / 0.4; 0.0 to (0.78 + 0.36 * (1 - (1 - a) * (1 - a))) }
            else { val b = (q - 0.4) / 0.6; 0.0 to (1.14 - 0.14 * b * b * (3 - 2 * b)) }
        }
        CaptionAnim.popWords -> 0.0 to (if (p < 0.6) 0.5 + (p / 0.6) * 0.65 else 1.15 - ((p - 0.6) / 0.4) * 0.15)
        else -> 0.0 to 1.0
    }

    /** How long a moving word moves (iOS bounceTime, popTime, boxPopTime) and in how many drawn steps (fxSteps). */
    const val bounceTime = 0.3
    const val popTime = 0.24
    const val boxPopTime = 0.26
    const val fxSteps = 12
    /** The second font (Mixed font) is drawn a little bigger: serif italics look small next to a sans. */
    const val mixScale = 1.18f
    /** Room a tight box (Cinematic 2) leaves around the letters, fractions of the font size. */
    const val tightPadX = 0.18f
    const val tightPadY = 0.1f

    /** Word rise: how long a word takes to rise into place, and in how many steps (the pictures are cached per step). */
    const val riseTime = 0.6
    const val riseSteps = 36

    /**
     * Word rise's curve (0..1 over the rise, 0..1 out): a very fast start that settles softly into place, like a strong
     * ease out in DaVinci (iOS CaptionRenderer.riseEase, 1:1).
     */
    fun riseEase(u: Double): Double {
        val x = u.coerceIn(0.0, 1.0)
        val k = 30.0
        return (1 - 1 / (1 + k * x)) / (1 - 1 / (1 + k))
    }

    /** How long the Box karaoke box takes to slide to the next word. */
    const val slideTime = 0.16
    /** Stacked emphasis: the small words' size (of the big ones) and weight, how far the rows step sideways. */
    const val stackSmallScale = 0.38f
    const val stackSmallWeight = 500.0
    const val stackStagger = 0.45f

    /** The spoken word counts for more than Highlight: its own color (Brainrot). Mixed font keeps its second font on a
     *  fixed word (iOS 27). */
    fun tracksSpoken(style: CaptionStyle) = style.anim == CaptionAnim.highlight || style.activeColors?.isNotEmpty() == true

    /** The first word of every row: Stacked emphasis rows, else the caption's lines (iOS rowStarts). */
    fun rowStarts(text: String, marks: List<Boolean?>, style: CaptionStyle): List<Int> {
        if (style.stacked == true) {
            val words = text.split(' ', '\n').filter { it.isNotEmpty() }
            val m = if (marks.size == words.size) marks else emptyList()
            return CaptionStyle.stackRows(CaptionStyle.bigWords(words, m)).map { it.first() }
        }
        val out = mutableListOf<Int>(); var n = 0
        for (line in text.split("\n")) { val c = line.split(" ").count { it.isNotEmpty() }; if (c > 0) { out += n; n += c } }
        return out.ifEmpty { listOf(0) }
    }

    /** VHS retro's sideways jitter at time t, in pixels: a tiny wobble, now and then a bigger kick (iOS vhsJitter). */
    fun vhsJitter(t: Double, fontSize: Double): Double {
        val b = kotlin.math.floor(t * 15).toLong()
        var z = b.toULong() + 0x9E3779B97F4A7C15uL
        z = (z xor (z shr 30)) * 0xBF58476D1CE4E5B9uL
        z = (z xor (z shr 27)) * 0x94D049BB133111EBuL
        z = z xor (z shr 31)
        val u = (z % 2001uL).toDouble() / 1000 - 1
        val kick = if (z % 9uL == 0uL) 0.045 else 0.01
        return u * kick * fontSize
    }

    /** Words never break: a line longer than `maxWidth` goes on the next row at a space (Swift: wrapped). */
    fun wrapped(line: String, maxWidth: Float, width: (String) -> Float): List<String> {
        val words = line.split(" ").filter { it.isNotEmpty() }
        if (words.isEmpty()) return emptyList()
        val out = mutableListOf<String>()
        var current = ""
        for (w in words) {
            val next = if (current.isEmpty()) w else "$current $w"
            if (current.isEmpty() || width(next) <= maxWidth) current = next else { out.add(current); current = w }
        }
        out.add(current)
        return out
    }

    /**
     * The text block for a canvas of `cw` x `ch` pixels, or null for no text. `wrap`: text layers wrap at spaces
     * (only a word wider than the box shrinks the text); caption lines shrink to fit their widest line.
     * Per word (iOS attributed runs): word colors, the spoken word's color or highlight, its box (with a soft shadow,
     * popping with it), the second font (Mixed font: the spoken word, or the longest one where none is), words not
     * spoken yet or letters not typed yet left out (they keep their place, the picture keeps its size).
     */
    fun render(text: String, style: CaptionStyle, cw: Int, ch: Int, wrap: Boolean,
               active: Int? = null, visibleWords: Int? = null, visibleFraction: Double? = null,
               fx: Pair<Int, Double>? = null, wordOffset: Int = 0,
               /** Stacked emphasis: the words you made big / small. */
               marks: List<Boolean?> = emptyList(),
               /** Box karaoke: the box on its way from word `first`, `second` of the way (0..1). */
               slide: Pair<Int, Double>? = null,
               /** VHS retro: which of its noise frames (15 a second); null: none drawn. */
               vhsFrame: Int? = null,
               /** Word rise: the words still rising and how far along (0..1). */
               rise: Map<Int, Double> = emptyMap()): Bitmap? {
        val out = if (style.stacked == true && !wrap) stacked(text, style, cw, ch, marks, visibleWords, if (style.anim == CaptionAnim.popRows) fx else null)
                  else lines(text, style, cw, ch, wrap, active, visibleWords, visibleFraction, fx, wordOffset, slide, rise)
        if (out == null || style.vhs != true) return out
        return vhsLook(out, vhsFrame ?: 0, style.size * minOf(cw, ch))
    }

    private fun lines(text: String, style: CaptionStyle, cw: Int, ch: Int, wrap: Boolean,
                      active: Int?, visibleWords: Int?, visibleFraction: Double?,
                      fx: Pair<Int, Double>?, wordOffset: Int, slide: Pair<Int, Double>?,
                      rise: Map<Int, Double> = emptyMap()): Bitmap? {
        val short = minOf(cw, ch).toFloat()
        var fontSize = style.size.toFloat() * short
        val maxWidth = cw * 0.88f
        val raw = if (style.caps) text.uppercase() else text
        var lines = raw.split("\n").filter { it.isNotEmpty() }
        if (lines.isEmpty()) return null

        val paint = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = typeface(style)
            textSize = fontSize
            letterSpacing = style.tracking.toFloat()
        }
        // Mixed font: one word of the caption in the second font, a little bigger
        val mixFace = style.mixFontName?.let { Fonts.typeface(it, style.mixFontWeight) }
        val mixPaint = mixFace?.let { f -> Paint(paint).apply { typeface = f; textSize = fontSize * mixScale; letterSpacing = style.tracking.toFloat() / mixScale } }
        fun setSize(size: Float) { fontSize = size; paint.textSize = size; mixPaint?.textSize = size * mixScale }
        fun width(s: String) = paint.measureText(s)
        /** How much wider a word gets in the second font (0 without one). */
        fun mixGrowth(word: String) = mixPaint?.let { it.measureText(word) - width(word) } ?: 0f
        // a word box or a word that grows needs more room between the words than the font's own space
        val wordBox = style.wordBox == true && style.anim == CaptionAnim.highlight
        val spaceRoom = if (wordBox) 0.3f else if (style.anim == CaptionAnim.bounce || style.anim == CaptionAnim.popWords) 0.12f else 0f
        fun words(line: String) = line.split(" ")
        /** A whole line's width with the extra room between words, and room for whichever of its words may be in the
         *  second font (the spoken word moves on, the size must not jump with it). */
        fun lineWidth(line: String): Float {
            val w = width(line) + maxOf(0, words(line).size - 1) * spaceRoom * fontSize
            return if (mixPaint == null) w else w + maxOf(0f, words(line).maxOf { mixGrowth(it) })
        }
        if (wrap) {
            val widest = lines.flatMap { l -> words(l).map { width(it) } }.maxOrNull() ?: 0f
            if (widest > maxWidth) setSize(fontSize * maxWidth / widest)
            lines = lines.flatMap { wrapped(it, maxWidth) { s -> width(s) } }
        } else {
            val widest = lines.maxOf { lineWidth(it) }
            if (widest > maxWidth) setSize(fontSize * maxWidth / widest)
        }
        if (lines.isEmpty()) return null
        val mixAt = if (mixPaint == null) null else CaptionStyle.mixWord(lines.flatMap { words(it) })

        val fm = paint.fontMetrics
        val lineHeight = fm.descent - fm.ascent
        val capRect = android.graphics.Rect().also { paint.getTextBounds("H", 0, 1, it) }
        val capHeight = (-capRect.top).toFloat().takeIf { it > 0 } ?: (-fm.ascent * 0.72f)
        // a tight box (Cinematic 2) hugs each line's letters; the usual one is roomier
        val tight = style.box && style.boxTight == true
        val roomy = style.box && !tight
        // a tight box with its own room (Yellow Box) gets taller rows, so the boxes of two lines stay apart
        val boxPadX = style.boxPadX?.toFloat() ?: tightPadX
        val boxPadY = style.boxPadY?.toFloat() ?: tightPadY
        val padX = if (roomy) fontSize * 0.35f else if (tight) fontSize * boxPadX else fontSize * 0.15f
        val padY = if (roomy) fontSize * 0.12f else if (tight && style.boxPadY != null) (boxPadY + 0.04f) * fontSize else fontSize * 0.05f
        val rowH = lineHeight + padY * 2
        val gap = if (roomy) fontSize * 0.08f else 0f
        val step = max(rowH + gap + (style.lineSpacing.toFloat() - 1) * lineHeight, 0f)
        val kern = style.tracking.toFloat() * fontSize
        val spaceExtra = spaceRoom * fontSize
        val outline = style.strokeWidth.toFloat() * fontSize * 0.09f
        val outlineReach = if (style.strokeOutside) outline else outline / 2

        // where each word sits on its line, in which paint, and the line's width as if it had no second font word
        class Word(val text: String, val index: Int, val x: Float, val w: Float, val mix: Boolean)
        val placed = ArrayList<List<Word>>()
        val plainW = ArrayList<Float>()
        val reach = ArrayList<Float>()
        run {
            var wi = 0
            for (line in lines) {
                val row = ArrayList<Word>()
                var cursor = 0f; var plain = 0f; var r = 0f
                words(line).forEachIndexed { k, word ->
                    if (k > 0) { val sp = width(" ") + spaceExtra; cursor += sp; plain += sp }
                    if (word.isEmpty()) return@forEachIndexed
                    val inMix = mixAt == wi && mixPaint != null
                    val ww = (if (inMix) mixPaint!!.measureText(word) else width(word))
                    row.add(Word(word, wi, cursor, ww, inMix))
                    cursor += ww; plain += width(word)
                    if (mixPaint != null) r = max(r, abs(mixGrowth(word)))
                    wi++
                }
                placed.add(row); plainW.add(plain - if (kern > 0) kern else 0f); reach.add(r)
            }
        }

        val shadowOn = style.shadow && style.shadowOpacity > 0
        val angle = Math.toRadians(style.shadowAngle)
        val sdx = (cos(angle) * style.shadowDistance * fontSize).toFloat()
        val sdy = (sin(angle) * style.shadowDistance * fontSize).toFloat()
        val blur = style.shadowBlur.toFloat() * fontSize
        val shadowReach = if (shadowOn) max(abs(sdx), abs(sdy)) + blur * 1.5f else 0f
        val moves = style.anim == CaptionAnim.bounce || style.anim == CaptionAnim.popWords
        val palette = style.wordColors ?: emptyList()
        val spokenInk = active?.let { style.activeInk(wordOffset + it) }
        val margin = fontSize * (if (moves) 0.35f else if (wordBox) 0.45f else 0.1f) + outlineReach + shadowReach +
            (if (style.rules != null) fontSize * 0.45f else 0f)
        val corner = fontSize * (style.boxRadius ?: 0.22).toFloat()
        val motion = fx?.let { wordFx(style.anim, it.second) } ?: (0.0 to 1.0)

        // room for the second font's word on either side of the centered line: the picture keeps its size while the
        // spoken word moves on, so nothing shifts on the video
        val contentW = (plainW.indices.maxOfOrNull { plainW[it] + reach[it] * 2 } ?: 0f) + padX * 2
        val contentH = rowH + (lines.size - 1) * step
        val bw = ceil(contentW + margin * 2).toInt().coerceAtLeast(1)
        val bh = ceil(contentH + margin * 2).toInt().coerceAtLeast(1)

        // boxes on their own (the spoken word's box casts its own soft shadow, like iOS); the letters (outline,
        // fill) cast the style's shadow
        val boxes = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
        val bc = Canvas(boxes)
        val letters = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
        val c = Canvas(letters)
        val box = Paint(Paint.ANTI_ALIAS_FLAG).apply { color = argb(style.boxColor, style.boxOpacity) }
        fun strokeOf(p: Paint) = Paint(p).apply {
            this.style = Paint.Style.STROKE
            strokeJoin = Paint.Join.ROUND
            strokeCap = Paint.Cap.ROUND
            color = argb(style.stroke)
        }
        val visibleChars = visibleFraction?.let { (lines.joinToString("\n").codePointCount(0, lines.joinToString("\n").length) * it).toInt() }
        var charIndex = 0
        lines.forEachIndexed { i, line ->
            val y = margin + i * step
            // a line with a word in the second font is centered as if it had none: the words already there stay put
            val x = (bw - plainW[i]) / 2
            val baseline = y + padY - fm.ascent
            if (style.box) {
                val r = if (tight) {
                    val b = android.graphics.Rect().also { paint.getTextBounds(line, 0, line.length, it) }
                    val up = max((-b.top).toFloat(), capHeight); val down = max(b.bottom.toFloat(), 0f)
                    val px = boxPadX * fontSize; val py = boxPadY * fontSize
                    RectF(x + b.left - px, baseline - up - py, x + max(b.right.toFloat(), plainW[i]) + px, baseline + down + py)
                } else RectF(x - padX, y, x + plainW[i] + padX, y + rowH)
                bc.drawRoundRect(r, corner, corner, box)
            }
            placed[i].forEachIndexed { k, word ->
                if (k > 0) charIndex += 1
                val wx = x + word.x
                var shown = word.text.length
                visibleChars?.let { vc -> shown = (vc - charIndex).coerceIn(0, word.text.length) }
                if (visibleWords != null && word.index >= visibleWords) shown = 0
                charIndex += word.text.length
                if (shown <= 0) return@forEachIndexed
                val part = word.text.substring(0, shown)
                val base = if (word.mix) mixPaint!! else paint
                var ink = style.text
                if (palette.isNotEmpty()) ink = style.wordInk(wordOffset + word.index)
                if (spokenInk != null && active == word.index) ink = spokenInk
                if (active == word.index && style.anim == CaptionAnim.highlight && !wordBox) ink = style.highlight
                val p = Paint(base).apply { color = argb(ink) }
                val ww = base.measureText(part) - if (kern > 0) kern else 0f
                val moving = fx?.first == word.index
                val cx = wx + ww / 2; val cy = baseline - capHeight / 2
                if (wordBox && active == word.index) {
                    // Box karaoke: on its way over from the word before (a snappy ease out)
                    val from = slide?.let { sl -> placed[i].firstOrNull { it.index == sl.first } }
                    var bx0 = wx; var bx1 = wx + ww
                    if (slide != null && from != null) {
                        val e = (1 - Math.pow(1 - slide.second.coerceIn(0.0, 1.0), 3.0)).toFloat()
                        val f0 = x + from.x; val f1 = x + from.x + from.w - if (kern > 0) kern else 0f
                        bx0 = f0 + (bx0 - f0) * e; bx1 = f1 + (bx1 - f1) * e
                    }
                    // the spoken word's own box, around the letters (capitals sit on the baseline), with a soft
                    // shadow so it reads on any picture; it pops with its word
                    val pad = fontSize * 0.14f
                    val top = baseline - (if (style.caps) capHeight else -fm.ascent) - fontSize * 0.1f
                    val bottom = baseline + (if (style.caps) fontSize * 0.1f else fm.descent + fontSize * 0.02f)
                    val s = if (moving) motion.second.toFloat() else 1f
                    bc.save()
                    bc.translate(cx, cy); bc.scale(s, s); bc.translate(-cx, -cy)
                    val lit = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                        color = argb(style.highlight)
                        // Core Graphics' blur reads as about twice a Gaussian radius
                        setShadowLayer(fontSize * 0.125f, 0f, fontSize * 0.05f, Color.argb(115, 0, 0, 0))
                    }
                    bc.drawRoundRect(RectF(bx0 - pad, top, bx1 + pad, bottom), corner, corner, lit)
                    bc.restore()
                }
                // a word drawn in clear (a hidden color) doesn't rise, it stays as it is (iOS c != .clear)
                val risePhase = rise[word.index]?.takeIf { (p.color ushr 24) != 0 }
                if (risePhase != null) {
                    // Word rise: the word comes up from under an invisible edge just below its line (soft, so it is
                    // revealed, not faded), on a fast-start curve, smeared a little upwards while it moves fast (iOS)
                    val rr = outlineReach + shadowReach
                    // both fonts' reach (Mixed font draws one word bigger, iOS takes the larger of the two)
                    val mfm = mixPaint?.fontMetrics
                    val top = baseline + minOf(fm.ascent, mfm?.ascent ?: fm.ascent) - rr
                    val edge = baseline + maxOf(fm.descent, mfm?.descent ?: fm.descent) + padY + rr
                    val soft = fontSize * 0.22f
                    val travel = edge + soft - top
                    val e = riseEase(risePhase).toFloat()
                    val before = riseEase(risePhase - (1.0 / 60) / riseTime).toFloat()
                    val dy = (1 - e) * travel
                    val smear = minOf(fontSize * 0.4f, (e - before) * travel * 0.6f)
                    val samples = if (smear > 1.5f) minOf(7, (smear / 1.5f).toInt() + 1) else 1
                    val layer = c.saveLayer(0f, 0f, bw.toFloat(), bh.toFloat(), null)
                    for (k in 0 until samples) {
                        // a running average: each copy weighs as much as the ones before it together
                        c.saveLayerAlpha(0f, 0f, bw.toFloat(), bh.toFloat(), (255f / (k + 1)).toInt())
                        c.translate(0f, dy + if (samples > 1) smear * k / (samples - 1) else 0f)
                        if (outline > 0 && style.strokeOutside) c.drawText(part, wx, baseline, strokeOf(base).apply { strokeWidth = outline * 2 })
                        c.drawText(part, wx, baseline, p)
                        if (outline > 0 && !style.strokeOutside) c.drawText(part, wx, baseline, strokeOf(base).apply { strokeWidth = outline })
                        c.restore()
                    }
                    // the mask: everything above the edge stays, below it fades out over `soft`
                    c.drawRect(0f, 0f, bw.toFloat(), bh.toFloat(), Paint().apply {
                        shader = android.graphics.LinearGradient(0f, edge, 0f, edge + soft, Color.WHITE, Color.TRANSPARENT, android.graphics.Shader.TileMode.CLAMP)
                        xfermode = android.graphics.PorterDuffXfermode(android.graphics.PorterDuff.Mode.DST_IN)
                    })
                    c.restoreToCount(layer)
                    return@forEachIndexed
                }
                if (moving) {
                    // the moving word: lifted and scaled around its middle (iOS wordFx)
                    c.save()
                    c.translate(cx, cy - (motion.first * fontSize).toFloat())
                    c.scale(motion.second.toFloat(), motion.second.toFloat())
                    c.translate(-cx, -cy)
                }
                if (outline > 0 && style.strokeOutside) c.drawText(part, wx, baseline, strokeOf(base).apply { strokeWidth = outline * 2 })
                c.drawText(part, wx, baseline, p)
                if (outline > 0 && !style.strokeOutside) c.drawText(part, wx, baseline, strokeOf(base).apply { strokeWidth = outline })
                if (moving) c.restore()
            }
        }

        style.rules?.let { rc ->
            // VHS retro: thin lines above and below the whole caption (they cast the letters' shadow too)
            val reach = (plainW.maxOrNull() ?: 0f) / 2 + fontSize * 0.4f
            val thick = max(1f, fontSize * 0.055f)
            val firstBase = margin + padY - fm.ascent
            val lastBase = margin + (lines.size - 1) * step + padY - fm.ascent
            val top = firstBase - (if (style.caps) capHeight else -fm.ascent) - fontSize * 0.3f - thick
            val bottom = lastBase + (if (style.caps) fontSize * 0.3f else fm.descent + fontSize * 0.15f)
            val rp = Paint().apply { color = argb(rc) }
            c.drawRect(bw / 2f - reach, top, bw / 2f + reach, top + thick, rp)
            c.drawRect(bw / 2f - reach, bottom, bw / 2f + reach, bottom + thick, rp)
        }
        val oc = Canvas(boxes)
        if (shadowOn) {
            val alpha = letters.extractAlpha()
            val shadow = Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = argb(style.shadowColor ?: RGBA.black, style.shadowOpacity)
                // Core Graphics' blur reads as about twice a Gaussian radius
                if (blur > 0.5f) maskFilter = BlurMaskFilter(blur * 0.5f, BlurMaskFilter.Blur.NORMAL)
            }
            oc.drawBitmap(alpha, sdx, sdy, shadow)
            alpha.recycle()
        }
        oc.drawBitmap(letters, 0f, 0f, null)
        letters.recycle()
        return boxes
    }

    /**
     * Stacked emphasis (iOS stackedImage): key words big and heavy on rows of their own, the small words between them
     * on rows of their own, the rows stepping from left to right; a row shows once its first word is said
     * (`visibleWords`), the newest one pops (`rowFx`). Too wide for the frame: everything shrinks together.
     */
    private fun stacked(text: String, style: CaptionStyle, cw: Int, ch: Int, marks: List<Boolean?>, visibleWords: Int?,
                        rowFx: Pair<Int, Double>?): Bitmap? {
        val raw = if (style.caps) text.uppercase() else text
        val words = raw.split(' ', '\n').filter { it.isNotEmpty() }
        if (words.isEmpty()) return null
        val big = CaptionStyle.bigWords(words, if (marks.size == words.size) marks else emptyList())
        val rows = CaptionStyle.stackRows(big)
        val short = minOf(cw, ch).toFloat()
        var bigSize = style.size.toFloat() * short
        val maxWidth = max(cw * 0.4f, cw * (0.88f - 2 * abs(style.x).toFloat()))
        val bigFace = typeface(style)
        val smallFace = Fonts.typeface(style.fontName, minOf(style.fontWeight ?: 900.0, stackSmallWeight)) ?: bigFace
        fun isBig(r: List<Int>) = big[r[0]]
        fun paintOf(r: List<Int>) = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            typeface = if (isBig(r)) bigFace else smallFace
            textSize = if (isBig(r)) bigSize else bigSize * stackSmallScale
            letterSpacing = style.tracking.toFloat()
        }
        fun rowText(r: List<Int>) = r.joinToString(" ") { words[it] }
        fun width(r: List<Int>) = paintOf(r).measureText(rowText(r))
        val stagger = if (rows.size > 1) stackStagger else 0f
        val need = (rows.maxOf { width(it) }) + stagger * bigSize
        if (need > maxWidth) bigSize *= maxWidth / need
        val widths = rows.map { width(it) }
        val textW = (widths.maxOrNull() ?: 0f) + stagger * bigSize
        val shadowOn = style.shadow && style.shadowOpacity > 0
        val shadowReach = if (shadowOn) ((style.shadowDistance + style.shadowBlur * 1.5) * bigSize).toFloat() else 0f
        val margin = bigSize * 0.2f + style.strokeWidth.toFloat() * bigSize * 0.09f + shadowReach + bigSize * 0.15f
        // rows from the top: capitals (or the tallest letters) above each baseline, a gap with room for accents
        val baselines = ArrayList<Float>()
        var cursor = margin + (if (isBig(rows[0])) bigSize else bigSize * stackSmallScale) * 0.2f
        rows.forEachIndexed { i, r ->
            val p = paintOf(r); val fm = p.fontMetrics
            val size = p.textSize
            if (i > 0) cursor += size * 0.2f * style.lineSpacing.toFloat()
            val cap = android.graphics.Rect().also { p.getTextBounds("H", 0, 1, it) }.let { (-it.top).toFloat() }
            val base = cursor + if (style.caps) cap else -fm.ascent
            baselines += base
            cursor = base + if (style.caps) size * 0.04f else fm.descent
        }
        val bw = ceil(textW + margin * 2).toInt().coerceAtLeast(1)
        val bh = ceil(cursor + bigSize * 0.12f + margin).toInt().coerceAtLeast(1)
        fun rowX(i: Int): Float {
            val room = textW - widths[i]
            if (rows.size <= 1) return margin + room / 2
            if (i == 0) return margin
            if (i == rows.size - 1) return margin + room
            return margin + minOf(room, room / 2 + textW * 0.08f)
        }
        val letters = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
        val c = Canvas(letters)
        rows.forEachIndexed { i, r ->
            if (visibleWords != null && r[0] >= visibleWords) return@forEachIndexed
            val p = paintOf(r).apply { color = argb(style.text) }
            val x = rowX(i); val base = baselines[i]
            c.save()
            if (rowFx != null && rowFx.first == i) {
                val sc = wordFx(CaptionAnim.popWords, rowFx.second).second.toFloat()
                val cap = android.graphics.Rect().also { p.getTextBounds("H", 0, 1, it) }.let { (-it.top).toFloat() }
                val cx = x + widths[i] / 2; val cy = base - cap / 2
                c.translate(cx, cy); c.scale(sc, sc); c.translate(-cx, -cy)
            }
            val outline = style.strokeWidth.toFloat() * p.textSize * 0.09f
            if (outline > 0) c.drawText(rowText(r), x, base, Paint(p).apply {
                this.style = Paint.Style.STROKE; strokeJoin = Paint.Join.ROUND; strokeWidth = outline * 2; color = argb(style.stroke)
            })
            c.drawText(rowText(r), x, base, p)
            c.restore()
        }
        if (!shadowOn) return letters
        val out = Bitmap.createBitmap(bw, bh, Bitmap.Config.ARGB_8888)
        val oc = Canvas(out)
        val a = Math.toRadians(style.shadowAngle)
        val alpha = letters.extractAlpha()
        val blur = style.shadowBlur.toFloat() * bigSize
        oc.drawBitmap(alpha, (cos(a) * style.shadowDistance * bigSize).toFloat(), (sin(a) * style.shadowDistance * bigSize).toFloat(),
            Paint(Paint.ANTI_ALIAS_FLAG).apply {
                color = argb(style.shadowColor ?: RGBA.black, style.shadowOpacity)
                if (blur > 0.5f) maskFilter = BlurMaskFilter(blur * 0.5f, BlurMaskFilter.Blur.NORMAL)
            })
        alpha.recycle()
        oc.drawBitmap(letters, 0f, 0f, null)
        letters.recycle()
        return out
    }

    /** VHS retro's tape damage on a caption picture (iOS vhsLook): red and blue pulled apart sideways, scanlines across
     *  the letters and a little noise, new 15 times a second (fixed by the frame, so export matches preview). */
    fun vhsLook(src: Bitmap, frame: Int, fontSize: Double): Bitmap {
        val w = src.width; val h = src.height
        val px = IntArray(w * h); src.getPixels(px, 0, w, 0, 0, w, h)
        val out = IntArray(w * h)
        val shift = max(1, (fontSize * 0.04).toInt())
        val stripe = max(2.0, fontSize * 0.045)
        var seed = (frame.toLong() * 2654435761L) xor 0x5DEECE66DL
        for (y in 0 until h) {
            val rowDark = if (((y / stripe).toInt() and 1) == 1) 0.7 else 1.0
            for (x in 0 until w) {
                val r = px[y * w + (x - shift).coerceIn(0, w - 1)]
                val g = px[y * w + x]
                val b = px[y * w + (x + shift).coerceIn(0, w - 1)]
                // each channel from its shifted place (Android's pixels are not premultiplied), the alpha the most of the three
                val a = max(max(r ushr 24, g ushr 24), b ushr 24)
                if (a == 0) { out[y * w + x] = 0; continue }
                seed = seed * 6364136223846793005L + 1442695040888963407L
                val grain = ((seed ushr 33).toInt() and 0xFF) / 255.0
                fun ch(v: Int) = ((v * rowDark) * (1 - 0.12) + grain * 255 * 0.12).toInt().coerceIn(0, 255)
                out[y * w + x] = (a shl 24) or (ch((r shr 16) and 0xFF) shl 16) or (ch((g shr 8) and 0xFF) shl 8) or ch(b and 0xFF)
            }
        }
        return Bitmap.createBitmap(out, w, h, Bitmap.Config.ARGB_8888)
    }
}
