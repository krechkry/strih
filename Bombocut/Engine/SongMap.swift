import Foundation

// MARK: Song map: the timing of a whole song, without its sound
//
// Everything the robo track, the timeline and the export need to know about the real song: its length, tempo,
// where the beats and bars fall, its parts (intro, verse, chorus, drop...), the big moments and its key. Never
// its audio, melody or words. Where this comes from is one swappable layer (`SongMapSource`): today the song's
// details from Deezer or iTunes (length, BPM), LRCLIB for the parts only while `lrclibOn` (else a usual layout),
// and the beat from the sound the user plays themselves (Listen, a screen recording or a song file). The robo track, the timeline marks and the export read only this.

struct SongMap: Codable, Hashable {
    var extra = Extra()
    enum Kind: String, Codable, CaseIterable {
        case intro, verse, chorus, drop, bridge, instrumental, outro
    }

    /// A part of the song, in whole bars from the first bar line.
    struct Section: Codable, Hashable {
        var extra = Extra()
        var kind: Kind
        var startBar: Int
        var bars: Int
    }

    /// A moment to cut on: a chorus coming in, a drop, the stop right before one.
    struct Accent: Codable, Hashable {
        var extra = Extra()
        enum Kind: String, Codable { case hit, drop, stop }
        var kind: Kind
        /// Bar number (a fraction for inside the bar).
        var bar: Double
        /// 0 to 1.
        var strength: Double
    }

    /// What was guessed (the user may need to line it up with the real song).
    struct Guesses: Codable, Hashable {
        var extra = Extra()
        var tempo = false
        var key = false
        var structure = false
        /// Where the bar lines fall: from the lyrics' timing, not from the song's beat. Nudge or tap to sync.
        var grid = true
    }

    /// "deezer:3135556" or "itunes:1440833098": also the seed of the robo track.
    var id: String
    var title: String
    var artist: String
    /// The real song's length (seconds).
    var duration: Double
    var bpm: Double
    /// Where the first bar line is (seconds into the song); the grid runs on at `bpm` from here.
    var firstBeat: Double
    var beatsPerBar = 4
    /// 0 = C ... 11 = B.
    var key: Int
    var minor: Bool
    var sections: [Section]
    var accents: [Accent]
    var guesses = Guesses()
    /// Where the parts came from: "lyrics" (LRCLIB timing) or "estimate" (a usual pop layout); "+listen" when the
    /// parts were checked against the song heard through the microphone.
    var source: String
    /// Where the bar lines came from when they were heard in the song itself (Beat This! on the device): "preview"
    /// (the 30 s preview, placed by ShazamKit) or "listen" (the song through the microphone). Nil: from the lyrics.
    var gridFrom: String?
    /// Where in the song (seconds) the bar lines were heard: the middle of the heard piece. A second piece heard
    /// far from it pins the tempo exactly (the beats between the two must be a whole number).
    var gridAt: Double?

    var beat: Double { 60 / bpm }
    var bar: Double { beat * Double(beatsPerBar) }
    var bars: Int { sections.last.map { $0.startBar + $0.bars } ?? 0 }
    func time(bar b: Double) -> Double { firstBeat + b * bar }
    func section(at bar: Int) -> Section? { sections.last { $0.startBar <= bar } }

    static let keyNames = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    var keyName: String { Self.keyNames[((key % 12) + 12) % 12] + (minor ? "m" : "") }

    /// Every beat (seconds into the song) from the start to the end, before the first bar line too.
    var beatTimes: [Double] {
        var t = firstBeat.truncatingRemainder(dividingBy: beat)
        var out: [Double] = []
        while t <= duration + 1e-6 { out.append(t); t += beat }
        return out
    }

    /// The parts with their times (seconds into the song), numbered ("Chorus 2").
    var labelledSections: [(kind: Kind, number: Int, start: Double, end: Double)] {
        var count: [Kind: Int] = [:]
        return sections.map { s in
            count[s.kind, default: 0] += 1
            return (s.kind, count[s.kind]!, max(0, time(bar: Double(s.startBar))),
                    min(duration, time(bar: Double(s.startBar + s.bars))))
        }
    }
}

extension SongMap.Kind {
    var title: String {
        switch self {
        case .intro: return loc("Intro")
        case .verse: return loc("Verse")
        case .chorus: return loc("Chorus")
        case .drop: return loc("Drop")
        case .bridge: return loc("Bridge")
        case .instrumental: return loc("Instrumental")
        case .outro: return loc("Outro")
        }
    }
}

// MARK: Lyrics timing (LRCLIB): only the times and whether a line repeats; the words are thrown away right here

enum LyricTiming {
    /// A sung line: when it starts and a fingerprint of its words (to find repeats). No words are kept.
    struct Line: Equatable {
        var time: Double
        /// 0: an empty line (a pause in the singing).
        var fingerprint: UInt64
    }

    /// `[mm:ss.xx] words` lines to times and fingerprints. Lines with several times count for each time.
    static func lines(_ lrc: String) -> [Line] {
        var out: [Line] = []
        for raw in lrc.split(whereSeparator: \.isNewline) {
            var rest = Substring(raw)
            var times: [Double] = []
            while rest.hasPrefix("["), let close = rest.firstIndex(of: "]") {
                let tag = rest[rest.index(after: rest.startIndex)..<close]
                rest = rest[rest.index(after: close)...]
                let parts = tag.split(separator: ":")
                guard parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1].replacingOccurrences(of: ",", with: ".")) else {
                    continue
                }
                times.append(m * 60 + s)
            }
            guard !times.isEmpty else { continue }
            let fp = fingerprint(String(rest))
            for t in times { out.append(Line(time: t, fingerprint: fp)) }
        }
        return out.sorted { $0.time < $1.time }
    }

    /// Lower case letters and digits only, FNV-1a. 0 for a line without words.
    static func fingerprint(_ words: String) -> UInt64 {
        let kept = words.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        guard !kept.isEmpty else { return 0 }
        var h: UInt64 = 0xCBF2_9CE4_8422_2325
        for s in kept { for b in String(s).utf8 { h = (h ^ UInt64(b)) &* 0x0000_0100_0000_01B3 } }
        return h == 0 ? 1 : h
    }

    /// The answer of `lrclib.net/api/get` (one song) or `/api/search` (a list, the one closest to `duration` with
    /// synced lyrics wins): the timing, or `instrumental` when the song has no words. The lyrics text is read into
    /// a local string, turned into times and fingerprints, and dropped when this returns.
    enum Answer: Equatable { case lines([Line]), instrumental, none }

    static func parse(_ data: Data, duration: Double) -> Answer {
        guard let any = try? JSONSerialization.jsonObject(with: data) else { return .none }
        let list: [[String: Any]] = (any as? [[String: Any]]) ?? ((any as? [String: Any]).map { [$0] } ?? [])
        let fitting = list.filter { d in
            guard duration > 0, let len = d["duration"] as? Double ?? (d["duration"] as? Int).map(Double.init) else { return true }
            return abs(len - duration) <= 4
        }
        if fitting.contains(where: { $0["instrumental"] as? Bool == true }) && !fitting.contains(where: { ($0["syncedLyrics"] as? String)?.isEmpty == false }) {
            return .instrumental
        }
        for d in fitting {
            guard let lrc = d["syncedLyrics"] as? String, !lrc.isEmpty else { continue }
            let l = lines(lrc)
            if l.filter({ $0.fingerprint != 0 }).count >= 4 { return .lines(l) }
        }
        return .none
    }
}

// MARK: The parts of the song

enum SongStructure {
    /// Parts from the sung lines, on a bar grid at `bpm`. Lines whose words come back (two times or more) are the
    /// chorus, the others verses; the time before the first line is the intro, long pauses are drops or
    /// instrumentals, the time after the last line the outro.
    static func fromLyrics(_ lines: [LyricTiming.Line], duration: Double, bpm: Double) -> (firstBeat: Double, sections: [SongMap.Section])? {
        let sung = lines.filter { $0.fingerprint != 0 && $0.time >= 0 && $0.time < duration }
        guard sung.count >= 4, bpm > 0, duration > 0 else { return nil }
        let beat = 60 / bpm, bar = beat * 4

        // blocks: lines close together; a pause (an empty line, or a long gap) starts a new one
        let spacing = zip(sung.dropFirst(), sung).map { $0.time - $1.time }.sorted()
        let typical = spacing.isEmpty ? bar : spacing[spacing.count / 2]
        let pauseGap = max(2 * bar, 2.2 * typical)
        let pauses = Set(lines.filter { $0.fingerprint == 0 }.map(\.time))
        var counts: [UInt64: Int] = [:]
        for l in sung { counts[l.fingerprint, default: 0] += 1 }
        func repeats(_ l: LyricTiming.Line) -> Bool { counts[l.fingerprint, default: 0] >= 2 }

        struct Block { var start: Double; var end: Double; var lines: [LyricTiming.Line] }
        var blocks: [Block] = []
        for (i, l) in sung.enumerated() {
            let lineEnd = i + 1 < sung.count ? min(sung[i + 1].time, l.time + max(typical, beat * 2)) : min(duration, l.time + max(typical, bar))
            let pausedBefore = i > 0 && (l.time - sung[i - 1].time > pauseGap || pauses.contains { $0 > sung[i - 1].time && $0 < l.time })
            // the chorus starting (or ending) right after the verse: a new block too, once both have 2 lines
            let switched: Bool = {
                guard let b = blocks.last, i > 0, b.lines.count >= 2, i + 1 < sung.count else { return false }
                let was = repeats(sung[i - 1]), now = repeats(l)
                return was != now && repeats(sung[i + 1]) == now
            }()
            // the block's first line coming back after a while: the part starts over (chorus 1, chorus 2)
            let restarted: Bool = {
                guard let b = blocks.last, let first = b.lines.first, first.fingerprint == l.fingerprint else { return false }
                return l.time - b.start >= 4 * bar - 0.01
            }()
            if blocks.isEmpty || pausedBefore || switched || restarted {
                blocks.append(Block(start: l.time, end: lineEnd, lines: [l]))
            } else {
                blocks[blocks.count - 1].end = lineEnd
                blocks[blocks.count - 1].lines.append(l)
            }
        }

        // the bar lines: the beat under the line starts, then which of the 4 beats makes the blocks start on a bar
        let phases = sung.map { 2 * Double.pi * $0.time.truncatingRemainder(dividingBy: beat) / beat }
        let mean = atan2(phases.map(sin).reduce(0, +), phases.map(cos).reduce(0, +))
        let beatPhase = (mean < 0 ? mean + 2 * .pi : mean) / (2 * .pi) * beat
        let starts = blocks.map(\.start)
        let firstBeat = (0..<4).map { beatPhase + Double($0) * beat }.min { a, b in
            func cost(_ p: Double) -> Double {
                starts.reduce(0) { s, t in
                    let r = (t - p).truncatingRemainder(dividingBy: bar)
                    let d = r < 0 ? r + bar : r
                    return s + min(d, bar - d)
                }
            }
            return cost(a) < cost(b)
        }!
        func barOf(_ t: Double) -> Int { Int(((t - firstBeat) / bar).rounded()) }
        let total = max(1, Int(ceil((duration - firstBeat) / bar - 0.25)))

        var sections: [SongMap.Section] = []
        var choruses = 0
        func add(_ kind: SongMap.Kind, _ from: Int, _ to: Int) {
            let a = max(0, min(from, total)), b = max(a, min(to, total))
            guard b > a else { return }
            if let last = sections.last, last.startBar + last.bars < a {
                // close any hole by stretching the previous part
                sections[sections.count - 1].bars = a - last.startBar
            }
            sections.append(SongMap.Section(kind: kind, startBar: a, bars: b - a))
        }
        let firstBar = barOf(blocks[0].start)
        if firstBar > 0 { add(.intro, 0, firstBar) }
        for (k, b) in blocks.enumerated() {
            let from = max(barOf(b.start), sections.last.map { $0.startBar + $0.bars } ?? 0)
            var to = k + 1 < blocks.count ? barOf(blocks[k + 1].start) : Int(ceil((b.end - firstBeat) / bar))
            let sungEnd = Int(ceil((b.end - firstBeat) / bar - 0.15))
            let chorus = b.lines.filter(repeats).count * 2 >= b.lines.count
            let kind: SongMap.Kind = chorus ? .chorus : (choruses >= 2 && k + 1 < blocks.count ? .bridge : .verse)
            if chorus { choruses += 1 }
            // a long pause after the block: its own part
            if k + 1 < blocks.count, to - sungEnd >= 2 {
                add(kind, from, max(from + 1, sungEnd))
                let gapKind: SongMap.Kind = (to - sungEnd >= 4 && chorus && bpm >= 100) ? .drop : .instrumental
                add(gapKind, max(from + 1, sungEnd), to)
                continue
            }
            if k + 1 == blocks.count { to = max(to, from + 1) }
            add(kind, from, max(from + 1, to))
        }
        let end = sections.last.map { $0.startBar + $0.bars } ?? 0
        if total - end >= 1 { add(.outro, end, total) }
        // parts longer than 16 bars: cut into 8 bar pieces of the same kind (more places to cut on)
        // a long intro (dance songs: a minute before anyone sings) is 8 bars of intro, then instrumental pieces
        sections = sections.flatMap { s -> [SongMap.Section] in
            guard s.bars > 16, s.kind != .outro else { return [s] }
            return stride(from: 0, to: s.bars, by: 8).map { k in
                SongMap.Section(kind: s.kind == .intro && k > 0 ? .instrumental : s.kind, startBar: s.startBar + k,
                                bars: min(8, s.bars - k))
            }
        }
        guard !sections.isEmpty else { return nil }
        // a first bar line before 0 means the song starts on an upbeat: keep it inside the song
        return (firstBeat, sections)
    }

    /// A usual pop layout from the length alone (no lyrics), marked as estimated. Instrumental songs get drops.
    static func estimate(duration: Double, bpm: Double, instrumental: Bool) -> [SongMap.Section] {
        let bar = 240 / max(bpm, 1)
        let total = max(1, Int((duration / bar).rounded()))
        let hook: SongMap.Kind = instrumental && bpm >= 100 ? .drop : .chorus
        let plan: [(SongMap.Kind, Int)] = [(.intro, 8), (.verse, 16), (hook, 8), (.verse, 16), (hook, 8),
                                           (.bridge, 8), (hook, 8), (hook, 8)]
        var out: [SongMap.Section] = []
        var at = 0
        for (kind, n) in plan where at < total {
            let take = min(n, total - at)
            out.append(.init(kind: kind, startBar: at, bars: take))
            at += take
        }
        // a long song: more verses and choruses before the outro
        while total - at > 12 {
            for (kind, n) in [(SongMap.Kind.verse, 8), (hook, 8)] where total - at > 4 {
                let take = min(n, total - at - 4)
                out.append(.init(kind: kind, startBar: at, bars: take))
                at += take
            }
        }
        if at < total { out.append(.init(kind: .outro, startBar: at, bars: total - at)) }
        // the last part is the outro when there's room for one
        if out.count > 2, out.last?.kind != .outro, let last = out.last, last.bars >= 4 {
            out[out.count - 1].bars -= 2
            out.append(.init(kind: .outro, startBar: last.startBar + last.bars - 2, bars: 2))
        }
        return out
    }

    /// The moments to cut on, from the parts: drops strongest, choruses next, a stop in the last half bar before each.
    static func accents(_ sections: [SongMap.Section]) -> [SongMap.Accent] {
        var out: [SongMap.Accent] = []
        for (i, s) in sections.enumerated() {
            switch s.kind {
            case .drop: out.append(.init(kind: .drop, bar: Double(s.startBar), strength: 1))
            case .chorus: out.append(.init(kind: .hit, bar: Double(s.startBar), strength: 0.8))
            case .bridge, .instrumental: out.append(.init(kind: .hit, bar: Double(s.startBar), strength: 0.5))
            case .verse, .outro: if i > 0 { out.append(.init(kind: .hit, bar: Double(s.startBar), strength: 0.35)) }
            case .intro: break
            }
            if (s.kind == .drop || s.kind == .chorus), s.startBar > 0, i > 0, sections[i - 1].kind != s.kind {
                out.append(.init(kind: .stop, bar: Double(s.startBar) - 0.5, strength: s.kind == .drop ? 1 : 0.7))
            }
        }
        return out
    }
}

// MARK: Where the map comes from (swappable)

extension SongMapSource {
    /// The map on a grid heard in the song (Beat This!): its tempo and a bar line (seconds into the song). The parts
    /// keep their times and snap to the new bar lines; the first bar line is the heard one nearest the old one, so
    /// the bars keep their numbers. `sure`: the beat and the bar line were clear (no "check the beat").
    static func withGrid(_ m: SongMap, bpm: Double, barLine: Double, sure: Bool, from: String, at: Double? = nil) -> SongMap {
        guard bpm > 0, m.duration > 0 else { return m }
        var out = m
        let bar = 60 / bpm * Double(m.beatsPerBar)
        let first = barLine + ((m.firstBeat - barLine) / bar).rounded() * bar
        let total = max(1, Int(ceil((m.duration - first) / bar - 0.25)))
        var starts: [(SongMap.Kind, Int)] = []
        for s in m.sections {
            let t = m.time(bar: Double(s.startBar))
            let b = max(0, min(total - 1, Int(((t - first) / bar).rounded())))
            if let last = starts.last, b <= last.1 { continue }
            starts.append((s.kind, b))
        }
        if !starts.isEmpty { starts[0].1 = 0 }
        out.sections = starts.enumerated().map { i, s in
            let end = i + 1 < starts.count ? starts[i + 1].1 : total
            return SongMap.Section(kind: s.0, startBar: s.1, bars: max(1, end - s.1))
        }
        out.bpm = bpm
        out.firstBeat = first
        out.accents = SongStructure.accents(out.sections)
        out.guesses.grid = !sure
        out.guesses.tempo = false
        out.gridFrom = from
        out.gridAt = at
        return out
    }
}

/// Today: Deezer or iTunes details (length, BPM) + LRCLIB (the parts, only while `lrclibOn`) + Listen.
enum SongMapSource {
    /// LRCLIB (when the lines of a song are sung, for its parts). Off until Krystof decides: the licence of its data
    /// isn't stated anywhere (checked 2026-12-02, `docs/music-zdroje.md`). Off: the parts are a usual pop layout and
    /// Listen (or a screen recording) lines up the beat and big moments; Music works fully without it.
    static let lrclibOn = false

    static func lrclibGetURL(title: String, artist: String, album: String?, duration: Double) -> URL? {
        var c = URLComponents(string: "https://lrclib.net/api/get")
        var q = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        if let album, !album.isEmpty { q.append(URLQueryItem(name: "album_name", value: album)) }
        if duration > 0 { q.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded())))) }
        c?.queryItems = q
        return c?.url
    }

    static func lrclibSearchURL(title: String, artist: String) -> URL? {
        var c = URLComponents(string: "https://lrclib.net/api/search")
        c?.queryItems = [URLQueryItem(name: "track_name", value: title), URLQueryItem(name: "artist_name", value: artist)]
        return c?.url
    }

    /// The map from what's known about the song (pure: the tests build maps from saved answers).
    static func map(id: String, title: String, artist: String, duration: Double, bpm: Double, tempoGuessed: Bool,
                    key: (root: Int, minor: Bool)?, lyrics: LyricTiming.Answer) -> SongMap {
        let length = duration > 0 ? duration : 180
        var guesses = SongMap.Guesses(tempo: tempoGuessed, key: key == nil, structure: false, grid: true)
        var firstBeat = 0.0
        var sections: [SongMap.Section]
        var source = "lyrics"
        if case .lines(let l) = lyrics, let s = SongStructure.fromLyrics(l, duration: length, bpm: bpm) {
            firstBeat = s.firstBeat
            sections = s.sections
        } else {
            sections = SongStructure.estimate(duration: length, bpm: bpm, instrumental: lyrics == .instrumental)
            guesses.structure = true
            source = "estimate"
        }
        let k = key ?? (Int(RoboRandom.seed(id) % 12), false)
        return SongMap(id: id, title: title, artist: artist, duration: length, bpm: bpm, firstBeat: firstBeat,
                       key: k.root, minor: k.minor, sections: sections, accents: SongStructure.accents(sections),
                       guesses: guesses, source: source)
    }
}
