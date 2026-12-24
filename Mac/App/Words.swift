import AppKit
import SwiftUI
@testable import Bombocut

/// Captions and transcripts made by listening, on this Mac. The first time it needs one download, so it asks.
@MainActor @Observable
final class WordsJob {
    enum State: Equatable { case none, asks, runs(String, Double?), failed(String) }
    private(set) var state = State.none
    /// What was spoken last time, or the language of the window.
    static var language: String { UserDefaults.standard.string(forKey: "macLanguage") ?? (Tongue.czech ? "cs" : Locale.current.language.languageCode?.identifier).flatMap { CaptionLanguage.item($0) != nil ? $0 : nil } ?? "en" }
    var language = WordsJob.language {
        didSet { UserDefaults.standard.set(language, forKey: "macLanguage") }
    }
    /// Names and words it should know how to write.
    var names: String = UserDefaults.standard.string(forKey: "macNames") ?? "" { didSet { UserDefaults.standard.set(names, forKey: "macNames") } }
    @ObservationIgnored private var task: Task<Void, Never>?
    var runs: Bool { if case .runs = state { true } else { false } }

    static var isReady: Bool { SpeechModels.shared.isReady(.parakeet) }

    func begin(_ s: Session) {
        guard !runs else { return }
        guard s.p.footage.contains(where: { !$0.clip.isOff }) || !s.p.audio.isEmpty else { state = .none; return }
        guard Self.isReady else { state = .asks; return }
        listen(s)
    }
    func later() { state = .none }

    func cancel() {
        task?.cancel()
        task = nil
        if !Self.isReady { SpeechModels.shared.pause(.parakeet) }
        state = .none
    }

    func listen(_ s: Session) {
        task?.cancel()
        s.stage.pause()
        let was = s.p, language = language, names = names, talk = s.start == .talk
        state = .runs(L("Getting ready…", "Připravuju…"), nil)
        task = Task { [weak s] in
            do {
                let words = try await Transcriber.run(project: Transcriber.heard(was), language: language, names: names) { [weak self] p in
                    guard let self, !Task.isCancelled else { return }
                    state = switch p {
                    case .downloading(let f): .runs(L("Downloading speech recognition, only once", "Stahuju rozpoznávání řeči, jen jednou"), f)
                    case .preparingAudio: .runs(L("Reading the sound…", "Čtu zvuk…"), nil)
                    case .loadingModel: .runs(L("Getting ready…", "Připravuju…"), nil)
                    case .listening(let f): .runs(L("Listening and writing…", "Poslouchám a píšu…"), f)
                    }
                }
                guard let s, !Task.isCancelled else { return }
                guard !words.isEmpty else { state = .failed(L("I can't hear anyone speak in this video.", "V tomhle videu neslyším nikoho mluvit.")); return }
                keep(words, s, was, language, off: talk)
                state = .none
                task = nil
            } catch {
                if !Task.isCancelled { state = .failed(inWords(error)); task = nil }
            }
        }
    }

    private func keep(_ words: [CaptionWord], _ s: Session, _ was: Project, _ language: String, off: Bool) {
        let t = Styles.last, k = s.track, seed = UUID()
        s.change(L("Captions", "Titulky")) { p in
            let old = p.captionTracks.indices.contains(k) ? p.captionTracks[k] : nil
            let style = old?.style ?? CaptionPrefs.forNewTrack(t.style, canvas: p.canvas)
            var c = Captions(language: language, words: words, cues: [], style: style, templateID: old?.templateID ?? t.id)
            c.recut()
            // edited meanwhile: the words go where their footage is now
            if was.timingKey != p.timingKey { c = c.remapped(from: was, to: p) }
            for n in c.cues.indices { c.cues[n].id = .made(from: seed.uuidString, "line", String(n)) }
            if off { c.disabled = true }
            if old != nil { p.captionTracks[k] = c } else { p.captionTracks.append(c) }
        }
        s.track = min(k, max(0, s.p.captionTracks.count - 1))
        s.picked = []
        // the first line is seen right away
        if !off, !s.stage.playing, let q = s.captions?.cues.first, s.stage.time < q.start + 0.3 { s.stage.seek(min(q.start + 0.6, (q.start + q.end) / 2)) }
    }
}

extension Session {
    /// The captions in the panel.
    var captions: Captions? { p.captionTracks.indices.contains(track) ? p.captionTracks[track] : p.captionTracks.first }

    /// Changes a caption track. Lines made on the way get the same ids every time it runs (see `change`).
    @discardableResult
    func words(_ what: String, still: Bool = true, _ body: @escaping (inout Captions) -> Void) -> Bool {
        let k = min(track, max(0, p.captionTracks.count - 1))
        return change(what, still: still) { p in
            guard p.captionTracks.indices.contains(k) else { return }
            p.captionTracks[k].keepingIDs(body)
        }
    }

    func rewrite(_ id: UUID, _ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines), k = min(track, max(0, doc.project.captionTracks.count - 1))
        // against what is written, not against the preview of the typing
        guard doc.project.captionTracks.indices.contains(k), let q = doc.project.captionTracks[k].cues.first(where: { $0.id == id }), t != q.text else { return dropPreview() }
        if t.isEmpty { return dropLine(id) }
        words(L("Correct a line", "Opravit titulek")) { c in if let k = c.cues.firstIndex(where: { $0.id == id }) { c.cues[k].correct(t) } }
    }
    func dropLine(_ id: UUID) {
        picked = []
        words(L("Delete a line", "Smazat titulek")) { c in c.absorbEdits(); c.cues.removeAll { $0.id == id } }
    }
    /// Enter: two lines from one, before its `word`th word.
    func breakLine(_ id: UUID, before word: Int) -> UUID? {
        guard let q = captions?.cues.first(where: { $0.id == id }), word > 0, word < q.words.count else { return nil }
        let t = (q.words[word - 1].end + q.words[word].start) / 2
        words(L("Break a line", "Rozdělit titulek")) { $0.splitCue(id, at: t) }
        return captions?.cues.first { $0.start >= t - 0.06 }?.id
    }
    /// Backspace at the start: together with the line before.
    func joinLine(_ id: UUID) -> UUID? {
        guard let before = captions?.previous(before: id)?.id else { return nil }
        words(L("Join lines", "Spojit titulky")) { $0.mergeCue(before) }
        return before
    }
    func replaceAll(_ a: String, _ b: String) -> Int {
        guard !a.isEmpty, let c = captions else { return 0 }
        let n = c.cues.filter { $0.text.range(of: a, options: .caseInsensitive) != nil }.count
        guard n > 0 else { return 0 }
        words(L("Find and replace", "Najít a nahradit")) { c in
            for k in c.cues.indices where c.cues[k].text.range(of: a, options: .caseInsensitive) != nil {
                c.cues[k].correct(c.cues[k].text.replacingOccurrences(of: a, with: b, options: .caseInsensitive))
            }
        }
        return n
    }
    /// A line written by hand at the playhead.
    func writeLine() {
        let t = stage.time, id = UUID(), length = 2.0, tpl = Styles.last, language = words.language
        change(L("Add a line", "Přidat titulek"), still: true) { [track] p in
            if p.captionTracks.isEmpty { p.captionTracks.append(Captions(language: language, words: [], cues: [], style: CaptionPrefs.forNewTrack(tpl.style, canvas: p.canvas), templateID: tpl.id)) }
            let k = min(track, p.captionTracks.count - 1)
            // after the line that is there, up to the next one
            let start = p.captionTracks[k].cues.first { t >= $0.start && t < $0.end }?.end ?? t
            let next = p.captionTracks[k].cues.map(\.start).filter { $0 > start + 0.01 }.min() ?? .infinity
            var q = CaptionCue(start: start, end: min(start + length, next), text: "", words: [])
            guard q.end - q.start > 0.2 else { throw EditError(L("There is no room for another line here.", "Sem se další titulek nevejde.")) }
            q.id = id
            q.setText(L("New line", "Nový titulek"))
            p.captionTracks[k].cues.append(q)
            p.captionTracks[k].cues.sort { $0.start < $1.start }
        }
        // it is there to be written right away
        if captions?.cues.contains(where: { $0.id == id }) == true { write(id, all: true) }
    }

    // MARK: Cutting by the text

    /// Words `r` of the track go from the video too, with the silence that belongs to them.
    func cutWords(_ r: ClosedRange<Int>) {
        let w = spokenWords
        guard w.indices.contains(r.lowerBound), w.indices.contains(r.upperBound) else { return }
        cutOut([Self.stretch(w, r, end: p.duration)], L("Cut words", "Vystřihnout slova"))
    }
    /// From the middle of the pause before to the middle of the pause after, but never far from the words.
    static func stretch(_ w: [CaptionWord], _ r: ClosedRange<Int>, end: Double) -> ClosedRange<Double> {
        let a = w[r.lowerBound].start, b = w[r.upperBound].end
        let from = r.lowerBound > 0 ? max(a - 0.12, (w[r.lowerBound - 1].end + a) / 2) : max(0, a - 0.12)
        let to = r.upperBound + 1 < w.count ? min(max(b, (b + w[r.upperBound + 1].start) / 2), w[r.upperBound + 1].start) : min(end, b + 0.25)
        return min(from, a)...max(to, b)
    }
    /// Stretches of the timeline out, the rest closes up (always: it is about the talk, not about places).
    func cutOut(_ list: [ClosedRange<Double>], _ what: String) {
        guard let first = list.map(\.lowerBound).min() else { return }
        change(what, at: first) { p in
            let was = p
            p.cutOut(list)
            p.musicToEnd(from: was, all: true)
        }
    }
    /// Pauses in the talk longer than `long`, each without what stays of it.
    func pauses(_ long: Double, keep: Double = 0.25) -> [ClosedRange<Double>] {
        let w = spokenWords
        guard w.count > 1 else { return [] }
        return zip(w, w.dropFirst()).compactMap { a, b in b.start - a.end > long ? (a.end + keep / 2)...(b.start - keep / 2) : nil }
    }
}

extension Captions {
    /// Lines made by `body` get ids that come out the same when it runs again.
    mutating func keepingIDs(_ body: (inout Captions) -> Void) {
        let had = Set(cues.map(\.id)), seed = cues.first?.id.uuidString ?? "first"
        body(&self)
        for k in cues.indices where !had.contains(cues[k].id) { cues[k].id = .made(from: seed, "new", String(cues[k].start), cues[k].text) }
    }
    /// Another look for the whole track. How the lines are cut stays the person's (commas, natural breaks); a tall
    /// video keeps short lines.
    mutating func dress(_ t: CaptionTemplate, tall: Bool) {
        let (commas, natural, behind) = (style.punctuation, style.naturalBreaks, style.behindSubject)
        var n = t.style
        (n.punctuation, n.naturalBreaks, n.behindSubject) = (commas, natural, behind)
        if tall, n.stacked != true { n.lines = 1; n.maxChars = min(n.maxChars, CaptionPrefs.shortChars) }
        setStyle(n)
        templateID = t.id
    }
    mutating func setStyle(_ n: CaptionStyle) {
        if (n.lines, n.maxChars, n.punctuation, n.naturalBreaks) != (style.lines, style.maxChars, style.punctuation, style.naturalBreaks), !words.isEmpty { restyle { $0 = n } } else { style = n }
    }
}

extension CaptionCue {
    /// A corrected text. The words that stayed keep their moments, new ones share the place between them.
    mutating func correct(_ t: String) {
        let new = t.split(whereSeparator: \.isWhitespace).map(String.init), old = words
        guard !new.isEmpty, !old.isEmpty else { return setText(t) }
        text = t
        if new.count == old.count {
            for k in new.indices where words[k].text != new[k] { words[k].text = new[k]; words[k].confidence = 1 }
            return
        }
        func key(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .punctuationCharacters) }
        let (n, m) = (new.count, old.count)
        var best = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for i in stride(from: n - 1, through: 0, by: -1) { for j in stride(from: m - 1, through: 0, by: -1) { best[i][j] = key(new[i]) == key(old[j].text) ? best[i + 1][j + 1] + 1 : max(best[i + 1][j], best[i][j + 1]) } }
        var out: [CaptionWord?] = Array(repeating: nil, count: n), i = 0, j = 0
        while i < n, j < m {
            if key(new[i]) == key(old[j].text) { var w = old[j]; w.text = new[i]; out[i] = w; i += 1; j += 1 } else if best[i + 1][j] >= best[i][j + 1] { i += 1 } else { j += 1 }
        }
        i = 0
        while i < n {
            guard out[i] == nil else { i += 1; continue }
            var e = i
            while e < n, out[e] == nil { e += 1 }
            let a = i > 0 ? out[i - 1]!.end : start, b = max(a + 0.02 * Double(e - i), e < n ? out[e]!.start : end)
            let letters = Double(new[i..<e].reduce(0) { $0 + $1.count })
            var at = a
            for k in i..<e { let d = (b - a) * Double(new[k].count) / max(1, letters); out[k] = CaptionWord(text: new[k], start: at, end: at + d, confidence: 1); at += d }
            i = e
        }
        words = out.map { $0! }
    }
    /// A word it wasn't sure about.
    static func isUnsure(_ w: CaptionWord) -> Bool { (w.confidence ?? 1) < 0.55 && w.text.count > 2 }
}
