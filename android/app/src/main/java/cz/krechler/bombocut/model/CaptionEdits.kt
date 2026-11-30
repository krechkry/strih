// Ported 1:1 from Bombocut/Model/Captions.swift (iOS 1.3.2): recut (disabled lines stay off), splitCue, mergeCue,
// previous / next, CaptionPrefs, TemplateStore; from Editor/CaptionsSheet.swift the preset (template) taken over,
// the lines / length remembered by your own preset, fullyShown / bestFrame; from Editor/EditorModel.swift
// cueTiming (a line moved or trimmed in its lane), captionsMoved / resetCaptionPlacement, the captions of one clip
// (clipRange, captionTrack(of:), the merge in startCaptions), newTrackTemplate. Pure logic, no Android UI.
package cz.krechler.bombocut.model

import java.io.File
import java.util.UUID
import kotlin.math.abs

// MARK: Lines

/**
 * Swift Captions.recut: a new cut (other line count or length, punctuation on / off). Edits made to the lines stay
 * (they go into the words first); disabled lines stay disabled: a new line whose middle falls inside one is off too.
 */
fun Captions.recut(): Captions {
    val a = absorbedEdits()
    val off = a.cues.filter { it.disabled == true }.map { it.start to it.end }
    var cues = CaptionCutter.cues(a.words, a.style, a.cuts ?: emptyList())
    if (off.isNotEmpty()) cues = cues.map { c ->
        val m = (c.start + c.end) / 2
        if (off.any { m >= it.first - 0.001 && m <= it.second + 0.001 }) c.copy(disabled = true) else c
    }
    return a.copy(cues = cues)
}

private fun Captions.wrapped(ws: List<CaptionWord>): String =
    CaptionCutter.wrap(ws.joinToString(" ") { it.text }, style.maxChars, maxOf(1, style.lines))

/**
 * Swift Captions.splitCue(_:at:): the line cut in the gap between the two words nearest to `t` (a word is never
 * cut in half). Both parts keep their words' real timings; the split is remembered so a new cut keeps it.
 * The new captions and the id of the part at `t`; null when the line has fewer than two words.
 */
fun Captions.splitCue(id: UUID, t: Double): Pair<Captions, UUID>? {
    val i = cues.indexOfFirst { it.id == id }
    if (i < 0) return null
    val ws = cues[i].words
    if (ws.size < 2) return null
    var k = 1
    var bestD = Double.POSITIVE_INFINITY
    for (j in 1 until ws.size) {
        val g = (ws[j - 1].end + ws[j].start) / 2
        if (abs(g - t) < bestD) { bestD = abs(g - t); k = j }
    }
    val c = absorbedEdits()
    val cue = c.cues[i]
    val at = minOf(maxOf((ws[k - 1].end + ws[k].start) / 2, cue.start + 0.05), cue.end - 0.05)
    val aw = ws.subList(0, k).toList()
    val bw = ws.subList(k, ws.size).toList()
    val a = cue.copy(words = aw, end = at, text = c.wrapped(aw))
    val b = cue.copy(id = UUID.randomUUID(), words = bw, start = at, text = c.wrapped(bw))
    val list = c.cues.toMutableList().also { it[i] = a; it.add(i + 1, b) }
    val out = c.copy(cues = list, cuts = ((c.cuts ?: emptyList()) + at).sorted())
    return out to (if (t < at) a.id else b.id)
}

/** Swift Captions.mergeCue: joins a line with the one after it (any split you made between them is forgotten). */
fun Captions.mergeCue(id: UUID): Captions? {
    val sorted = cues.sortedBy { it.start }
    val i = sorted.indexOfFirst { it.id == id }
    if (i < 0 || i + 1 >= sorted.size) return null
    val c = copy(cues = sorted).absorbedEdits()
    val first = c.cues[i]
    val second = c.cues[i + 1]
    val ws = first.words + second.words
    val a = first.copy(end = maxOf(first.end, second.end), words = ws, text = c.wrapped(ws))
    val list = c.cues.toMutableList().also { it[i] = a; it.removeAt(i + 1) }
    return c.copy(cues = list, cuts = c.cuts?.filter { !(it > a.start && it < a.end) })
}

/** The line before this one (for Merge). */
fun Captions.previous(before: UUID): CaptionCue? {
    val c = cues.firstOrNull { it.id == before } ?: return null
    return cues.filter { it.start < c.start }.maxByOrNull { it.start }
}

/** The line after this one (for Merge). */
fun Captions.next(after: UUID): CaptionCue? {
    val c = cues.firstOrNull { it.id == after } ?: return null
    return cues.filter { it.start > c.start }.minByOrNull { it.start }
}

/** One line on or off (iOS toggleDisabled for a caption line); the line keeps its place. */
fun Captions.withCueOff(id: UUID, off: Boolean): Captions =
    copy(cues = cues.map { if (it.id == id) it.copy(disabled = if (off) true else null) else it })

/**
 * Swift EditorModel.cueTiming: a line moved (same length) or trimmed (one edge). It stays between its neighbours,
 * and its words go along, so the edit holds when the captions are cut again. `duration`: the video's length.
 */
fun Captions.cueTimed(id: UUID, start: Double, end: Double, duration: Double): Captions {
    val i = cues.indexOfFirst { it.id == id }
    if (i < 0) return this
    val old = cues[i]
    val lo = if (i > 0) cues[i - 1].end + 0.02 else 0.0
    val hi = if (i + 1 < cues.size) cues[i + 1].start - 0.02 else maxOf(duration, old.end)
    val len = old.end - old.start
    var s = start
    var e = end
    if (abs((end - start) - len) < 1e-6) {
        s = minOf(maxOf(lo, s), maxOf(lo, hi - len))
        e = s + len
    } else {
        s = minOf(maxOf(lo, s), old.end - 0.2)
        e = maxOf(minOf(hi, e), s + 0.2)
    }
    if (abs(s - old.start) <= 1e-6 && abs(e - old.end) <= 1e-6) return this
    val f = (e - s) / maxOf(len, 1e-6)
    fun map(t: Double) = s + (t - old.start) * f
    val n = old.copy(start = s, end = e, words = old.words.map { it.copy(start = map(it.start), end = map(it.end)) })
    return copy(cues = cues.toMutableList().also { it[i] = n })
}

// MARK: Placement

/** iOS captionsMoved: the captions were dragged sideways or turned (Reset shows). */
val Captions.moved: Boolean get() = style.x != 0.0 || style.rotation != 0.0

/** iOS resetCaptionPlacement: back to the middle, straight. */
fun Captions.placementReset(): Captions = copy(style = style.copy(x = 0.0, rotation = 0.0))

// MARK: Presets (templates)

/**
 * CaptionsSheet templateCard: the preset's whole look in one tap. Your text settings (commas, natural breaks) and
 * Behind subject stay yours; other lines or length cut the lines again.
 */
fun Captions.withTemplate(t: CaptionTemplate): Captions {
    val st = t.style
    val needsRecut = style.lines != st.lines || style.maxChars != st.maxChars
    val behind = style.behindSubject
    val punctuation = style.punctuation
    val natural = style.naturalBreaks
    val applied: (CaptionStyle) -> CaptionStyle = { st.copy(punctuation = punctuation, naturalBreaks = natural) }
    val c = if (needsRecut) restyled(applied) else copy(style = applied(style))
    return c.copy(style = c.style.copy(behindSubject = behind), templateID = t.id)
}

/** CaptionsSheet setLines: lines and length don't make it another look, the template stays picked. */
fun Captions.withLines(lines: Int, maxChars: Int): Captions = restyled { it.copy(lines = lines, maxChars = maxChars) }

/** CaptionsSheet remember: your own preset picked keeps the lines and length too. */
fun List<CaptionTemplate>.remembering(lines: Int, maxChars: Int, template: UUID?): List<CaptionTemplate> {
    val i = indexOfFirst { it.id == template }
    if (template == null || i < 0) return this
    return toMutableList().also { it[i] = it[i].copy(style = it[i].style.copy(lines = lines, maxChars = maxChars)) }
}

/** Caption text settings remembered for the next captions you make: commas and full stops, natural line breaks. */
object CaptionPrefs {
    const val punctuationKey = "captionPunctuation"
    const val naturalKey = "captionNaturalBreaks"
    /** Characters per line of a new captions track on a tall canvas (short, one line). */
    const val shortChars = 18

    val punctuation: Boolean get() = Defaults.store.bool(punctuationKey) ?: false
    val naturalBreaks: Boolean get() = Defaults.store.bool(naturalKey) ?: true

    fun remember(punctuation: Boolean? = null, natural: Boolean? = null) {
        punctuation?.let { Defaults.store.set(punctuationKey, it) }
        natural?.let { Defaults.store.set(naturalKey, it) }
    }

    /** A brand new captions track: your remembered text settings, and short one-line captions on a tall canvas. */
    fun forNewTrack(style: CaptionStyle, canvas: Canvas): CaptionStyle {
        var s = style.copy(punctuation = punctuation, naturalBreaks = naturalBreaks)
        if (canvas.ratioH > canvas.ratioW) s = s.copy(lines = 1, maxChars = shortChars)
        return s
    }
}

/** Your own caption templates, shared by all projects (caption-templates.json, the same file as iOS). */
object TemplateStore {
    private const val seededKey = "presetsSeeded"
    private fun file(): File = File(Paths.docs, "caption-templates.json")

    /**
     * Your presets, the starting ones (Clean, Punch, Box) included: they are copied in once, so they can be updated
     * and deleted like your own (same ids, so captions that use them stay linked).
     */
    fun load(f: File = file()): List<CaptionTemplate> {
        var list: List<CaptionTemplate> = runCatching {
            if (f.exists()) BomboJson.decodeFromString<List<CaptionTemplate>>(f.readText()) else emptyList()
        }.getOrDefault(emptyList())
        if (Defaults.store.bool(seededKey) != true) {
            val starters = CaptionTemplate.builtIns.map { it.copy(builtIn = false) }
            list = starters.filter { s -> list.none { it.id == s.id } } + list
            save(list, f)
            Defaults.store.set(seededKey, true)
        }
        return list
    }

    fun save(t: List<CaptionTemplate>, f: File = file()) {
        runCatching {
            val tmp = File(f.parentFile, f.name + ".tmp")
            tmp.writeText(BomboJson.encodeToString(t))
            tmp.renameTo(f)
        }
    }
}

// MARK: Looking at a caption while styling

/**
 * CaptionsSheet fullyShown: when a line is fully on screen: after its way in (fade, pop, slide take up to 0.22 s)
 * and before its way out (0.12 s); word by word and typewriter only near the end, once every word is there.
 */
fun fullyShown(c: CaptionCue, anim: CaptionAnim): ClosedFloatingPointRange<Double> {
    val mid = (c.start + c.end) / 2
    var lo: Double
    var hi = c.end - 0.15
    when (anim) {
        CaptionAnim.none -> { lo = c.start + 0.01; hi = c.end - 0.01 }
        CaptionAnim.words, CaptionAnim.typewriter -> lo = maxOf(c.start + (c.end - c.start) * 0.8, (c.words.lastOrNull()?.start ?: mid) + 0.05)
        else -> lo = c.start + 0.25
    }
    if (lo > hi) { lo = mid; hi = mid }
    return lo..maxOf(lo, hi)
}

/** CaptionsSheet bestFrame: where to look at a line to judge a look. */
fun bestFrame(c: CaptionCue, anim: CaptionAnim): Double {
    val w = fullyShown(c, anim)
    return when (anim) {
        CaptionAnim.words, CaptionAnim.typewriter -> w.endInclusive
        else -> ((c.start + c.end) / 2).coerceIn(w.start, w.endInclusive)
    }
}

/**
 * CaptionsSheet showCaptionForStyling: where the playhead should go so a caption is on screen in full, or null when
 * it is fine where it is (or there are no lines).
 */
fun Captions.styleFrame(t: Double): Double? {
    val anim = style.anim
    cues.firstOrNull { t >= it.start && t < it.end }?.let { on ->
        return if (t in fullyShown(on, anim)) null else bestFrame(on, anim)
    }
    fun gap(c: CaptionCue) = if (t < c.start) c.start - t else t - c.end
    val near = cues.minByOrNull { gap(it) } ?: return null
    return bestFrame(near, anim)
}

// MARK: The captions of one clip

/** Where a clip (or a Stack) sits on the timeline. */
fun Project.clipRange(id: UUID): ClosedFloatingPointRange<Double>? {
    stacks.firstOrNull { it.id == id }?.let { st -> return stackTime(st)?.let { it.first..it.second } }
    val i = clips.indexOfFirst { it.id == id }
    if (i < 0) return null
    val s = clipStarts[i]
    return s..(s + clips[i].duration)
}

/** The first track with lines on this clip (or Stack). */
fun Project.captionTrack(of: UUID): Int? {
    val r = clipRange(of) ?: return null
    return captionTracks.indices.firstOrNull { k -> captionTracks[k].cues.any { (it.start + it.end) / 2 in r } }
}

/** Time ranges of these clips on the timeline. */
fun Project.ranges(of: Set<UUID>): List<ClosedFloatingPointRange<Double>> {
    val starts = clipStarts
    return clips.indices.mapNotNull { i -> if (clips[i].id in of) starts[i]..(starts[i] + clips[i].duration) else null }
}

/** Listening to some clips only: the others (and the music) are silent for the speech model. */
fun Project.heardOnly(only: Set<UUID>): Project =
    copy(clips = clips.map { if (it.id in only) it else it.copy(volume = 0.0) }, audio = emptyList())

/** The words heard inside the picked clips only. */
fun List<CaptionWord>.inside(ranges: List<ClosedFloatingPointRange<Double>>): List<CaptionWord> =
    filter { w -> val m = (w.start + w.end) / 2; ranges.any { m in it } }

/** Picked clips only: the captions on the other clips stay as they were (with your edits). */
fun Captions.keepingOutside(old: Captions, ranges: List<ClosedFloatingPointRange<Double>>): Captions {
    fun outside(a: Double, b: Double) = ranges.none { it.start <= maxOf(a, b) && a <= it.endInclusive }
    return copy(
        words = (old.words.filter { outside(it.start, it.end) } + words).sortedBy { it.start },
        cues = (old.cues.filter { outside(it.start, it.end) } + cues).sortedBy { it.start },
    )
}

/** Generating again for these clips replaces lines that are there (the warning shows). */
fun Captions.hasLines(inside: List<ClosedFloatingPointRange<Double>>): Boolean =
    cues.any { c -> val m = (c.start + c.end) / 2; inside.any { m in it } }

/** The built-in look a new track starts with: the first one no track uses yet (so the two read apart). */
fun Project.newTrackTemplate(): CaptionTemplate {
    val used = captionTracks.mapNotNull { it.templateID }.toSet()
    return CaptionTemplate.builtIns.firstOrNull { it.id !in used } ?: CaptionTemplate.builtIns[minOf(1, CaptionTemplate.builtIns.size - 1)]
}

/** The style a new track starts with (iOS startCaptions): it goes a line above the other captions when they'd meet. */
fun Project.newTrackStyle(fresh: CaptionTemplate, wholeVideo: Boolean): CaptionStyle {
    var style = CaptionPrefs.forNewTrack(fresh.style, canvas)
    val a = captions?.style
    if (wholeVideo && a != null && abs(a.y - style.y) < 0.12) style = style.copy(y = maxOf(0.08, a.y - maxOf(0.08, a.size * a.lines * 1.35)))
    return style
}

/** "Čeština", or "Čeština 2" for the second track in the same language (CaptionTrackPicker trackName). */
fun Project.captionTrackName(k: Int): String {
    val code = captionTracks[k].language
    val name = CaptionLanguage.item(code)?.name ?: code.uppercase()
    val same = captionTracks.indices.filter { captionTracks[it].language == code }
    val n = same.indexOf(k)
    return if (same.size > 1 && n >= 0) "$name ${n + 1}" else name
}
