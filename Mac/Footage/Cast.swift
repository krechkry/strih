import Foundation

/// The voices of all the footage of a project (or a folder) together: the same voice has one number in every file, by the
/// order they come. Measured on the same people on other days and with other microphones: their prints are alike at least
/// 0.74, those of different people 0.60 at most, so `VoiceSorting.same` lies between.
struct Cast: Equatable, Sendable {
    struct Place: Hashable, Sendable { var key: String, voice: Int }
    /// What somebody calls a voice. It holds on to the sound of the voice, not to its number in a file.
    struct Name: Codable, Equatable, Sendable {
        var name: String
        var print: [Float]
        /// The model that named it (nil: the person).
        var by: String?
        var at: Date
    }
    struct Person: Equatable, Sendable {
        var name: String?
        var by: String?
        var print: [Float]
        var seconds: Double
        var places: [Place]
    }

    private(set) var people: [Person] = []
    private var files: [String: FileVoices] = [:]
    private var numbers: [Place: Int] = [:]

    init() {}
    init(_ list: [(key: String, voices: FileVoices, names: [Name])]) {
        for f in list where files[f.key] == nil {
            files[f.key] = f.voices
            for (v, k) in Self.match(f.voices.voices, people) {
                let voice = f.voices.voices[v], place = Place(key: f.key, voice: v)
                if let k {
                    people[k].print = Self.mean(people[k], voice)
                    people[k].seconds += voice.seconds
                    people[k].places.append(place)
                    numbers[place] = k
                } else {
                    numbers[place] = people.count
                    people.append(Person(print: voice.print, seconds: voice.seconds, places: [place]))
                }
            }
        }
        let names = Dictionary(list.map { ($0.key, $0.names) }, uniquingKeysWith: { a, _ in a })
        for k in people.indices {
            // (what the person says goes before a model, then the last word counts)
            let all = people[k].places.flatMap { p in (names[p.key] ?? []).filter { Self.owner($0, files[p.key]!) == p.voice } }
            let best = all.max { (($0.by == nil) ? 1 : 0, $0.at) < (($1.by == nil) ? 1 : 0, $1.at) }
            (people[k].name, people[k].by) = (best?.name, best?.by)
        }
    }

    /// Voices of a file (in their order) with who they are among those already known, each person once.
    private static func match(_ v: [FileVoices.Voice], _ people: [Person]) -> [(voice: Int, person: Int?)] {
        var pairs: [(like: Float, voice: Int, person: Int)] = []
        for (i, x) in v.enumerated() { for (k, p) in people.enumerated() { let l = VoiceSorting.like(x.print, p.print); if l >= VoiceSorting.same { pairs.append((l, i, k)) } } }
        var got: [Int: Int] = [:]
        for p in pairs.sorted(by: { $0.like > $1.like }) where got[p.voice] == nil && !got.values.contains(p.person) { got[p.voice] = p.person }
        return v.indices.map { ($0, got[$0]) }
    }
    private static func mean(_ p: Person, _ v: FileVoices.Voice) -> [Float] {
        guard p.print.count == v.print.count else { return p.print }
        let a = Float(min(p.seconds, 120) + 1), b = Float(min(v.seconds, 120) + 1)
        return VoiceSorting.unit(zip(p.print, v.print).map { $0 * a + $1 * b })
    }
    /// The voice of a file a name belongs to.
    static func owner(_ n: Name, _ f: FileVoices) -> Int? {
        let l = f.voices.map { VoiceSorting.like($0.print, n.print) }
        return l.indices.max { l[$0] < l[$1] }.flatMap { l[$0] >= VoiceSorting.same ? $0 : nil }
    }

    /// There is somebody to tell from somebody else.
    var isMore: Bool { Set(people.indices.map { tag(.one($0)) }).count > 1 }
    func knows(_ key: String) -> Bool { files[key] != nil }
    func print(_ p: Place) -> [Float]? { files[p.key].flatMap { $0.voices.indices.contains(p.voice) ? $0.voices[p.voice].print : nil } }

    /// Words of a file in a row said by one voice, with its number in the whole cast.
    func runs(_ key: String, _ words: [Spoken.Word]) -> [FileVoices.Run] {
        guard let f = files[key], !f.voices.isEmpty else { return [] }
        return joined(f.runs(words).map { .init(words: $0.words, who: numbered($0.who, key)) })
    }
    /// Whose words are said in this part of a file (nil: nobody knows anything about it).
    func who(_ key: String, _ from: Double, _ to: Double) -> FileVoices.Who? {
        guard let f = files[key], !f.voices.isEmpty else { return nil }
        return numbered(f.who(from, to), key)
    }
    private func numbered(_ who: FileVoices.Who, _ key: String) -> FileVoices.Who {
        func here(_ v: Int) -> Int { numbers[Place(key: key, voice: v)] ?? v }
        return switch who {
        case .one(let v): .one(here(v))
        case .unsure(let v): .unsure(v.map(here))
        case .both(let l): .both(l.map(here).sorted())
        }
    }
    /// Two voices somebody gave one name are one.
    func joined(_ runs: [FileVoices.Run]) -> [FileVoices.Run] {
        var out: [FileVoices.Run] = []
        for r in runs {
            let who = r.who
            if let l = out.last, tag(l.who) == tag(who) { out[out.count - 1].words = l.words.lowerBound..<r.words.upperBound } else { out.append(.init(words: r.words, who: who)) }
        }
        return out
    }

    // MARK: For a model to read

    /// "v1", or what somebody calls it. "v2?": it isn't sure. "v1+v2": both at once.
    func tag(_ who: FileVoices.Who) -> String {
        func one(_ k: Int) -> String { people.indices.contains(k) ? people[k].name ?? "v\(k + 1)" : "v\(k + 1)" }
        switch who {
        case .one(let k): return one(k)
        case .unsure(let k): return (k.map(one) ?? "") + "?"
        case .both(let l):
            let names = l.map(one)
            return names.enumerated().filter { !names[..<$0.offset].contains($0.element) }.map(\.element).joined(separator: "+")
        }
    }

    /// For a person: "Hlas 1", or what they call it.
    func label(_ who: FileVoices.Who, czech: Bool) -> String {
        func one(_ k: Int) -> String { people.indices.contains(k) ? people[k].name ?? (czech ? "Hlas" : "Voice") + " \(k + 1)" : "?" }
        switch who {
        case .one(let k): return one(k)
        case .unsure(let k): return k.map { one($0) + "?" } ?? (czech ? "Kdo?" : "Who?")
        case .both(let l):
            let names = l.map(one)
            return names.enumerated().filter { !names[..<$0.offset].contains($0.element) }.map(\.element).joined(separator: " + ")
        }
    }

    /// "v1 = Host, v2": which of them speak in a file and how long.
    func about(_ key: String) -> String? {
        guard let f = files[key], !f.voices.isEmpty else { return nil }
        return f.voices.indices.map { v in
            let k = numbers[Place(key: key, voice: v)] ?? v
            return "v\(k + 1)" + (people[k].name.map { " = \($0)" } ?? "") + " \(Int(f.voices[v].seconds.rounded())) s"
        }.joined(separator: ", ")
    }

    /// A piece of text with whose words they are: "v1: Kolik vám je? v2: Třicet." Without them when there is only one voice.
    func say(_ key: String, _ words: [Spoken.Word], _ r: Range<Int>) -> String {
        guard isMore else { return words[r].map(\.text).joined(separator: " ") }
        return say(runs(key, words), words, r)
    }
    /// The same with `runs` of the whole file, for many pieces of it.
    func say(_ runs: [FileVoices.Run], _ words: [Spoken.Word], _ r: Range<Int>) -> String {
        let here = isMore ? runs.compactMap { x -> (String, Range<Int>)? in
            let c = x.words.clamped(to: r)
            return c.isEmpty ? nil : (tag(x.who), c)
        } : []
        guard !here.isEmpty else { return words[r].map(\.text).joined(separator: " ") }
        return here.map { "\($0.0): " + words[$0.1].map(\.text).joined(separator: " ") }.joined(separator: " ")
    }

    static let legend = "v1, v2: voices the app tells apart, the same number is the same voice in all the footage. v2?: it isn't sure. v1+v2: two talk at once"
}

// MARK: Kept with what is known about footage

extension Footage {
    /// Voices can be told apart on this Mac.
    static var tells: () -> Bool = { transcribes && VoicesModel.isHere }
    static var tongues: (URL, FootageFile) async throws -> FileVoices = { try await Telling.voices($0, $1) }

    nonisolated private static func voicesAt(_ key: String) -> URL { store.appendingPathComponent("voices/\(key).json") }
    nonisolated private static func namesAt(_ key: String) -> URL { store.appendingPathComponent("voices/\(key).names.json") }
    private static var opened: [String: (at: Date, voices: FileVoices)] = [:]
    private static var called: [String: (at: Date, names: [Cast.Name])] = [:]
    private static func written(_ u: URL) -> Date? { (try? FileManager.default.attributesOfItem(atPath: u.path))?[.modificationDate] as? Date }

    /// Who speaks when in a file, when it is known.
    static func voices(_ key: String) -> FileVoices? {
        guard let at = written(voicesAt(key)) else { return nil }
        if let o = opened[key], o.at == at { return o.voices }
        guard let v = (try? Data(contentsOf: voicesAt(key))).flatMap({ try? JSONDecoder().decode(FileVoices.self, from: $0) }), v.version == FileVoices.now else { return nil }
        opened[key] = (at, v)
        return v
    }
    private static func names(_ key: String) -> [Cast.Name] {
        guard let at = written(namesAt(key)) else { return [] }
        if let c = called[key], c.at == at { return c.names }
        let n = (try? Data(contentsOf: namesAt(key))).flatMap { try? JSONDecoder().decode([Cast.Name].self, from: $0) } ?? []
        called[key] = (at, n)
        return n
    }

    /// Nothing more can be found out about who speaks in a file.
    static func isTold(_ key: String, words: Int) -> Bool { words == 0 || !tells() || voices(key) != nil }

    static func tell(_ url: URL, _ f: FootageFile) async throws {
        var v: FileVoices
        do { v = try await tongues(url, f) } catch {
            // (stopped: another time. Otherwise it would fail again and again)
            if error is CancellationError || Task.isCancelled { throw CancellationError() }
            v = FileVoices(trouble: (error as? EditError)?.text ?? error.localizedDescription)
        }
        try FileManager.default.createDirectory(at: voicesAt(f.key).deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(v).write(to: voicesAt(f.key), options: .atomic)
    }
    /// Changes when voices or names of these files do, whichever program wrote them.
    static func voicesStamp(_ keys: [String]) -> [Date?] { keys.flatMap { [written(voicesAt($0)), written(namesAt($0))] } }
    static func forgetVoices(_ key: String) { try? FileManager.default.removeItem(at: voicesAt(key)) }

    /// The voices of these files together, numbered in the order of the files.
    static func cast(_ keys: [String]) -> Cast { Cast(keys.compactMap { k in voices(k).map { (k, $0, names(k)) } }) }
    static func cast(_ files: [Spoken]) -> Cast { cast(files.compactMap { key($0) }) }

    /// Calls a voice something, in every file of the cast it speaks in (an empty name takes it away). A model doesn't
    /// change what the person wrote.
    static func call(_ n: Int, _ name: String, in cast: Cast, by: String? = nil) throws {
        guard cast.people.indices.contains(n) else { throw EditError("there is no voice v\(n + 1)") }
        let p = cast.people[n], name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ").prefix(40))
        if by != nil, let was = p.name, p.by == nil, was != name { throw EditError("the person calls v\(n + 1) \"\(was)\", that stays") }
        for place in p.places {
            guard let f = voices(place.key), let print = cast.print(place) else { continue }
            var l = names(place.key).filter { Cast.owner($0, f) != place.voice }
            if !name.isEmpty { l.append(.init(name: name, print: print, by: by, at: Date())) }
            try JSONEncoder().encode(l).write(to: namesAt(place.key), options: .atomic)
        }
    }
}
