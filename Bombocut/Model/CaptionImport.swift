import Foundation
import NaturalLanguage

/// Captions into the app: a SubRip (.srt) file read into caption lines. The file's times are taken as timeline
/// seconds (the same way CaptionExport writes them), so a file made for this video lands where it belongs.
enum CaptionImport {
    /// One block of the file: when it shows and what it says ("\n" between its lines).
    struct Cue: Equatable {
        var start: Double
        var end: Double
        var text: String
    }

    /// What can go wrong, said the way a person reads it.
    enum Failure: Error, Equatable, LocalizedError {
        /// Nothing readable as text, or nothing in it looks like an SRT time line.
        case notSRT
        /// Times are there, but no block has any words.
        case noLines
        /// Every line starts after the end of the video.
        case pastEnd

        var errorDescription: String? {
            switch self {
            case .notSRT: return loc("This file isn't an SRT subtitle file.")
            case .noLines: return loc("No subtitle lines found in the file.")
            case .pastEnd: return loc("The subtitles start after the video ends.")
            }
        }
    }

    /// How imported lines go into a track that already has some.
    enum Mode: Equatable {
        /// A new captions track (or the first one).
        case newTrack
        /// The lines of the track at this index are swapped for the file's.
        case replace(Int)
        /// The file's lines join the track at this index; where they overlap, the file's lines win.
        case add(Int)
    }

    // MARK: Reading the file

    /// The file's bytes as text: UTF-8 (with or without a BOM), UTF-16 with a BOM, and otherwise Windows-1250 (old
    /// Czech and Slovak subtitle files). nil when it isn't text at all.
    static func decode(_ data: Data) -> String? {
        let b = [UInt8](data.prefix(3))
        if b.count >= 2, b[0] == 0xFF, b[1] == 0xFE { return String(data: data, encoding: .utf16LittleEndian).map(dropBOM) }
        if b.count >= 2, b[0] == 0xFE, b[1] == 0xFF { return String(data: data, encoding: .utf16BigEndian).map(dropBOM) }
        if let s = String(data: data, encoding: .utf8) { return dropBOM(s) }
        // a zero byte means a binary file (a video picked by mistake), not an old text encoding
        if data.contains(0) { return nil }
        return String(data: data, encoding: .windowsCP1250)
    }

    private static func dropBOM(_ s: String) -> String {
        s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s
    }

    /// The blocks of an SRT text, in time order. Forgiving: CRLF or LF, a comma or a full stop before the
    /// milliseconds, hours left out, missing or wrong block numbers, extra blank lines, and the usual tags
    /// (`<i>`, `<b>`, `<font …>`, `{\an8}`) are all fine. A block whose time can't be read is skipped.
    static func parse(_ text: String) throws -> [Cue] {
        let lines = dropBOM(text)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var cues: [Cue] = []
        var sawTime = false
        var i = 0
        while i < lines.count {
            guard let (start, end) = timing(lines[i]) else { i += 1; continue }
            sawTime = true
            i += 1
            var body: [String] = []
            while i < lines.count {
                let line = lines[i]
                if line.trimmingCharacters(in: .whitespaces).isEmpty { break }
                // a block without the blank line before the next one: its number and time line start the next block
                if timing(line) != nil { break }
                if i + 1 < lines.count, isNumber(line), timing(lines[i + 1]) != nil { break }
                body.append(line)
                i += 1
            }
            let text = body.map(clean).filter { !$0.isEmpty }.joined(separator: "\n")
            guard !text.isEmpty, end > start else { continue }
            cues.append(Cue(start: start, end: end, text: text))
        }
        guard sawTime else { throw Failure.notSRT }
        guard !cues.isEmpty else { throw Failure.noLines }
        return cues.sorted { $0.start < $1.start }
    }

    /// Reads a file picked by the user (it may sit outside the app, so access is asked for first).
    static func read(_ url: URL) throws -> [Cue] {
        let open = url.startAccessingSecurityScopedResource()
        defer { if open { url.stopAccessingSecurityScopedResource() } }
        return try parse(data: Data(contentsOf: url))
    }

    /// The file's bytes: decoded, then read.
    static func parse(data: Data) throws -> [Cue] {
        guard let text = decode(data) else { throw Failure.notSRT }
        return try parse(text)
    }

    /// "00:01:02,500 --> 00:01:04,000" (and its loose spellings) → seconds. nil when the line isn't a time line.
    static func timing(_ line: String) -> (Double, Double)? {
        let parts = line.components(separatedBy: "-->")
        guard parts.count == 2,
              let a = seconds(parts[0]),
              // positions after the end time ("X1:40 X2:600") are left out
              let b = seconds(parts[1].trimmingCharacters(in: .whitespaces).components(separatedBy: " ").first ?? "")
        else { return nil }
        return (a, b)
    }

    /// "01:02:05,500", "1:02:05.5", "02:05,500" → seconds.
    static func seconds(_ s: String) -> Double? {
        let t = s.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return nil }
        let main: Substring, frac: Substring
        if let sep = t.lastIndex(where: { $0 == "," || $0 == "." }) {
            main = t[..<sep]
            frac = t[t.index(after: sep)...]
        } else {
            main = Substring(t)
            frac = ""
        }
        let hms = main.split(separator: ":", omittingEmptySubsequences: false)
        guard (2...3).contains(hms.count), hms.allSatisfy({ !$0.isEmpty && $0.allSatisfy(\.isDigit09) }),
              frac.allSatisfy(\.isDigit09), frac.count <= 3 else { return nil }
        let n = hms.compactMap { Double($0) }
        let (h, m, sec) = n.count == 3 ? (n[0], n[1], n[2]) : (0, n[0], n[1])
        guard m < 60, sec < 60 else { return nil }
        let ms = frac.isEmpty ? 0 : Double(frac)! / pow(10, Double(frac.count))
        return h * 3600 + m * 60 + sec + ms
    }

    private static func isNumber(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        return !t.isEmpty && t.allSatisfy(\.isDigit09)
    }

    /// A text line without its tags and outer spaces.
    static func clean(_ line: String) -> String {
        var s = line
        // HTML-like tags: <i>, </b>, <font color="…">, <u>
        s = s.replacingOccurrences(of: "<[^>]{1,60}>", with: "", options: .regularExpression)
        // ASS overrides: {\an8}, {\i1}
        s = s.replacingOccurrences(of: "\\{\\\\[^}]{0,60}\\}", with: "", options: .regularExpression)
        return s.replacingOccurrences(of: "\t", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    // MARK: Into captions

    /// A caption track from the file's blocks: each block one line, its words spread over it like a typed line,
    /// so they can be edited, split and merged like generated ones. Lines starting after the video's end are left
    /// out and the last one is cut at the end. The block starts are kept as hand splits, so a new cut (other line
    /// length in Style) still breaks where the file did.
    static func captions(_ cues: [Cue], language: String, style: CaptionStyle, templateID: UUID?,
                         duration: Double) throws -> Captions {
        let lines = fitted(cues, duration: duration)
        guard !lines.isEmpty else { throw Failure.pastEnd }
        var c = Captions(language: language, words: lines.flatMap(\.words), cues: lines, style: style,
                         templateID: templateID, cuts: Array(lines.dropFirst().map(\.start)))
        c.limitWords()
        return c
    }

    /// The file's lines joined into an existing track. Where a new line overlaps an old one, the old one goes (one
    /// line shows at a time); the rest of the track, its style and its edits stay.
    static func adding(_ cues: [Cue], to caps: Captions, duration: Double) throws -> Captions {
        let lines = fitted(cues, duration: duration)
        guard !lines.isEmpty else { throw Failure.pastEnd }
        var c = caps
        c.absorbEdits()
        func overlaps(_ a: Double, _ b: Double) -> Bool { lines.contains { a < $0.end - 0.001 && b > $0.start + 0.001 } }
        let keep = c.cues.filter { !overlaps($0.start, $0.end) }
        let gone = c.cues.filter { overlaps($0.start, $0.end) }.map { ($0.start, $0.end) } + lines.map { ($0.start, $0.end) }
        c.words = (c.words.filter { w in let m = (w.start + w.end) / 2; return !gone.contains { m >= $0.0 && m <= $0.1 } }
                   + lines.flatMap(\.words)).sorted { $0.start < $1.start }
        // (the file's lines with more words than this track shows at once come in several)
        c.cues = (keep + lines.flatMap { CaptionCutter.limited($0, style: c.style) }).sorted { $0.start < $1.start }
        c.cuts = Array(Set((c.cuts ?? []) + lines.map(\.start).filter { $0 > 0 })).sorted()
        return c
    }

    /// Caption lines in time order, no two overlapping (a line ends where the next starts), inside the video.
    private static func fitted(_ cues: [Cue], duration: Double) -> [CaptionCue] {
        var out: [CaptionCue] = []
        let sorted = cues.sorted { $0.start < $1.start }
        for (k, c) in sorted.enumerated() {
            let start = max(0, c.start)
            var end = c.end
            if duration > 0 { end = min(end, duration) }
            if k + 1 < sorted.count { end = min(end, max(start, sorted[k + 1].start)) }
            guard end - start >= 0.05 else { continue }
            var line = CaptionCue(start: start, end: end, text: c.text, words: [])
            line.setText(c.text)
            out.append(line)
        }
        return out
    }

    /// The language the lines are written in, when the phone can tell and the app has captions in it.
    static func guessLanguage(_ cues: [Cue]) -> String? {
        let sample = cues.prefix(200).map(\.text).joined(separator: " ")
        let r = NLLanguageRecognizer()
        r.processString(sample)
        guard let code = r.dominantLanguage?.rawValue else { return nil }
        let base = String(code.prefix(while: { $0 != "-" }))
        let known = Set(CaptionLanguage.all.map(\.code))
        if known.contains(code) { return code }
        if known.contains(base) { return base }
        // Norwegian Bokmål
        if base == "nb", known.contains("no") { return "no" }
        return nil
    }
}

private extension Character {
    /// 0 to 9 only (not other scripts' digits).
    var isDigit09: Bool { ("0"..."9").contains(self) }
}
