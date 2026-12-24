import Foundation

/// Everything written that goes with a video: captions as files, what is said as a text, the description for the post.
@MainActor
enum Papers {
    enum Kind: String, CaseIterable { case srt, vtt, text, transcript, description, chapters }

    static func save(_ doc: ProjectDoc, _ what: [String], text: String?, to folder: URL? = nil) throws -> [URL] {
        let kinds = try what.map { w -> Kind in
            guard let k = Kind(rawValue: w) else { throw EditError("\"what\" is a list of \(Kind.allCases.map(\.rawValue).joined(separator: ", "))") }
            return k
        }
        guard !kinds.isEmpty else { throw EditError("\"what\" is a list of \(Kind.allCases.map(\.rawValue).joined(separator: ", "))") }
        let p = doc.project, called = Delivery.name(of: doc), tracks = p.captionTracks.filter { !$0.isOff }, to = folder ?? Delivery.folder(of: doc)
        var made: [(name: String, ext: String, text: String)] = []
        for k in kinds {
            if k == .description {
                guard let t = text?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { throw EditError("\"text\" is missing, write the description") }
                made.append((called + " popis", "txt", t + "\n"))
                continue
            }
            if k == .chapters {
                guard let c = Chapters(p) else { throw EditError("the video has no parts yet, make them with edit: parts") }
                made.append((called + " kapitoly", "txt", c.text + "\n"))
                continue
            }
            guard !tracks.isEmpty else { throw EditError("there are no captions yet, add them with captions first") }
            for t in tracks {
                let name = called + (tracks.count > 1 ? " (\(t.language))" : "")
                switch k {
                case .srt: made.append((name, "srt", CaptionExport.srt(t, duration: p.duration)))
                case .vtt: made.append((name, "vtt", vtt(CaptionExport.srt(t, duration: p.duration))))
                case .text: made.append((name + " text", "txt", CaptionExport.plainText(t) + "\n"))
                default: made.append((name + " přepis", "txt", paragraphs(t)))
                }
            }
        }
        try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
        return try made.map { m in
            let u = Delivery.free(m.name, m.ext, in: to)
            try Data(m.text.utf8).write(to: u, options: .atomic)
            return u
        }
    }

    /// WebVTT is SubRip with a head, dots before the milliseconds and `&`, `<`, `>` written out.
    nonisolated static func vtt(_ srt: String) -> String {
        "WEBVTT\n\n" + srt.replacingOccurrences(of: "\r\n", with: "\n").split(separator: "\n", omittingEmptySubsequences: false).map { l -> String in
            if l.contains(" --> ") { return l.replacingOccurrences(of: ",", with: ".") }
            return l.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;")
        }.joined(separator: "\n")
    }

    /// "1:05" or "1:02:05", as YouTube wants chapters.
    nonisolated static func clock(_ t: Double) -> String {
        let s = Int(max(0, t))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }

    /// The words of the captions in paragraphs, a new one after a pause or about half a minute, with the time in front.
    static func paragraphs(_ t: Captions) -> String {
        var c = t
        c.absorbEdits()
        let words = c.words.isEmpty ? c.cues.flatMap(\.words) : c.words
        var out: [String] = [], line: [String] = [], from = 0.0, last = 0.0
        for w in words {
            let ended = line.last.map { $0.last.map { ".?!".contains($0) } ?? false } ?? false
            if !line.isEmpty, w.start - last > 1.5 || (ended && w.start - from > 25) || w.start - from > 60 { out.append("\(clock(from))  \(line.joined(separator: " "))"); line = [] }
            if line.isEmpty { from = w.start }
            line.append(w.text)
            last = w.end
        }
        if !line.isEmpty { out.append("\(clock(from))  \(line.joined(separator: " "))") }
        return out.joined(separator: "\n\n") + "\n"
    }

    /// One file of footage for a model, short enough to read hours of it: sentences with their word numbers, and what was
    /// heard between them.
    static func sentences(_ doc: ProjectDoc, _ src: String, from: Int? = nil, to: Int? = nil) throws -> String {
        let s = try doc.file(src), a = max(1, from ?? 1), b = min(s.words.count, to ?? a + 2999)
        guard !s.words.isEmpty else { return "\(s.name) has no transcript yet" }
        guard a <= b else { throw EditError("\(s.name) has words 1 to \(s.words.count)") }
        var sounds = (Footage.known(s)?.sounds ?? []).filter { $0.sure > 0.6 && $0.to >= s.words[a - 1].from && $0.from <= s.words[b - 1].to }[...]
        let cast = Assistant.cast(doc), runs = cast.isMore ? cast.runs(Footage.key(s) ?? "", s.words) : []
        // (another voice starts a line of its own)
        let turns = Set(runs.map(\.words.upperBound))
        var out: [String] = [], start = a, voice = 0
        for k in a...b {
            let w = s.words[k - 1], next = k < b ? s.words[k].from : .infinity
            let ended = w.text.last.map { ".?!".contains($0) } ?? false
            guard ended || next - w.to > 0.8 || k - start >= 39 || turns.contains(k) else { continue }
            let first = s.words[start - 1]
            while let x = sounds.first, x.from < first.from { out.append("   (\(x.name) \(x.from.short))"); sounds.removeFirst() }
            while voice < runs.count, runs[voice].words.upperBound < start { voice += 1 }
            let who = voice < runs.count ? cast.tag(runs[voice].who) + ": " : ""
            out.append("\(start)-\(k) \(clock(first.from)) \(who)\(s.words[(start - 1)...(k - 1)].map(\.text).joined(separator: " "))" + (next - w.to > 1.5 && next < .infinity ? " (\((next - w.to).short) s)" : ""))
            start = k + 1
        }
        for x in sounds { out.append("   (\(x.name) \(x.from.short))") }
        return "\(s.name), words \(a) to \(b) of \(s.words.count)\n" + Assistant.voices(s, cast) + out.joined(separator: "\n") + (b < s.words.count ? "\n(go on from word \(b + 1))" : "")
    }
}
