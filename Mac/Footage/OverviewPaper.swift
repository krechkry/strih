import AppKit
import CoreText

/// The overview as one file (PDF): for a person to go through, and for a model the app isn't connected to. All that is
/// said is in it, a picture beside every part.
extension Overview {
    /// In the person's language.
    private static var czech: Bool { AppLanguage.current == "cs" }
    private static func l(_ en: String, _ cs: String) -> String { czech ? cs : en }

    private static let sounds: [String: String] = [
        "shout": "výkřik", "scream": "křik", "laughter": "smích", "applause": "potlesk", "cheering": "jásot", "booing": "bučení", "whistling": "pískání", "singing": "zpěv", "dog": "pes",
        "bang": "rána", "fireworks": "ohňostroj", "horn": "klakson", "bell": "zvonek", "siren": "siréna", "glasses clink": "přípitek", "thud": "bouchnutí", "slap": "plácnutí",
    ]
    private static func says(_ s: Sign) -> String {
        let by = String(format: "%.1f", abs(s.by)).replacingOccurrences(of: ".", with: czech ? "," : ".")
        switch s.kind {
        case .louder: return l("louder (+\(by) dB)", "hlasitěji (+\(by) dB)")
        case .quieter: return l("quieter (-\(by) dB)", "tišeji (-\(by) dB)")
        case .faster: return l("faster (\(by)x)", "rychleji (\(by)x)")
        case .slower: return l("slower (\(by)x)", "pomaleji (\(by)x)")
        case .pause: return l("pause \(by) s", "pauza \(by) s")
        case .sound: return czech ? sounds[s.name ?? ""] ?? s.name ?? "" : s.name ?? ""
        }
    }

    /// What is said in a part, by one voice after another.
    private static func voices(_ s: Shown, _ a: Double, _ b: Double) -> [(who: String?, text: String)] {
        let said = s.words.indices.filter { let m = (s.words[$0].from + s.words[$0].to) / 2; return m >= a && m < b }
        guard let i = said.first, let j = said.last else { return [] }
        func text(_ r: Range<Int>) -> String { s.words[r].map(\.text).joined(separator: " ") }
        let here = s.runs.compactMap { r -> (who: String?, text: String)? in
            let c = r.words.clamped(to: i..<(j + 1))
            return c.isEmpty ? nil : (s.cast.label(r.who, czech: czech), text(c))
        }
        return here.isEmpty ? [(nil, text(i..<(j + 1)))] : here
    }

    /// "1:05.3": minutes and tenths, a person looks for it in a player.
    static func clock(_ t: Double) -> String {
        let tenths = Int((max(0, t) * 10).rounded()), s = tenths / 10
        let end = String(format: "%02d.%d", s % 60, tenths % 10)
        return s >= 3600 ? String(format: "%d:%02d:", s / 3600, s / 60 % 60) + end : "\(s / 60):" + end
    }

    /// Next to the finished videos, never over another file.
    static func save(_ all: [Shown], _ title: String, to folder: URL, tell: (Double, String) -> Void = { _, _ in }) async throws -> URL {
        let d = try await paper(all, title: title, tell: tell)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let u = Delivery.free(title + l(" overview", " přehled"), "pdf", in: folder)
        try d.write(to: u, options: .atomic)
        return u
    }

    static func paper(_ all: [Shown], title: String, tell: (Double, String) -> Void = { _, _ in }) async throws -> Data {
        guard !all.isEmpty else { throw EditError("there is no footage") }
        let page = CGRect(x: 0, y: 0, width: 595, height: 842), edge = 40.0
        let data = NSMutableData()
        var box = page
        guard let to = CGDataConsumer(data: data), let c = CGContext(consumer: to, mediaBox: &box, [kCGPDFContextTitle: title, kCGPDFContextCreator: "Bombocut"] as CFDictionary) else { throw EditError("the file can't be made") }
        func font(_ size: Double, _ w: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: size, weight: w) }
        func text(_ parts: [(String, NSFont, CGFloat)]) -> NSAttributedString {
            let p = NSMutableParagraphStyle()
            (p.lineSpacing, p.paragraphSpacing) = (1.5, 3)
            let out = NSMutableAttributedString()
            for (t, f, dark) in parts { out.append(NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: NSColor(white: 1 - dark, alpha: 1), .paragraphStyle: p])) }
            return out
        }
        var y = 0.0, open = false
        func turn() { if open { c.endPDFPage() }; c.beginPDFPage(nil); open = true; y = page.height - edge }
        /// Draws as much as fits, gives how high it was and where the rest starts.
        func put(_ s: NSAttributedString, from: Int, x: Double, width: Double, room: Double) -> (high: Double, next: Int) {
            let f = CTFramesetterCreateWithAttributedString(s)
            var fit = CFRange()
            let size = CTFramesetterSuggestFrameSizeWithConstraints(f, CFRange(location: from, length: 0), nil, CGSize(width: width, height: room), &fit)
            guard fit.length > 0 else { return (0, from) }
            let path = CGPath(rect: CGRect(x: x, y: y - size.height.rounded(.up) - 1, width: width, height: size.height.rounded(.up) + 1), transform: nil)
            CTFrameDraw(CTFramesetterCreateFrame(f, CFRange(location: from, length: fit.length), path, nil), c)
            return (size.height + 1, from + fit.length)
        }
        /// Text over the whole width, on as many pages as it needs.
        func wide(_ s: NSAttributedString, after gap: Double, keep: Double = 0) {
            if y - keep < edge { turn() }
            var from = 0
            while from < s.length {
                let r = put(s, from: from, x: edge, width: page.width - 2 * edge, room: y - edge)
                if r.next == from { turn(); continue }
                y -= r.high
                from = r.next
                if from < s.length { turn() }
            }
            y -= gap
        }

        turn()
        wide(text([(title, font(20, .bold), 1)]), after: 4)
        wide(text([(l("Footage at a glance from Bombocut: a frame for every part where the picture changes, beside it the time in the file, what can be measured about the sound and the voice (against the rest of the same file) and what is said.",
                      "Přehled záběrů z Bombocutu: snímek z každého místa, kde se změní obraz, vedle něj čas v souboru, co jde změřit o zvuku a hlasu (proti zbytku stejného souboru) a co se říká."), font(9), 0.6)]), after: 16)
        for (n, s) in all.enumerated() {
            tell(Double(n) / Double(all.count), s.name)
            let f = s.file, day = DateFormatter()
            day.locale = Locale(identifier: czech ? "cs_CZ" : "en_US")
            (day.dateStyle, day.timeStyle) = (.medium, .short)
            var about = [f.shot.map(day.string), f.kind == .photo ? l("photo", "fotka") : clock(f.length), f.kind == .sound ? nil : "\(f.width) x \(f.height)", f.log].compactMap { $0 }
            if let g = f.song { about.append(String(format: "%.0f BPM", g.bpm)) }
            if f.unheard == true { about.append(l("somebody speaks, not written down yet", "někdo mluví, ještě to není přepsané")) }
            wide(text([(s.name == f.name ? s.name : "\(s.name)  \(f.name)", font(13, .bold), 1), ("\n" + about.joined(separator: ", "), font(9), 0.6)]), after: 6, keep: 150)
            guard f.kind != .sound, f.problem == nil else { continue }
            // (one file that can't be read doesn't take the others with it)
            guard let cells = try? await Storyboard.board(s.url, f).cells else {
                wide(text([(l("Its picture can't be read.", "Obraz nejde přečíst."), font(10), 0.75)]), after: 8)
                continue
            }
            for x in cells {
                guard let i = try? await Storyboard.frame(s.url, f, x.at) else { continue }
                let k = min(150.0 / Double(i.width), 150.0 / Double(i.height)), size = CGSize(width: Double(i.width) * k, height: Double(i.height) * k)
                if y - size.height < edge { turn() }
                c.draw(i, in: CGRect(x: edge, y: y - size.height, width: size.width, height: size.height))
                var parts: [(String, NSFont, CGFloat)] = f.kind == .photo ? [] : [("\(clock(x.from)) \(l("to", "až")) \(clock(x.to))", font(10, .semibold), 1), ("   \(l("picture", "snímek")) \(clock(x.at))\n", font(9), 0.6)]
                let signs = s.signs.filter { $0.from >= x.from && $0.from < x.to }
                if !signs.isEmpty { parts.append((signs.map { "\(clock($0.from)) \(says($0))" }.joined(separator: ", ") + "\n", font(9, .medium), 0.75)) }
                let said = s.words.filter { let m = ($0.from + $0.to) / 2; return m >= x.from && m < x.to }
                if !said.isEmpty {
                    for (k, p) in voices(s, x.from, x.to).enumerated() {
                        if let w = p.who { parts.append(((k > 0 ? "\n" : "") + w + "  ", font(9, .semibold), 0.75)) }
                        parts.append((p.text, font(10.5), 1))
                    }
                }
                let t = text(parts), column = edge + size.width + 14, high = size.height, top = y
                var from = 0, first = true
                while from < t.length {
                    let r = put(t, from: from, x: column, width: page.width - column - edge, room: y - edge)
                    if r.next == from { turn(); first = false; continue }
                    y -= r.high
                    from = r.next
                    if from < t.length { turn(); first = false }
                }
                y = (first ? min(y, top - high) : y) - 10
            }
            y -= 8
        }
        if open { c.endPDFPage() }
        c.closePDF()
        return data as Data
    }
}
