import Foundation

/// The parts of a video read off what is said and where it is cut. Only when that is plain: long stretches where
/// somebody talks and long ones where nobody does, with a cut between them. Otherwise there is no proposal.
struct PartsGuess {
    enum Kind: Equatable {
        case intro, talk, interview, show, end
        var name: String {
            switch self {
            case .intro: L("Intro", "Úvod")
            case .talk: L("Talk", "Povídání")
            case .interview: L("Interview", "Rozhovor")
            case .show: L("Show", "Ukázka")
            case .end: L("End", "Závěr")
            }
        }
        /// The same kind looks the same wherever it comes.
        var color: Int { switch self { case .intro: 0; case .interview: 1; case .show: 2; case .end: 3; case .talk: 4 } }
    }
    struct Part: Equatable { var kind: Kind, start: Double }
    /// A word where it is heard on the timeline. `who`: the number of the voice, when somebody can tell.
    struct Said: Equatable { var from: Double, to: Double, who: Int? = nil }
    enum Answer: Equatable { case parts([Part]), unheard, unsure }

    static func find(_ said: [Said], cuts: [Double], duration: Double) -> [Part]? {
        guard duration >= 30, said.count >= 20 else { return nil }
        // a pause this long is a part of its own, a shorter one belongs to the talk
        let pause = max(6, duration * 0.04), short = max(8, duration * 0.05)
        var talks: [(from: Double, to: Double, words: [Said])] = []
        for w in said.sorted(by: { $0.from < $1.from }) {
            if let l = talks.last, w.from - l.to < pause { talks[talks.count - 1].to = max(l.to, w.to); talks[talks.count - 1].words.append(w) } else { talks.append((w.from, w.to, [w])) }
        }
        // a few words in the middle of pictures are no talk, but nobody can tell what they are
        guard talks.allSatisfy({ $0.to - $0.from >= short && Double($0.words.count) >= ($0.to - $0.from) * 0.4 }) else { return nil }

        // it has to change on a cut, otherwise it is one shot that goes on
        func cut(_ a: Double, _ b: Double, _ near: Double) -> Double? { cuts.filter { $0 >= a && $0 <= b }.min { abs($0 - near) < abs($1 - near) } }
        var out: [Part] = []
        func quiet(_ start: Double, _ end: Double, _ k: Kind) -> Bool {
            guard end - start >= pause * 0.7 else { return false }
            out.append(Part(kind: k, start: start))
            return true
        }
        func isShort(_ d: Double) -> Bool { d <= duration * 0.3 }
        for (k, t) in talks.enumerated() {
            let before = k > 0 ? talks[k - 1].to : 0
            var start = 0.0
            if t.from - before >= pause {
                guard let begin = k == 0 ? 0 : cut(before - 0.2, before + 3, before), let end = cut(t.from - 3, t.from + 0.2, t.from), quiet(begin, end, k == 0 && isShort(end) ? .intro : .show) else { return nil }
                start = end
            }
            let count = Dictionary(grouping: t.words.compactMap(\.who), by: { $0 }).values.filter { Double($0.count) >= Double(t.words.count) * 0.15 }.count
            out.append(Part(kind: count > 1 ? .interview : .talk, start: start))
        }
        if let last = talks.last, duration - last.to >= pause {
            guard let begin = cut(last.to - 0.2, last.to + 3, last.to), quiet(begin, duration, isShort(duration - begin) ? .end : .show) else { return nil }
        }
        return (3...12).contains(out.count) ? out : nil
    }

    /// `words`: what is said in a file, nil when nobody listened to it yet.
    static func of(_ p: Project, words: (String) -> [Spoken.Word]?, who: (String, Spoken.Word) -> Int? = { _, _ in nil }) -> Answer {
        var said: [Said] = [], unheard = false
        func add(_ file: String, _ from: Double, _ to: Double, _ at: (Double) -> Double) {
            guard let w = words(file) else { unheard = true; return }
            for x in w where x.from >= from - 0.1 && x.to <= to + 0.1 { said.append(Said(from: at(max(from, x.from)), to: at(min(to, x.to)), who: who(file, x))) }
        }
        let A = p.canvas.aspect
        let up = p.overlays.compactMap { o in o.kind.isVideo && !o.isOff ? o.asClip(canvas: A).map { Project.Placed(clip: $0, start: o.start) } : nil }
        for x in p.placedClips + up where !x.clip.isOff && !x.clip.still && x.clip.volume > 0.01 && x.clip.reversed == nil {
            let r = x.clip.retime
            add(x.clip.mediaFile, x.clip.inPoint, x.clip.outPoint) { x.start + r.local(atSource: $0) }
        }
        let s = p.sorts()
        for a in p.audio where !a.isOff && a.volume > 0.01 && s.of[a.id] == .voice {
            add(a.file, a.inPoint, a.inPoint + a.duration * a.speed) { a.start + ($0 - a.inPoint) / max(0.01, a.speed) }
        }
        if unheard { return .unheard }
        // the same talk from the camera and from the microphone is one
        said.sort { ($0.from, $0.to) < ($1.from, $1.to) }
        let cuts = p.placedClips.map(\.start)
        return find(said, cuts: cuts, duration: p.duration).map { .parts($0) } ?? .unsure
    }

    /// With what the app has heard so far.
    @MainActor static func of(_ doc: ProjectDoc) -> Answer {
        let p = doc.project
        var known: [String: FootageFile?] = [:]
        func file(_ f: String) -> FootageFile? {
            if let k = known[f] { return k }
            let k = Footage.known(Spoken(name: "", media: f, words: []))
            known[f] = .some(k)
            return k
        }
        let cast = Footage.cast(doc.spoken)
        return of(p, words: { f in
            let own = doc.spoken.first { $0.media == f }?.words ?? []
            if !own.isEmpty { return own }
            guard let k = file(f), k.unheard != true else { return nil }
            return k.words
        }, who: { f, w in
            guard let s = doc.spoken.first(where: { $0.media == f }), let key = Footage.key(s), case .one(let n)? = cast.who(key, w.from, w.to) else { return nil }
            return n
        })
    }
}

extension Project {
    /// The proposal as parts of the project. A name that comes again gets a number.
    mutating func take(_ guess: [PartsGuess.Part], seed: UUID) {
        var count: [String: Int] = [:]
        parts = guess.enumerated().map { k, g in
            count[g.kind.name, default: 0] += 1
            let n = count[g.kind.name]!
            return VideoPart(id: .made(from: seed.uuidString, "part", String(k)), name: n > 1 ? "\(g.kind.name) \(n)" : g.kind.name, color: g.kind.color, start: g.start)
        }
    }

    /// Parts as a model wrote them: each begins at a moment of a clip.
    mutating func layParts(_ list: [EditCommand.NewPart]) throws {
        var out: [VideoPart] = []
        for (k, n) in list.enumerated() {
            let i = try clipAt(n.clip), name = n.name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, name.count <= 80 else { throw EditError("a part needs a name of 1 to 80 letters") }
            guard n.at.isFinite, n.at >= clips[i].inPoint - 0.001, n.at < clips[i].outPoint else { throw EditError("the clip plays \(clips[i].span), not \(n.at.short)") }
            let t = clipStarts[i] + clips[i].retime.local(atSource: n.at)
            out.append(VideoPart(id: n.id, name: name, color: n.color ?? k % VideoPart.colors, start: t < VideoPart.shortest ? 0 : t))
        }
        out.sort { $0.start < $1.start }
        if let x = zip(out, out.dropFirst()).first(where: { $1.start - $0.start < VideoPart.shortest }) { throw EditError("the parts \"\(x.0.name)\" and \"\(x.1.name)\" begin at the same moment") }
        parts = out.isEmpty ? nil : out
    }
}

extension VideoPart {
    static let colorNames = ["blue", "violet", "yellow", "pink", "green", "orange", "teal", "grey"]
    var colorName: String { Self.colorNames[((color % Self.colors) + Self.colors) % Self.colors] }
    static func colorTitle(_ n: Int) -> String {
        [L("Blue", "Modrá"), L("Violet", "Fialová"), L("Yellow", "Žlutá"), L("Pink", "Růžová"), L("Green", "Zelená"), L("Orange", "Oranžová"), L("Teal", "Tyrkysová"), L("Grey", "Šedá")][((n % colors) + colors) % colors]
    }
}

/// The parts as YouTube reads them in the description of a video.
struct Chapters: Equatable {
    var text: String
    /// Why YouTube wouldn't show them.
    var problem: Problem?
    enum Problem: Equatable { case few, short(String) }

    init?(_ p: Project) {
        var list = p.partSpans.map { (name: $0.part.name, start: $0.part.start, end: $0.end) }
        guard let first = list.first else { return nil }
        // the first one has to begin at 0:00
        if first.start >= 10 { list.insert((L("Start", "Začátek"), 0, first.start), at: 0) } else { list[0].start = 0 }
        text = list.map { "\(Papers.clock($0.start)) \($0.name)" }.joined(separator: "\n")
        problem = list.count < 3 ? .few : list.first { $0.end - $0.start < 10 }.map { .short($0.name) }
    }

    var sentence: String? {
        switch problem {
        case .few: L("YouTube shows chapters only when there are at least three.", "YouTube ukáže kapitoly, jen když jsou aspoň tři.")
        case .short(let n): L("YouTube wants every chapter at least 10 seconds long, \(n) is shorter.", "YouTube chce každou kapitolu aspoň 10 sekund dlouhou, \(n) je kratší.")
        case nil: nil
        }
    }
}
