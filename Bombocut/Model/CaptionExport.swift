import Foundation

/// Captions out of the app: a SubRip (.srt) file of the lines as they show, or the plain words to paste somewhere.
/// Cue times are already timeline seconds (they follow trims, speed changes and reordering), so the file lines up
/// with the exported video.
enum CaptionExport {
    /// The lines as they show in the video: your edits and line splits, CAPS when the style has them. Numbered blocks,
    /// `HH:MM:SS,mmm --> HH:MM:SS,mmm`, CRLF line ends (the SubRip habit), UTF-8 without a BOM.
    /// Lines past the end of the video are cut there; empty and zero-length lines are left out.
    /// `part`: only part of the timeline is exported (In / Out): lines outside it are left out, the rest cut to it and
    /// moved so the part starts at 0, like the exported video.
    static func srt(_ caps: Captions, duration: Double, part: ExportRange? = nil) -> String {
        var blocks: [String] = []
        let from = part?.start ?? 0
        let until = part.map { duration > 0 ? min($0.end, duration) : $0.end } ?? duration
        for cue in caps.cues.sorted(by: { $0.start < $1.start }) {
            let start = max(0, cue.start, from) - from
            let end = (until > 0 ? min(cue.end, until) : cue.end) - from
            guard end - start >= 0.001 else { continue }
            let shown = caps.style.caps ? cue.text.uppercased() : cue.text
            let lines = shown.components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            guard !lines.isEmpty else { continue }
            let n = blocks.count + 1
            blocks.append(([String(n), timestamp(start) + " --> " + timestamp(end)] + lines).joined(separator: "\r\n"))
        }
        return blocks.isEmpty ? "" : blocks.joined(separator: "\r\n\r\n") + "\r\n"
    }

    /// Just the words, one flowing text for a post or a description: no numbers, no times, no line breaks.
    /// Your edits stay, and the commas and full stops a caption style hides come back where the line is untouched.
    static func plainText(_ caps: Captions) -> String {
        var c = caps
        c.absorbEdits()
        let words = c.words.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        if !words.isEmpty { return words.joined(separator: " ") }
        // no words under the lines (shouldn't happen): fall back to the lines themselves
        return caps.cues.map { $0.text.replacingOccurrences(of: "\n", with: " ") }
            .joined(separator: " ")
            .split(separator: " ").joined(separator: " ")
    }

    /// 3725.5 → "01:02:05,500". Rounded to the millisecond, never negative.
    static func timestamp(_ t: Double) -> String {
        let ms = Int((max(0, t) * 1000).rounded())
        let h = ms / 3_600_000, m = ms / 60_000 % 60, s = ms / 1000 % 60, f = ms % 1000
        return String(format: "%02d:%02d:%02d,%03d", h, m, s, f)
    }

    /// "My project.srt"; with several caption tracks the track's language goes in too ("My project (English).srt").
    /// Characters a file name can't hold become "-".
    static func fileName(project: String, language: String? = nil) -> String {
        let bad = CharacterSet(charactersIn: "/\\:?%*|\"<>").union(.newlines).union(.controlCharacters)
        var base = project.components(separatedBy: bad).joined(separator: "-").trimmingCharacters(in: .whitespaces)
        while base.hasPrefix(".") { base.removeFirst() }
        if base.isEmpty { base = "Captions" }
        if let l = language, !l.isEmpty { base += " (\(l))" }
        return base + ".srt"
    }

    /// Writes the .srt into a fresh temporary folder (so the share sheet shows the plain file name) and returns it.
    static func writeSRT(_ text: String, named name: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("CaptionExport", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try Data(text.utf8).write(to: url, options: .atomic)
        return url
    }
}
