// Ported from Bombocut/Model/CaptionExport.swift (iOS 1.4): the captions as an .srt file, or just the words.
package cz.krechler.bombocut.model

object CaptionExport {
    /** SubRip: numbered blocks, "00:00:01,500 --> 00:00:03,000", the lines as they show (CAPS too), CRLF. */
    fun srt(caps: Captions, duration: Double, part: ExportRange? = null): String {
        val blocks = mutableListOf<String>()
        // only part of the timeline exported (In / Out, iOS 1.5 08): lines cut to it, moved so it starts at 0
        val from = part?.start ?: 0.0
        val until = part?.let { if (duration > 0) minOf(it.end, duration) else it.end } ?: duration
        for (cue in caps.cues.sortedBy { it.start }) {
            val start = maxOf(0.0, cue.start, from) - from
            val end = (if (until > 0) minOf(cue.end, until) else cue.end) - from
            if (end - start < 0.001) continue
            val shown = if (caps.style.caps) cue.text.uppercase() else cue.text
            val lines = shown.split("\n").map { it.trim() }.filter { it.isNotEmpty() }
            if (lines.isEmpty()) continue
            blocks.add((listOf((blocks.size + 1).toString(), timestamp(start) + " --> " + timestamp(end)) + lines).joinToString("\r\n"))
        }
        return if (blocks.isEmpty()) "" else blocks.joinToString("\r\n\r\n") + "\r\n"
    }

    /** Just the words, one flowing text: your edits stay, hidden commas and full stops come back. */
    fun plainText(caps: Captions): String {
        val words = caps.absorbedEdits().words.map { it.text.trim() }.filter { it.isNotEmpty() }
        if (words.isNotEmpty()) return words.joinToString(" ")
        return caps.cues.joinToString(" ") { it.text.replace("\n", " ") }.split(" ").filter { it.isNotEmpty() }.joinToString(" ")
    }

    /** 3725.5 -> "01:02:05,500". */
    fun timestamp(t: Double): String {
        val ms = Math.round(maxOf(0.0, t) * 1000)
        return "%02d:%02d:%02d,%03d".format(java.util.Locale.ROOT, ms / 3_600_000, ms / 60_000 % 60, ms / 1000 % 60, ms % 1000)
    }

    /** "My project.srt", with the language when there are several tracks; characters a file can't hold become "-". */
    fun fileName(project: String, language: String? = null): String {
        var base = project.map { if (it in "/\\:?%*|\"<>" || it.isISOControl()) '-' else it }.joinToString("").trim()
        while (base.startsWith(".")) base = base.drop(1)
        if (base.isEmpty()) base = "Captions"
        if (!language.isNullOrEmpty()) base += " ($language)"
        return "$base.srt"
    }
}
