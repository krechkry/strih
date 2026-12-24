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

    /// What the captions are made of: everything, the marked stretch, or the picked clips and sounds.
    private(set) var scope = Scope.all
    /// They come on a track of their own, next to the captions that are there.
    private(set) var fresh = false

    func begin(_ s: Session, _ what: Scope = .all, fresh: Bool = false) {
        guard !runs else { return }
        guard s.p.footage.contains(where: { !$0.clip.isOff }) || !s.p.audio.isEmpty else { state = .none; return }
        (scope, self.fresh) = (what, fresh && !s.p.captionTracks.isEmpty)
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
        let was = s.p, language = language, names = names, scope = fresh ? scope : s.whole(scope)
        // (what is only read, for cutting by it, isn't shown in the picture)
        let hidden = s.p.rig != nil && s.captions?.disabled != false && !fresh, talk = s.start == .talk || hidden
        let row = fresh ? nil : s.track
        state = .runs(L("Getting ready…", "Připravuju…"), nil)
        task = s.job { [weak s] in
            do {
                let words = try await Self.hear(was, scope, language: language, names: names) { [weak self] p in
                    guard let self, !Task.isCancelled else { return }
                    state = switch p {
                    case .downloading(let f): .runs(L("Downloading speech recognition, only once", "Stahuju rozpoznávání řeči, jen jednou"), f)
                    case .preparingAudio: .runs(L("Reading the sound…", "Čtu zvuk…"), nil)
                    case .loadingModel: .runs(L("Getting ready…", "Připravuju…"), nil)
                    case .listening(let f): .runs(L("Listening and writing…", "Poslouchám a píšu…"), f)
                    }
                }
                guard let s, !Task.isCancelled else { return }
                // (words around a marked stretch are heard too, they don't count)
                guard words.contains(where: { w in scope.part.map { (w.start + w.end) / 2 >= $0.lowerBound && (w.start + w.end) / 2 < $0.upperBound } ?? true }) else {
                    let why = switch scope {
                    case .all: L("I can't hear anyone speak in this video.", "V tomhle videu neslyším nikoho mluvit.")
                    case .part: L("I can't hear anyone speak in the marked part. The captions stay as they were.", "V označeném úseku neslyším nikoho mluvit. Titulky zůstaly, jak byly.")
                    case .picked: L("I can't hear anyone speak in what is selected. The captions stay as they were.", "V tom, co je vybrané, neslyším nikoho mluvit. Titulky zůstaly, jak byly.")
                    }
                    state = .failed(why)
                    return
                }
                keep(words, s, was, language, scope, on: row, off: talk)
                state = .none
                task = nil
            } catch {
                if !Task.isCancelled { state = .failed(inWords(error)); task = nil }
            }
        }
    }

    /// Only what is needed is listened to, so a short stretch of a long video is done soon. Some seconds around a marked
    /// stretch are heard too, twice from different places (`TwoListens`): a word on its edge is understood whole and
    /// nothing is left out. In a whole video the places where nothing was heard are listened to once more.
    static func hear(_ p: Project, _ scope: Scope, language: String, names: String, phase: @escaping @MainActor (Transcriber.Phase) -> Void) async throws -> [CaptionWord] {
        func listen(_ q: Project, _ r: ClosedRange<Double>, _ how: @escaping @MainActor (Transcriber.Phase) -> Void = { _ in }) async throws -> [CaptionWord] {
            try await Transcriber.run(project: Transcriber.heard(q.near(r)), language: language, names: names, range: r, phase: how)
        }
        switch scope {
        case .all:
            var words = try await Transcriber.run(project: Transcriber.heard(p), language: language, names: names) { x in if case .listening(let f) = x { phase(.listening(f * 0.9)) } else { phase(x) } }
            let holes = TwoListens.holes(words, of: p.duration).filter { p.sounds(in: $0) }
            for (k, h) in holes.enumerated() {
                try Task.checkCancellation()
                phase(.listening(0.9 + 0.1 * Double(k) / Double(holes.count)))
                // (a place that can't be read again is no reason to lose the rest)
                let more = ((try? await listen(p, max(0, h.lowerBound - 0.4)...min(p.duration, h.upperBound + 0.4))) ?? []).filter { let m = ($0.start + $0.end) / 2; return m > h.lowerBound && m < h.upperBound }
                if TwoListens.isSpeech(more) { words = TwoListens.merged(words, more) }
            }
            try Task.checkCancellation()
            return words
        case .part(let r):
            var words: [CaptionWord] = []
            let some = TwoListens.windows(r, of: p.duration)
            for (k, w) in some.enumerated() {
                let n = Double(some.count)
                words = TwoListens.merged(words, try await listen(p, w) { x in
                    switch x {
                    case .listening(let f): phase(.listening((Double(k) + f) / n))
                    default: if k == 0 { phase(x) }
                    }
                })
            }
            return words
        case .picked(let ids):
            let places = p.stretches(scope), heard = p.hearing(only: ids)
            // (what is close together is listened to at once, there is silence between)
            let some: [ClosedRange<Double>] = places.reduce(into: []) { out, r in if let l = out.last, r.lowerBound - l.upperBound < 3 { out[out.count - 1] = l.lowerBound...max(l.upperBound, r.upperBound) } else { out.append(r) } }
            let all = max(0.1, some.reduce(0) { $0 + $1.long })
            var words: [CaptionWord] = [], done = 0.0
            for r in some {
                let before = done / all, own = r.long / all, first = done == 0
                words += try await listen(heard, r) { x in
                    switch x {
                    case .listening(let f): phase(.listening(before + own * f))
                    case .downloading: phase(x)
                    default: if first { phase(x) }
                    }
                }
                done += r.long
            }
            return CaptionFit.words(words, into: places)
        }
    }

    private func keep(_ words: [CaptionWord], _ s: Session, _ was: Project, _ language: String, _ scope: Scope, on row: Int?, off: Bool) {
        let t = row == nil ? Self.other(than: s.p) : Styles.last, seed = UUID(), whole = scope == .all
        var made: [UUID] = [], others = false, k = Int.max
        let ok = s.change(L("Captions", "Titulky")) { p in
            // (the track it was started for, wherever it is by now)
            k = row.flatMap { p.track($0, of: was) } ?? (was.captionTracks.isEmpty && row != nil ? 0 : Int.max)
            let old = p.captionTracks.indices.contains(k) ? p.captionTracks[k] : nil
            var style = old?.style ?? CaptionPrefs.forNewTrack(t.style, canvas: p.canvas)
            // (two tracks at once: the new one stands a line above, not over the other)
            if old == nil { style.y = p.freeHeight(style.y) }
            var c = Captions(language: language, words: words, cues: [], style: style, templateID: old?.templateID ?? t.id)
            if whole {
                c.recut()
                // edited meanwhile: the words go where their footage is now
                if was.timingKey != p.timingKey { c = c.remapped(from: was, to: p) }
                for n in c.cues.indices { c.cues[n].id = .made(from: seed.uuidString, "line", String(n)) }
                made = c.cues.map(\.id)
            } else {
                var said = words, places = was.stretches(scope)
                if case .picked(let ids) = scope { (said, places) = was.follow(said, of: ids, to: p) }
                else if was.timingKey != p.timingKey { (said, places) = (c.remapped(from: was, to: p).words, was.moved(places, to: p)) }
                if let old { c = old } else { c.words = [] }
                made = c.renew(said, in: places, seed: seed)
                guard !made.isEmpty else { throw EditError(L("There are no words left in it, so the captions stay as they were.", "Nezbylo v tom žádné slovo, titulky zůstaly, jak byly.")) }
                others = c.cues.count > made.count
            }
            // (a word written down a little late must not go on after the video ends)
            let end = p.duration, new = Set(made)
            for n in c.cues.indices where c.cues[n].end > end && c.cues[n].start < end - 0.1 && new.contains(c.cues[n].id) { c.cues[n].end = end }
            if off { c.disabled = true }
            if old != nil { p.captionTracks[k] = c } else { p.captionTracks.append(c) }
        }
        guard ok, !s.isAway else { return }
        s.track = min(k, max(0, s.p.captionTracks.count - 1))
        // (what it was made for stays picked, so it can be made again the same way)
        if whole { s.picked = [] } else {
            let n = Tongue.count(made.count, ("line", "lines"), ("titulek", "titulky", "titulků"))
            let what = scope.part != nil ? L("Captions only in the marked part: ", "Titulky jen v označeném úseku: ") : L("Captions only for what is selected: ", "Titulky jen pro vybrané: ")
            Desk.shared.say(what + n + "." + (others ? L(" The others stayed.", " Ostatní zůstaly.") : ""))
        }
        guard let q = s.captions?.cues.first(where: { $0.id == made.first }) else { return }
        // the first line is seen right away
        if !off, !s.stage.playing, whole ? s.stage.time < q.start + 0.3 : !(q.start...q.end).contains(s.stage.time) { s.stage.seek(min(q.start + 0.6, (q.start + q.end) / 2)) }
    }
}

extension WordsJob {
    /// The look a second track starts with: the last one used, unless a track wears it already (then the two read apart).
    static func other(than p: Project) -> CaptionTemplate {
        let used = Set(p.captionTracks.compactMap(\.templateID))
        return used.contains(Styles.last.id) ? CaptionTemplate.builtIns.first { !used.contains($0.id) } ?? Styles.last : Styles.last
    }

    /// One line heard once more, with a few seconds around it for the sense. Only its words change.
    func again(_ s: Session, _ q: CaptionCue) {
        guard !runs, Self.isReady, let c = s.captions else { return }
        s.stage.pause()
        let was = s.p, k = min(s.track, max(0, s.p.captionTracks.count - 1)), names = names, r = q.start...max(q.start + 0.2, q.end)
        s.work(L("Listening to the line again", "Poslouchám titulek znovu")) { w in
            let heard = try await Self.hear(was, .part(r), language: c.language, names: names) { x in if case .listening(let f) = x { w.part = f } }
            try Task.checkCancellation()
            guard let k = s.p.track(k, of: was) else { throw EditError(L("The line is gone.", "Titulek už tu není.")) }
            guard s.p.timingKey == was.timingKey else { throw EditError(L("The video changed meanwhile. Try it once more.", "Video se mezitím změnilo. Zkus to ještě jednou.")) }
            var found = true
            s.change(L("Listen to a line again", "Poslechnout titulek znovu"), still: true) { p in
                guard p.captionTracks.indices.contains(k) else { return }
                p.captionTracks[k].keepingIDs { found = $0.replaceWords(ofCue: q.id, with: heard) }
            }
            if !found { Desk.shared.say(L("I can't hear any words there. The line stayed as it was.", "Žádná slova tam neslyším. Titulek zůstal, jak byl.")) }
        }
    }
}

extension Session {
    /// The captions in the panel.
    var captions: Captions? { p.captionTracks.indices.contains(track) ? p.captionTracks[track] : p.captionTracks.first }

    /// A stretch in whole lines of the captions that are there (see `Captions.whole`).
    func whole(_ x: Scope) -> Scope { if case .part(let r) = x, let c = captions { .part(c.whole(r)) } else { x } }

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
        let some = Set(lines(with: a)), n = some.count
        guard n > 0 else { return 0 }
        words(L("Find and replace", "Najít a nahradit")) { c in
            for k in c.cues.indices where some.contains(c.cues[k].id) && c.cues[k].text.range(of: a, options: .caseInsensitive) != nil {
                c.cues[k].correct(c.cues[k].text.replacingOccurrences(of: a, with: b, options: .caseInsensitive))
            }
        }
        return n
    }
    /// Lines where this is written, in the marked part when there is one.
    func lines(with a: String) -> [UUID] {
        guard !a.isEmpty, let c = captions else { return [] }
        return (part.map { linesIn($0) } ?? c.cues).filter { $0.text.range(of: a, options: .caseInsensitive) != nil }.map(\.id)
    }
    /// Lines of the marked part: whole ones, most of which lies in it.
    func linesIn(_ r: ClosedRange<Double>) -> [CaptionCue] {
        guard let c = captions else { return [] }
        let w = c.whole(r)
        return c.cues.filter { let m = ($0.start + $0.end) / 2; return m >= w.lowerBound && m <= w.upperBound }
    }
    /// What was said in the marked part, or everything, as plain text.
    var plainCaptions: String {
        guard var c = captions else { return "" }
        if let r = part { c.cues = linesIn(r); c.words = c.cues.flatMap(\.words) }
        return CaptionExport.plainText(c)
    }
    func dropCaptions() {
        let k = min(track, p.captionTracks.count - 1)
        guard let r = part else { return dropTrack(max(0, k)) }
        let gone = linesIn(r), ids = Set(gone.map(\.id)), n = gone.count
        guard n > 0 else { return Desk.shared.say(L("There are no captions in the marked part.", "V označeném úseku žádné titulky nejsou.")) }
        words(L("Delete captions of the marked part", "Smazat titulky v označeném úseku")) { c in
            c.absorbEdits()
            let some = c.cues.filter { ids.contains($0.id) }.map { $0.start...max($0.start, $0.end) }
            c.cues.removeAll { ids.contains($0.id) }
            c.words.removeAll { w in let m = (w.start + w.end) / 2; return some.contains { $0.contains(m) } }
        }
        picked.subtract(ids)
        Desk.shared.say(L("\(n) lines of the marked part are deleted. The others stay.", "Smazáno v označeném úseku: \(Tongue.count(n, ("", ""), ("titulek", "titulky", "titulků"))). Ostatní zůstaly."))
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
        let list = [Self.stretch(w, r, end: p.duration)], shots = p.wordless(w, film: film).map(\.at)
        let lost = cutOut(Cleaning.crumbless(list, kept: Cleaning.kept(w, shots), cuts: p.clipStarts + [p.duration]), L("Cut words", "Vystřihnout slova"))
        if lost > 0 { Desk.shared.say(Self.alone(lost)) }
    }
    /// Shots that lay over what was cut out.
    static func alone(_ n: Int) -> String {
        L(n == 1 ? "The shot over the deleted words waits in Media again." : "\(n) shots over the deleted words wait in Media again.",
          n == 1 ? "Záběr, který šel přes smazaná slova, čeká zase v Médiích." : "Přes smazaná slova \(n < 5 ? "šly" : "šlo") \(Tongue.count(n, ("", ""), ("záběr", "záběry", "záběrů"))), \(n < 5 ? "čekají" : "čeká") zase v Médiích.")
    }
    static func stretch(_ w: [CaptionWord], _ r: ClosedRange<Int>, end: Double) -> ClosedRange<Double> { Cleaning.stretch(w, r, end: end) }
    /// Stretches of the timeline out, the rest closes up (always: it is about the talk, not about places). In a vlog a
    /// shot that was shown to what went goes with it; returns how many did.
    @discardableResult
    func cutOut(_ list: [ClosedRange<Double>], _ what: String) -> Int {
        guard let first = list.map(\.lowerBound).min(), !rigLocked() else { return 0 }
        // (the marked part stays around what is left of it)
        let shut = p.locked, alone = p.isVlog ? p.leftAlone(list) : []
        let ok = shortening(to: range.flatMap { $0.without(list) }) {
            if p.isRigged { return change(what, at: first, settled: true) { $0.cutThrough(list) } }
            return change(what, at: first) { p in
                let was = p
                p.overlays.removeAll { alone.contains($0.id) }
                p.cutOut(list)
                p.keepLooks(since: was, settled: false, but: shut)
                p.musicToEnd(from: was, all: true)
            }
        }
        return ok ? alone.count : 0
    }
    /// Pauses in the talk longer than `long` and the "um"s, each without what stays of it: of the picked clips, of the marked
    /// part, or of everything.
    func loose(_ long: Double) -> Cleaning {
        let w = spokenWords, shots = p.wordless(w, film: film).map(\.at)
        let all = Cleaning.find(w, end: p.duration, cuts: p.clipStarts, shots: shots, pause: long, repeats: false), x = talkScope
        return x == .all ? all : all.only(in: p.stretches(x))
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
