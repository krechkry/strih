// Ported from Bombocut/Engine/Translator.swift (iOS 1.4): TranslateLanguage and CaptionTranslate. Whole sentences
// (not caption lines) are translated, so the meaning holds; the translation is then shared out over the original
// lines, each piece on its line's exact time. Hint words (names, slang) go through untouched.
package cz.krechler.bombocut.model

import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min

/** The languages captions can be translated into: the caption languages plus the biggest others. */
object TranslateLanguage {
    data class Item(val code: String, val name: String, val flag: String)

    val all: List<Item> = CaptionLanguage.all.map { Item(it.code, it.name, it.flag) } + listOf(
        Item("zh", "中文", "🇨🇳"), Item("ja", "日本語", "🇯🇵"), Item("ko", "한국어", "🇰🇷"),
        Item("ar", "العربية", "🇸🇦"), Item("hi", "हिन्दी", "🇮🇳"), Item("tr", "Türkçe", "🇹🇷"),
        Item("vi", "Tiếng Việt", "🇻🇳"), Item("id", "Bahasa Indonesia", "🇮🇩"), Item("he", "עברית", "🇮🇱"),
        Item("no", "Norsk", "🇳🇴"),
    )

    fun item(code: String) = all.firstOrNull { it.code == code }

    /** The language's name in the app's language, capitalized ("Polština", "Polish"). */
    fun localName(code: String, appLanguage: String): String {
        val l = java.util.Locale.forLanguageTag(appLanguage)
        val n = java.util.Locale.forLanguageTag(code).getDisplayLanguage(l).takeIf { it.isNotBlank() && it != code } ?: item(code)?.name ?: code
        return n.substring(0, 1).uppercase(l) + n.substring(1)
    }
}

object CaptionTranslate {
    data class Sentence(val range: IntRange, val text: String)

    private const val CLOSERS = "\"“”»«'’)"

    fun sentences(words: List<CaptionWord>): List<Sentence> {
        val out = mutableListOf<Sentence>()
        var s = 0
        for (i in words.indices) {
            val w = words[i].text.trim { it in CLOSERS }
            val ends = w.lastOrNull()?.let { it in ".?!…" } ?: false
            val gap = if (i + 1 < words.size) words[i + 1].start - words[i].end else 0.0
            if (ends || gap > 1.2 || i - s + 1 >= 40 || i == words.size - 1) {
                out.add(Sentence(s..i, words.subList(s, i + 1).joinToString(" ") { it.text }))
                s = i + 1
            }
        }
        return out
    }

    /** Spreads the translation over the original words' speaking time (longer words get more of it). */
    fun words(translated: String, original: List<CaptionWord>): List<CaptionWord> {
        val parts = translated.split(Regex("\\s+")).filter { it.isNotEmpty() }
        if (parts.isEmpty() || original.isEmpty()) return emptyList()
        val spans = original.map { max(it.start, 0.0) to max(it.end, it.start + 0.02) }
        val speech = spans.sumOf { it.second - it.first }
        // time at a fraction of the speaking time, skipping the pauses between words
        fun time(f: Double, start: Boolean): Double {
            var left = f * speech
            for ((k, ab) in spans.withIndex()) {
                val (a, b) = ab
                val d = b - a
                if (left < d - 1e-9 || (left <= d + 1e-9 && (!start || k == spans.size - 1))) return a + min(left, d)
                left -= d
            }
            return spans.last().second
        }
        val weights = parts.map { it.length + 1.0 }
        val total = weights.sum()
        var acc = 0.0
        return parts.mapIndexed { k, p ->
            val a = time(acc / total, true)
            acc += weights[k]
            val b = time(acc / total, false)
            CaptionWord(p, a, max(b - 0.01, a + 0.02))
        }
    }

    /**
     * The translated sentences laid over the original lines: each sentence's translation is shared out over the
     * lines it was spoken across, and every line keeps its exact start, end and line breaks.
     * `caps` must have its edits absorbed, and the sentences made from its words.
     */
    fun captions(caps: Captions, sentences: List<Sentence>, translated: List<String>, language: String): Captions {
        val cues = caps.cues.sortedBy { it.start }
        if (cues.isEmpty()) {
            val words = sentences.zip(translated).flatMap { (s, t) -> words(t, caps.words.slice(s.range)) }
            return Captions(language, words, CaptionCutter.cues(words, caps.style), caps.style, caps.templateID)
        }
        fun cueIndex(w: CaptionWord): Int {
            val m = (w.start + w.end) / 2
            val k = cues.indexOfFirst { m >= it.start - 0.001 && m <= it.end + 0.001 }
            if (k >= 0) return k
            return cues.indices.minByOrNull { min(abs(cues[it].start - m), abs(cues[it].end - m)) } ?: 0
        }
        val pieces = List(cues.size) { mutableListOf<String>() }
        for ((sen, t) in sentences.zip(translated)) {
            val parts = mutableListOf<Pair<Int, Double>>()
            for (w in caps.words.slice(sen.range)) {
                val k = cueIndex(w)
                if (parts.isNotEmpty() && parts.last().first == k) parts[parts.size - 1] = k to parts.last().second + w.text.length + 1
                else parts.add(k to (w.text.length + 1.0))
            }
            if (parts.isEmpty()) continue
            for ((part, chunk) in parts.zip(split(t, parts.map { it.second }))) if (chunk.isNotEmpty()) pieces[part.first].add(chunk)
        }
        val out = mutableListOf<CaptionCue>()
        val words = mutableListOf<CaptionWord>()
        for ((k, cue) in cues.withIndex()) {
            val piece = pieces[k].joinToString(" ")
            val w = words(piece, listOf(CaptionWord(cue.text, cue.start, cue.end)))
            var shown = piece
            if (!caps.style.punctuation) shown = piece.split(" ").map { CaptionCutter.stripPunctuation(it) }.filter { it.isNotEmpty() }.joinToString(" ")
            if (cue.text.contains("\n")) shown = twoLines(shown)
            out.add(CaptionCue(start = cue.start, end = cue.end, text = shown, words = w, disabled = cue.disabled))
            words += w
        }
        return Captions(language, words, out, caps.style, caps.templateID)
    }

    // MARK: Hint words

    data class Protected(val text: String, val names: List<String>)

    fun placeholder(i: Int) = "ZQ${i}X"

    fun hints(raw: String): List<String> = raw.split(",").map { it.trim() }.filter { it.isNotEmpty() }

    private fun isTrailing(c: Char) = c in CLOSERS || Character.getType(c).let {
        it == Character.CONNECTOR_PUNCTUATION.toInt() || it == Character.DASH_PUNCTUATION.toInt() || it == Character.START_PUNCTUATION.toInt() ||
            it == Character.END_PUNCTUATION.toInt() || it == Character.INITIAL_QUOTE_PUNCTUATION.toInt() ||
            it == Character.FINAL_QUOTE_PUNCTUATION.toInt() || it == Character.OTHER_PUNCTUATION.toInt()
    }

    fun protect(text: String, hints: List<String>): Protected {
        if (hints.isEmpty()) return Protected(text, emptyList())
        val tokens = text.split(" ").filter { it.isNotEmpty() }.toMutableList()
        val names = mutableListOf<String>()
        fun core(t: String) = t.trim { isTrailing(it) }.lowercase()
        // longer hints first, so a phrase wins over a word inside it
        for (hint in hints.sortedByDescending { it.length }) {
            val parts = hint.split(" ").filter { it.isNotEmpty() }.map { it.lowercase() }
            if (parts.isEmpty()) continue
            var i = 0
            while (i + parts.size <= tokens.size) {
                var match = true
                for ((j, p) in parts.withIndex()) {
                    val c = core(tokens[i + j])
                    val last = j == parts.size - 1
                    if (!(c == p || (last && c.startsWith(p) && c.length - p.length <= 3 && p.length >= 3))) { match = false; break }
                }
                if (match) {
                    val end = tokens[i + parts.size - 1]
                    val tail = end.reversed().takeWhile { isTrailing(it) }.reversed()
                    val id = names.indexOf(hint).takeIf { it >= 0 } ?: run { names.add(hint); names.size - 1 }
                    repeat(parts.size) { tokens.removeAt(i) }
                    tokens.add(i, placeholder(id) + tail)
                }
                i++
            }
        }
        return Protected(tokens.joinToString(" "), names)
    }

    /** The hint words back in; null when the translator lost a placeholder (then the text is translated plainly). */
    fun restore(text: String, names: List<String>): String? {
        var t = text
        for ((i, n) in names.withIndex()) {
            val p = placeholder(i)
            if (!t.contains(p, ignoreCase = true)) return null
            t = t.replace(p, n, ignoreCase = true)
        }
        return t
    }

    /** A translated text cut into as many pieces as there are weights, between words, preferring punctuation. */
    fun split(text: String, weights: List<Double>): List<String> {
        val tokens = text.split(Regex("\\s+")).filter { it.isNotEmpty() }
        val k = weights.size
        if (k <= 1) return listOf(tokens.joinToString(" "))
        if (tokens.isEmpty()) return List(k) { "" }
        val total = max(weights.sum(), 1e-9)
        val lengths = tokens.map { it.length + 1.0 }
        val all = lengths.sum()
        val ends = mutableListOf<Double>()
        var acc = 0.0
        for (l in lengths) { acc += l; ends.add(acc / all) }
        val cuts = mutableListOf<Int>()
        var w = 0.0
        for (j in 0 until k - 1) {
            w += weights[j]
            val target = w / total
            var best = ends.indices.minByOrNull { abs(ends[it] - target) } ?: 0
            val near = (max(0, best - 2)..min(tokens.size - 1, best + 2)).filter { i -> tokens[i].lastOrNull()?.let { it in ",.;:!?…" } ?: false }
            near.minByOrNull { abs(it - best) }?.let { best = it }
            val lo = (cuts.lastOrNull() ?: -1) + 1
            val hi = tokens.size - (k - 1 - j) - 1
            best = if (hi >= lo) min(max(best, lo), hi) else min(max(best, cuts.lastOrNull() ?: -1), tokens.size - 1)
            cuts.add(best)
        }
        val out = mutableListOf<String>()
        var from = 0
        for (c in cuts) {
            out.add(if (from <= c) tokens.subList(from, c + 1).joinToString(" ") else "")
            from = max(from, c + 1)
        }
        out.add(if (from < tokens.size) tokens.subList(from, tokens.size).joinToString(" ") else "")
        return out
    }

    /** A line broken in two where the halves come out closest in length (the original line had two). */
    fun twoLines(text: String): String {
        val parts = text.split(" ")
        if (parts.size <= 1) return text
        var best = 1; var bestDiff = Int.MAX_VALUE
        for (k in 1 until parts.size) {
            val a = parts.subList(0, k).joinToString(" ").length; val b = parts.subList(k, parts.size).joinToString(" ").length
            if (abs(a - b) < bestDiff) { bestDiff = abs(a - b); best = k }
        }
        return parts.subList(0, best).joinToString(" ") + "\n" + parts.subList(best, parts.size).joinToString(" ")
    }
}
