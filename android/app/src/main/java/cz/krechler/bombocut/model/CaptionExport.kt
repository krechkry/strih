// Ported 1:1 from Bombocut/Model/CaptionExport.swift + the track naming of Editor/CaptionExportActions.swift
// (iOS 1.4, CAP-01). Captions out of the app: a SubRip (.srt) file of the lines as they show, or the plain words to
// paste somewhere. Cue times are already timeline seconds (they follow trims, speed changes and reordering), so the
// file lines up with the exported video. Checked against the iPhone's own tests (CaptionExportTest).
package cz.krechler.bombocut.model

object CaptionExport {
    /**
     * The lines as they show in the video: your edits and line splits, CAPS when the style has them. Numbered blocks,
     * `HH:MM:SS,mmm --> HH:MM:SS,mmm`, CRLF line ends (the SubRip habit), UTF-8 without a BOM.
     * Lines past the end of the video are cut there; empty and zero-length lines are left out.
     */
    fun srt(caps: Captions, duration: Double): String {
        val blocks = mutableListOf<String>()
        for (cue in caps.cues.sortedBy { it.start }) {
            val start = maxOf(0.0, cue.start)
            val end = if (duration > 0) minOf(cue.end, duration) else cue.end
            if (end - start < 0.001) continue
            val shown = if (caps.style.caps) cue.text.uppercase() else cue.text
            val lines = shown.split("\n").map { trimSpaces(it) }.filter { it.isNotEmpty() }
            if (lines.isEmpty()) continue
            val n = blocks.size + 1
            blocks += (listOf(n.toString(), timestamp(start) + " --> " + timestamp(end)) + lines).joinToString("\r\n")
        }
        return if (blocks.isEmpty()) "" else blocks.joinToString("\r\n\r\n") + "\r\n"
    }

    /**
     * Just the words, one flowing text for a post or a description: no numbers, no times, no line breaks.
     * Your edits stay, and the commas and full stops a caption style hides come back where the line is untouched.
     */
    fun plainText(caps: Captions): String {
        val c = caps.absorbedEdits()
        val words = c.words.map { it.text.trim() }.filter { it.isNotEmpty() }
        if (words.isNotEmpty()) return words.joinToString(" ")
        // no words under the lines (shouldn't happen): fall back to the lines themselves
        return caps.cues.joinToString(" ") { it.text.replace("\n", " ") }
            .split(" ").filter { it.isNotEmpty() }.joinToString(" ")
    }

    /** 3725.5 -> "01:02:05,500". Rounded to the millisecond, never negative. */
    fun timestamp(t: Double): String {
        val ms = kotlin.math.floor(maxOf(0.0, t) * 1000 + 0.5).toLong()
        val h = ms / 3_600_000; val m = ms / 60_000 % 60; val s = ms / 1000 % 60; val f = ms % 1000
        return String.format(java.util.Locale.ROOT, "%02d:%02d:%02d,%03d", h, m, s, f)
    }

    /**
     * "My project.srt"; with several caption tracks the track's language goes in too ("My project (English).srt").
     * Characters a file name can't hold become "-".
     */
    fun fileName(project: String, language: String? = null): String {
        val sb = StringBuilder()
        var i = 0
        while (i < project.length) {
            val cp = project.codePointAt(i)
            val bad = cp in "/\\:?%*|\"<>".map { it.code } || Character.getType(cp) == Character.CONTROL.toInt() ||
                cp == 0x85 || cp == 0x2028 || cp == 0x2029
            if (bad) sb.append('-') else sb.appendCodePoint(cp)
            i += Character.charCount(cp)
        }
        var base = trimSpaces(sb.toString())
        while (base.startsWith(".")) base = base.substring(1)
        if (base.isEmpty()) base = "Captions"
        if (!language.isNullOrEmpty()) base += " ($language)"
        return "$base.srt"
    }

    /**
     * The name of caption track `k` in the Export menu and the file (iOS captionExportTracks): the language, and
     * "Čeština 2" for a second track of the same language (the first one keeps the plain name).
     */
    fun trackName(tracks: List<Captions>, k: Int, languageName: (String) -> String): String {
        val code = tracks[k].language
        val name = languageName(code)
        val same = tracks.indices.filter { tracks[it].language == code }
        val n = same.indexOf(k)
        return if (same.size > 1 && n > 0) "$name ${n + 1}" else name
    }

    /** Swift trimmingCharacters(in: .whitespaces): spaces and tabs, not line ends. */
    private fun trimSpaces(s: String): String =
        s.trim { it == '\t' || Character.getType(it) == Character.SPACE_SEPARATOR.toInt() }
}
