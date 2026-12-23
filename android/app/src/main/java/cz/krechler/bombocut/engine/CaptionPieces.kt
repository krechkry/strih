// Captions as the Stage draws them: what of every caption track shows at a moment (its cue's text, place, zoom, opacity
// and which of its words are out, spoken or on their way), and that text drawn as a bitmap. The layers (texts, pictures,
// stickers, videos) are drawn by StageLayers.
package cz.krechler.bombocut.engine

import android.graphics.Bitmap
import cz.krechler.bombocut.model.CaptionAnim
import cz.krechler.bombocut.model.CaptionStyle
import cz.krechler.bombocut.model.Project
import kotlin.math.pow

/** The preview's layers as they are now (dragging one doesn't build the composition again). */
object LiveLayers {
    private class Now(val project: Project, val placed: List<CompositionBuilder.Placed>)
    @Volatile private var now: Now? = null

    /** The project to draw from now on. */
    fun show(p: Project) { val q = CompositionBuilder.prepared(p, true); now = Now(q, if (q.clips.isEmpty()) emptyList() else CompositionBuilder.placeRolls(q)) }

    /** What a Stage built for `fixed` draws: the project as it is now, its clips too while they stand where they stood
     *  (one that moved or got another length comes with the next composition). */
    internal fun on(fixed: Project, placed: List<CompositionBuilder.Placed>): Pair<Project, List<CompositionBuilder.Placed>> {
        val n = now ?: return fixed to placed
        val same = n.placed.size == placed.size && placed.indices.all { i -> val a = placed[i]; val b = n.placed[i]
            a === b || a.clip.id == b.clip.id && a.start == b.start && a.roll == b.roll && a.window == b.window && a.head == b.head && a.tail == b.tail &&
                a.clip.mediaFile == b.clip.mediaFile && a.clip.inPoint == b.clip.inPoint && a.clip.outPoint == b.clip.outPoint && a.clip.duration == b.clip.duration }
        return n.project to (if (same) n.placed else placed)
    }
}

object CaptionPieces {
    /** One caption as it shows: `cx`, `cy` its middle on the canvas in pixels, `rotation` clockwise in radians. */
    data class Piece(val text: String, val style: CaptionStyle, val cx: Double, val cy: Double, val scale: Double, val rotation: Double, val alpha: Double,
                     /** Per-word state: spoken word, words shown, letters typed (iOS CaptionRenderer). */
                     val active: Int? = null, val visibleWords: Int? = null, val typed: Double? = null,
                     /** Bounce / Pop words: the word moving on its own and its phase (0..1, in steps). */
                     val fx: Pair<Int, Double>? = null,
                     /** Stacked emphasis marks, Box karaoke's slide, VHS retro's noise frame (iOS 27). */
                     val marks: List<Boolean?> = emptyList(), val slide: Pair<Int, Double>? = null, val vhsFrame: Int? = null,
                     /** Word colors run on along the whole track: words in the lines before this one. */
                     val wordOffset: Int = 0,
                     /** Word rise: the words still on their way up, each with its own phase (in steps). */
                     val rise: Map<Int, Double> = emptyMap(),
                     /** Behind subject: under the clip's Mask. */
                     val behind: Boolean = false) {
        /** What its bitmap depends on. */
        val drawing: Any get() = listOf(text, style, active, visibleWords, typed, fx, marks, slide, vhsFrame, wordOffset, rise)

        fun bitmap(w: Int, h: Int): Bitmap? =
            TextRenderer.render(text, style, w, h, false, active, visibleWords, typed, fx, wordOffset, marks, slide, vhsFrame, rise)
    }

    /** What shows at timeline time t on a canvas w x h, the top track last. */
    fun at(project: Project, t: Double, w: Int, h: Int): List<Piece> {
        val out = mutableListOf<Piece>()
        project.captionTracks.forEachIndexed { k, caps ->
            if (caps.isOff) return@forEachIndexed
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
            out.add(Piece(cue.text, st, w / 2 + st.x * w + jitter, h * st.y + dy,
                          scale, st.rotation, alpha,
                          active = if (TextRenderer.tracksSpoken(st)) maxOf(0, spoken) else null,
                          visibleWords = if (st.anim == CaptionAnim.words || st.anim == CaptionAnim.popWords || (st.anim == CaptionAnim.wordRise && cue.words.isNotEmpty())) maxOf(1, spoken + 1)
                                         else if (st.anim == CaptionAnim.popRows) starts.getOrElse(row + 1) { Int.MAX_VALUE } else null,
                          typed = typed, fx = fx, wordOffset = offset, behind = st.behindSubject,
                          marks = marks, slide = slide, vhsFrame = if (vhs) kotlin.math.floor(t * 15).toInt() else null, rise = rise))
        }
        return out
    }
}
