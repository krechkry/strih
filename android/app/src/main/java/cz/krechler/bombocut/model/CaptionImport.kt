// Ported 1:1 from Bombocut/Model/CaptionImport.swift (iOS 25e51bd): an .srt file read into caption lines.
// Same rules, same shared test files (shared/srt). Not ported: guessLanguage (iOS NaturalLanguage); Android
// uses the active track's language or the last caption language.
package cz.krechler.bombocut.model

import cz.krechler.bombocut.app.loc
import java.nio.ByteBuffer
import java.nio.charset.CharacterCodingException
import java.nio.charset.Charset
import java.nio.charset.CodingErrorAction

object CaptionImport {
    /** One block of the file: when it shows and what it says ("\n" between its lines). */
    data class Cue(val start: Double, val end: Double, val text: String)

    /** What can go wrong, said the way a person reads it. The name matches the iOS case (shared/srt/expected.json). */
    class Failure(val code: String) : Exception() {
        override val message: String
            get() = when (code) {
                NOT_SRT -> loc("This file isn't an SRT subtitle file.")
                NO_LINES -> loc("No subtitle lines found in the file.")
                else -> loc("The subtitles start after the video ends.")
            }

        companion object {
            const val NOT_SRT = "notSRT"
            const val NO_LINES = "noLines"
            const val PAST_END = "pastEnd"
        }
    }

    /** How imported lines go into a track that already has some. */
    sealed class Mode {
        data object NewTrack : Mode()
        data class Replace(val track: Int) : Mode()
        data class Add(val track: Int) : Mode()
    }

    // MARK: Reading the file

    /** UTF-8 (with or without a BOM), UTF-16 with a BOM, otherwise Windows-1250. null when it isn't text. */
    fun decode(data: ByteArray): String? {
        if (data.size >= 2 && data[0] == 0xFF.toByte() && data[1] == 0xFE.toByte()) return dropBOM(String(data, Charsets.UTF_16LE))
        if (data.size >= 2 && data[0] == 0xFE.toByte() && data[1] == 0xFF.toByte()) return dropBOM(String(data, Charsets.UTF_16BE))
        val utf8 = try {
            Charsets.UTF_8.newDecoder().onMalformedInput(CodingErrorAction.REPORT)
                .onUnmappableCharacter(CodingErrorAction.REPORT).decode(ByteBuffer.wrap(data)).toString()
        } catch (e: CharacterCodingException) { null }
        if (utf8 != null) return dropBOM(utf8)
        if (data.any { it == 0.toByte() }) return null
        return String(data, Charset.forName("windows-1250"))
    }

    private fun dropBOM(s: String) = s.removePrefix("﻿")

    /** The blocks of an SRT text, in time order (forgiving, like iOS). */
    fun parse(text: String): List<Cue> {
        val lines = dropBOM(text).replace("\r\n", "\n").replace("\r", "\n").split("\n")
        val cues = mutableListOf<Cue>()
        var sawTime = false
        var i = 0
        while (i < lines.size) {
            val t = timing(lines[i])
            if (t == null) { i++; continue }
            sawTime = true
            i++
            val body = mutableListOf<String>()
            while (i < lines.size) {
                val line = lines[i]
                if (line.isBlank()) break
                if (timing(line) != null) break
                if (i + 1 < lines.size && isNumber(line) && timing(lines[i + 1]) != null) break
                body.add(line)
                i++
            }
            val txt = body.map(::clean).filter { it.isNotEmpty() }.joinToString("\n")
            if (txt.isEmpty() || t.second <= t.first) continue
            cues.add(Cue(t.first, t.second, txt))
        }
        if (!sawTime) throw Failure(Failure.NOT_SRT)
        if (cues.isEmpty()) throw Failure(Failure.NO_LINES)
        return cues.sortedBy { it.start }
    }

    fun parse(data: ByteArray): List<Cue> = parse(decode(data) ?: throw Failure(Failure.NOT_SRT))

    fun timing(line: String): Pair<Double, Double>? {
        val parts = line.split("-->")
        if (parts.size != 2) return null
        val a = seconds(parts[0]) ?: return null
        val b = seconds(parts[1].trim().split(" ").first()) ?: return null
        return a to b
    }

    /** "01:02:05,500", "1:02:05.5", "02:05,500" → seconds. */
    fun seconds(s: String): Double? {
        val t = s.trim()
        if (t.isEmpty()) return null
        val sep = t.indexOfLast { it == ',' || it == '.' }
        val main = if (sep >= 0) t.substring(0, sep) else t
        val frac = if (sep >= 0) t.substring(sep + 1) else ""
        val hms = main.split(":")
        if (hms.size !in 2..3 || hms.any { p -> p.isEmpty() || !p.all { it in '0'..'9' } }) return null
        if (!frac.all { it in '0'..'9' } || frac.length > 3) return null
        val n = hms.map { it.toDouble() }
        val (h, m, sec) = if (n.size == 3) Triple(n[0], n[1], n[2]) else Triple(0.0, n[0], n[1])
        if (m >= 60 || sec >= 60) return null
        val ms = if (frac.isEmpty()) 0.0 else frac.toDouble() / Math.pow(10.0, frac.length.toDouble())
        return h * 3600 + m * 60 + sec + ms
    }

    private fun isNumber(line: String): Boolean { val t = line.trim(); return t.isNotEmpty() && t.all { it in '0'..'9' } }

    private val tags = Regex("<[^>]{1,60}>")
    private val ass = Regex("\\{\\\\[^}]{0,60}\\}")

    fun clean(line: String): String =
        line.replace(tags, "").replace(ass, "").replace("\t", " ").split(" ").filter { it.isNotEmpty() }.joinToString(" ")

    // MARK: Into captions

    /** A caption track from the file's blocks; block starts kept as hand splits (iOS captions(_:...)). */
    fun captions(cues: List<Cue>, language: String, style: CaptionStyle, templateID: java.util.UUID?, duration: Double): Captions {
        val lines = fitted(cues, duration)
        if (lines.isEmpty()) throw Failure(Failure.PAST_END)
        return Captions(language, lines.flatMap { it.words }, lines, style, templateID, lines.drop(1).map { it.start })
    }

    /** The file's lines joined into a track; old lines they overlap go (iOS adding(_:to:duration:)). */
    fun adding(cues: List<Cue>, caps: Captions, duration: Double): Captions {
        val lines = fitted(cues, duration)
        if (lines.isEmpty()) throw Failure(Failure.PAST_END)
        val c = caps.absorbedEdits()
        fun overlaps(a: Double, b: Double) = lines.any { a < it.end - 0.001 && b > it.start + 0.001 }
        val keep = c.cues.filter { !overlaps(it.start, it.end) }
        val gone = c.cues.filter { overlaps(it.start, it.end) }.map { it.start to it.end } + lines.map { it.start to it.end }
        val words = (c.words.filter { w -> val m = (w.start + w.end) / 2; gone.none { m >= it.first && m <= it.second } } +
                     lines.flatMap { it.words }).sortedBy { it.start }
        val cuts = ((c.cuts ?: emptyList()) + lines.map { it.start }.filter { it > 0 }).toSet().sorted()
        return c.copy(words = words, cues = (keep + lines).sortedBy { it.start }, cuts = cuts)
    }

    private fun fitted(cues: List<Cue>, duration: Double): List<CaptionCue> {
        val out = mutableListOf<CaptionCue>()
        val sorted = cues.sortedBy { it.start }
        for ((k, c) in sorted.withIndex()) {
            val start = maxOf(0.0, c.start)
            var end = c.end
            if (duration > 0) end = minOf(end, duration)
            if (k + 1 < sorted.size) end = minOf(end, maxOf(start, sorted[k + 1].start))
            if (end - start < 0.05) continue
            out.add(CaptionCue(start = start, end = end, text = c.text, words = emptyList()).withText(c.text))
        }
        return out
    }
}
