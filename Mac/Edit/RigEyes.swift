import AVFoundation
import Vision

// Who speaks in a podcast and who is on which camera, so the cameras can follow the talk. Everything is measured on
// this Mac, and what isn't sure is said: then the person picks who is on the camera.

/// Everybody who speaks in a podcast, and when (seconds of its common clock).
struct RigTalk: Equatable, Sendable {
    struct Voice: Equatable, Sendable, Identifiable {
        var id: String
        var name: String
        var seconds: Double
    }
    var said: [Speaking]
    var voices: [Voice]
    /// Everybody had a microphone of their own. Otherwise voices were told apart in one recording.
    var byMics: Bool

    /// Who speaks at this second of the common clock, or spoke last right before it.
    func who(at t: Double) -> String? {
        var a = 0, b = said.count
        while a < b { let m = (a + b) / 2; if said[m].from <= t { a = m + 1 } else { b = m } }
        // (the last ones that began before it: one may still go on under another)
        let near = said[max(0, a - 4)..<a]
        if let now = near.last(where: { $0.to > t }) { return now.who }
        let past = near.max { $0.to < $1.to }, next = a < said.count ? said[a] : nil
        guard let past, t - past.to < 1 else { return next.flatMap { $0.from - t < 1 ? $0.who : nil } }
        if let next, next.from - t < t - past.to { return next.who }
        return past.who
    }

    /// Why nobody knows who speaks.
    enum Need: Error { case model, words, sound }

    static func voices(_ said: [Speaking], _ name: (String) -> String) -> [Voice] {
        Dictionary(grouping: said, by: \.who).map { Voice(id: $0.key, name: name($0.key), seconds: $0.value.reduce(0) { $0 + $1.length }) }.sorted { ($0.seconds, $1.id) > ($1.seconds, $0.id) }
    }

    /// By the microphones, when everybody had one. nil: they don't say who speaks.
    static func byMics(_ rig: Rig, url: @escaping @Sendable (String) -> URL, say: @escaping @Sendable (Double) -> Void = { _ in }) async throws -> RigTalk? {
        let parts = rig.parts.filter { $0.isMic && $0.heard && $0.at != nil }, numbers = Set(parts.map(\.number)).sorted()
        guard numbers.count > 1 else { return nil }
        let all = max(1, parts.reduce(0) { $0 + $1.length }), far = Far()
        let bits = try await withThrowingTaskGroup(of: (String, [Float]).self) { g in
            for p in parts { g.addTask(priority: .userInitiated) { (p.file, try await Switching.loudness(url(p.file)) { say(min(1, far.set(p.file, $0) / all)) }) } }
            var out: [String: [Float]] = [:]
            for try await (f, l) in g { out[f] = l }
            return out
        }
        let mics = numbers.map { n in
            let own = parts.filter { $0.number == n }
            return Switching.Mic(id: own[0].file, bits: own.map { .init(levels: bits[$0.file] ?? [], at: $0.at!, rate: $0.rate) })
        }
        guard let said = Switching.speaking(mics) else { return nil }
        let names = Dictionary(parts.map { ($0.file, RigEyes.person($0.name)) }, uniquingKeysWith: { a, _ in a })
        return RigTalk(said: said, voices: voices(said) { names[$0] ?? $0 }, byMics: true)
    }
    private final class Far: @unchecked Sendable {
        private let lock = NSLock()
        private var by: [String: Double] = [:]
        func set(_ f: String, _ s: Double) -> Double { lock.lock(); defer { lock.unlock() }; by[f] = s; return by.values.reduce(0, +) }
    }

    /// The voices in the first recorder that is heard: all of them hear the same people.
    @MainActor static func cast(_ rig: Rig) -> Cast { Footage.cast(first(rig).compactMap { Footage.key(Spoken(name: "", media: $0.file, words: [])) }) }
    private static func first(_ rig: Rig) -> [Rig.Part] {
        let parts = rig.parts.filter { $0.heard && $0.at != nil }.sorted { ($0.number, $0.at!) < ($1.number, $1.at!) }
        return parts.first.map { f in parts.filter { $0.isMic == f.isMic && $0.number == f.number } } ?? []
    }

    /// What the voices of one recording say on the common clock. Where it isn't sure whose voice it is nobody is said to
    /// speak: the camera stays as it was instead of going to the wrong person.
    static func heard(_ turns: [FileVoices.Turn], on p: Rig.Part, _ who: (Int) -> String?) -> [Speaking] {
        turns.filter(\.sure).compactMap { t in who(t.voice).map { Speaking(who: $0, from: p.clock(t.from), to: p.clock(t.to)) } }
    }

    /// By the voices told apart in what is heard. Throws what is missing for it.
    @MainActor static func byVoices(_ rig: Rig, czech: Bool) throws -> RigTalk {
        let own = first(rig)
        guard !own.isEmpty else { throw Need.sound }
        let keys = own.map { p in Footage.key(Spoken(name: "", media: p.file, words: [])) }
        guard keys.allSatisfy({ $0.map { Footage.voices($0) != nil } ?? false }) else { throw Footage.tells() ? Need.words : Need.model }
        let cast = cast(rig)
        var said: [Speaking] = []
        for (p, key) in zip(own, keys) {
            guard let key, let v = Footage.voices(key) else { continue }
            said += heard(v.turns, on: p) { n in cast.people.firstIndex { $0.places.contains(.init(key: key, voice: n)) }.map { "v\($0 + 1)" } }
        }
        guard !said.isEmpty else { throw Need.sound }
        said.sort { $0.from < $1.from }
        // (two voices with one name are one person)
        return RigTalk(said: said, voices: voices(said) { id in Int(id.dropFirst()).map { cast.label(.one($0 - 1), czech: czech) } ?? id }, byMics: false)
    }
}

/// Who is on which camera, by a few seconds of every camera while each of them speaks: the mouth of the one who speaks
/// moves, the one who listens has it closed.
enum RigEyes {
    struct Look: Equatable, Sendable {
        /// How much of the looks had somebody in the picture, and more people.
        var some = 0.0, more = 0.0
        /// How much the mouth moves while this one speaks.
        var mouth: [String: Double] = [:]
    }
    struct Guess: Equatable, Sendable {
        var who: [Int: String] = [:]
        var wide: Set<Int> = []
        /// Cameras it is not sure about.
        var unsure: Set<Int> = []
    }

    /// Long, calm stretches of everybody, spread over the whole talk.
    static func moments(_ said: [Speaking], _ who: String, in parts: [Rig.Part], _ most: Int = 6) -> [(part: Rig.Part, from: Double)] {
        let long = said.filter { t in t.who == who && t.length > 2.2 && !said.contains { $0.who != who && $0.from < t.from + 2 && $0.to > t.from + 0.4 } }
        let here = long.compactMap { t in parts.first { $0.at! <= t.from && $0.end! >= t.from + 2.2 }.map { (part: $0, from: $0.own(t.from + 0.5)) } }
        guard here.count > most else { return here }
        return (0..<most).map { here[($0 * 2 + 1) * here.count / (most * 2)] }
    }

    static func look(_ parts: [Rig.Part], _ talk: RigTalk, url: @escaping @Sendable (String) -> URL) async -> Look {
        var out = Look(), looks = 0, some = 0, more = 0
        for v in talk.voices.prefix(5) {
            var moved: [Double] = []
            for m in moments(talk.said, v.id, in: parts) {
                guard !Task.isCancelled else { return out }
                let faces = await faces(url(m.part.file), m.from)
                looks += faces.count
                some += faces.filter { !$0.isEmpty }.count
                more += faces.filter { $0.count > 1 }.count
                // the same face from one picture to the next
                let big = faces.compactMap { $0.max { $0.size < $1.size } }
                let steps = zip(big, big.dropFirst()).filter { abs($0.x - $1.x) < 0.12 }.map { abs($0.mouth - $1.mouth) }
                if steps.count > 3 { moved.append(steps.reduce(0, +) / Double(steps.count)) }
            }
            if !moved.isEmpty { out.mouth[v.id] = moved.sorted()[moved.count / 2] }
        }
        if looks > 0 { (out.some, out.more) = (Double(some) / Double(looks), Double(more) / Double(looks)) }
        return out
    }

    /// Faces in nine pictures of a second and a half.
    private static func faces(_ url: URL, _ from: Double) async -> [[FootageFile.Face]] {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 1280, height: 1280)
        (g.requestedTimeToleranceBefore, g.requestedTimeToleranceAfter) = (CMTime(value: 1, timescale: 30), CMTime(value: 1, timescale: 30))
        let times = (0..<9).map { CMTime(seconds: from + Double($0) * 0.17, preferredTimescale: 600) }
        var out: [(Double, [FootageFile.Face])] = []
        for await r in g.images(for: times) {
            guard case .success(let at, let image, _) = r else { continue }
            let ask = VNDetectFaceLandmarksRequest()
            try? VNImageRequestHandler(cgImage: image).perform([ask])
            let all = (ask.results ?? []).filter { $0.confidence > 0.5 }.map { f in
                let ys = f.landmarks?.innerLips?.normalizedPoints.map { Double($0.y) } ?? []
                return FootageFile.Face(x: Double(f.boundingBox.midX), y: 1 - Double(f.boundingBox.midY), size: Double(f.boundingBox.height), mouth: (ys.max() ?? 0) - (ys.min() ?? 0))
            }
            // (somebody small in the back is not in the talk)
            let big = all.map(\.size).max() ?? 0
            out.append((at.seconds, all.filter { $0.size > big * 0.45 }))
        }
        return out.sorted { $0.0 < $1.0 }.map(\.1)
    }

    /// `names`: what the files of a camera are called, a camera and a microphone named after somebody belong together.
    static func guess(_ looks: [Int: Look], _ voices: [RigTalk.Voice], names: [Int: String] = [:]) -> Guess {
        var g = Guess()
        for (c, l) in looks where voices.count > 1 && l.more > 0.5 { g.wide.insert(c) }
        // (or it is called so)
        let whole: Set<String> = ["celek", "wide", "total", "master", "vsichni", "oba", "both", "everyone", "everybody"]
        for (c, n) in names where looks[c] != nil && !words(n).isDisjoint(with: whole) { g.wide.insert(c) }
        let ids = voices.map(\.id), cams = looks.keys.filter { !g.wide.contains($0) }.sorted()
        guard ids.count > 1 else {
            // one person: the first camera is theirs, the others are there for a change
            if let v = ids.first { for (k, c) in cams.enumerated() { if k == 0 { g.who[c] = v } else { g.wide.insert(c) } } }
            return g
        }
        // by name
        for c in cams {
            guard let n = names[c] else { continue }
            let own = voices.filter { !words($0.name).subtracting(shared(voices)).isDisjoint(with: words(n)) }
            if own.count == 1 { g.who[c] = own[0].id }
        }
        // by the mouth: how much more it moves with this one than with the others
        func clear(_ c: Int, _ v: String) -> Double? {
            guard let l = looks[c], let m = l.mouth[v] else { return nil }
            let others = ids.filter { $0 != v }.compactMap { l.mouth[$0] }
            return others.isEmpty ? nil : m / max(1e-4, others.max()!)
        }
        for c in cams where g.who[c] == nil {
            guard let best = ids.compactMap({ v in clear(c, v).map { (v, $0) } }).max(by: { $0.1 < $1.1 }) else { continue }
            if best.1 > 1.3 { g.who[c] = best.0 }
        }
        // two cameras and two people: whoever is left is on the one that is left
        let open = cams.filter { g.who[$0] == nil }, left = ids.filter { !g.who.values.contains($0) }
        if open.count == 1, left.count == 1, looks[open[0]]!.some > 0.3 { g.who[open[0]] = left[0] } else { g.unsure = Set(open) }
        return g
    }
    /// Who a microphone belongs to, when its file says so: "Mikrofon Zuzana.wav" is Zuzana.
    static func person(_ file: String) -> String {
        let name = (file as NSString).deletingPathExtension, some = words(name)
        let own = name.components(separatedBy: CharacterSet(charactersIn: " _-.")).filter { !words($0).isDisjoint(with: some) }
        return own.isEmpty ? name : own.joined(separator: " ")
    }
    /// Words of a name that say something: not "camera", not a number.
    private static func words(_ s: String) -> Set<String> {
        let dull: Set<String> = ["mikrofon", "mic", "microphone", "kamera", "camera", "cam", "track", "stopa", "audio", "video", "zoom", "sony", "podcast", "wav", "mov", "mp4", "left", "right"]
        let plain = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        return Set(plain.components(separatedBy: CharacterSet.letters.inverted).filter { $0.count > 2 && !dull.contains($0) })
    }
    private static func shared(_ v: [RigTalk.Voice]) -> Set<String> {
        v.dropFirst().reduce(words(v.first?.name ?? "")) { $0.intersection(words($1.name)) }
    }
}
