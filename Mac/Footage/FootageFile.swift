import Foundation

/// One file the person shot (or a song they added), measured once. A model can't hear and doesn't see a video, so this
/// is all it knows about the footage: what is said, what sounds stand out, how the picture looks and when it was shot.
struct FootageFile: Codable, Equatable, Sendable {
    enum Kind: String, Codable { case video, photo, sound }

    struct Span: Codable, Equatable {
        var from: Double, to: Double
        var length: Double { to - from }
    }

    /// A sound that stands out (a shout, laughter), with how sure the ear is (0 to 1).
    struct Sound: Codable, Equatable {
        var name: String, from: Double, to: Double, sure: Double
    }

    /// The picture at one moment, about four times a second.
    struct Moment: Codable, Equatable {
        var at: Double
        /// Brightness as it will look (log footage converted), 0 to 1.
        var light: Double
        /// Detail in the sharpest part of the picture. Compared inside one file and with its neighbours, no unit.
        var sharp: Double
        /// How much the camera jerks (percent of the picture a step), and how fast it travels.
        var shake: Double, pan: Double
        /// How much changes in the picture, 0 to 1.
        var move: Double
        /// The biggest face: its height in the picture, whether it looks at the camera, how open the mouth is.
        var face = 0.0, front = false, mouth = 0.0
        var faces = 0
        /// The biggest faces from the left (up to four): where their middle is (0, 0 is the left top), height, mouth.
        var who: [Face]?
    }

    struct Face: Codable, Equatable { var x: Double, y: Double, size: Double, mouth: Double }

    /// A stretch of picture good for a short shot, 0 to 100.
    struct Good: Codable, Equatable { var from: Double, to: Double, score: Int }

    /// What the camera does in a shot.
    enum Move: String, Codable { case still, forward, back, around, pan, tilt }

    /// A stretch where the camera stands or goes one way evenly, 0 to 100.
    struct Pass: Codable, Equatable {
        var from: Double, to: Double
        var move: Move
        var score: Int
    }

    struct Song: Codable, Equatable {
        var bpm: Double
        /// A bar line (seconds in the file), beats in a bar.
        var bar: Double, beats: Int
        /// How sure the grid is, 0 to 1.
        var sure: Double
        /// Loudness of every bar against the loudest one (dB, 0 or less), from the first whole bar.
        var bars: [Double]
        var firstBar: Double
    }

    var key: String
    var name: String
    var kind = Kind.video
    var shot: Date?
    /// The date is from the camera, not only the date of the file.
    var dated = false
    var length = 0.0
    var width = 0, height = 0
    var fps = 0.0
    /// "S-Log3", "Apple Log", "HDR", and the filter that turns it into normal colors.
    var log: String?
    var filter: String?
    /// Why it can't be used (a camera format this Mac doesn't play).
    var problem: String?

    var moments: [Moment] = []
    var night: Bool?
    /// What is in the picture, the surest first ("outdoor", "people", "park").
    var tags: [String] = []
    var good: [Good] = []
    /// More takes of a move in one file are more of these. People repeat a move until they like it.
    var passes: [Pass] = []

    /// It has a sound track.
    var hasSound = false
    var loudness: Double?
    /// How loud the quiet moments are (dBFS).
    var floor: Double?
    var sounds: [Sound] = []
    /// What the rest sounds like ("wind", "traffic").
    var noise: [String] = []
    var words: [Spoken.Word] = []
    /// Someone speaks here, but nobody could write it down yet: the speech model wasn't on this Mac.
    var unheard: Bool?
    /// Its sound and words are known, the picture isn't measured yet: that takes many times longer.
    var unseen: Bool?
    /// Someone in the picture talks to the camera here.
    var talk: [Span] = []
    var song: Song?

    /// From here on the ear is believed. Below it a sound is only a tip.
    static let sure = 0.6

    /// Nothing worth keeping is heard in this part: no words, no shout the ear is sure about, no music.
    func noise(_ from: Double, _ to: Double) -> Bool {
        func inside(_ a: Double, _ b: Double) -> Bool { a < to - 0.05 && b > from + 0.05 }
        return song == nil && unheard != true && !words.contains { inside($0.from, $0.to) } && !sounds.contains { $0.sure > Self.sure && inside($0.from, $0.to) }
    }

    /// Nothing in the sound is worth keeping: no words, no shout, no music.
    var onlyNoise: Bool { hasSound && words.isEmpty && unheard != true && sounds.isEmpty && song == nil }
}

extension FootageFile {
    static let greetings: Set<String> = ["ahoj", "ahojky", "čau", "čauky", "čaues", "nazdar", "nazdárek", "zdar", "zdárek", "zdarec", "zdravím", "zdravíme", "čus", "čusky", "hej", "hello", "helou", "hi", "hey", "ciao", "dobrý", "dobrou"]

    /// Words said in groups, a longer pause between them.
    var sentences: [(from: Int, to: Int)] {
        var out: [(from: Int, to: Int)] = []
        for k in words.indices {
            if let l = out.last, words[k].from - words[k - 1].to < 1.0 { out[out.count - 1] = (l.from, k + 1) } else { out.append((k + 1, k + 1)) }
        }
        return out
    }

    /// The same, and another voice is another group.
    private func parts(_ cast: Cast) -> [(from: Int, to: Int, who: String?)] {
        let runs = cast.isMore ? cast.runs(key, words) : []
        guard !runs.isEmpty else { return sentences.map { ($0.from, $0.to, nil) } }
        var out: [(from: Int, to: Int, who: String?)] = []
        for s in sentences {
            for r in runs {
                let c = r.words.clamped(to: (s.from - 1)..<s.to)
                if !c.isEmpty { out.append((c.lowerBound + 1, c.upperBound, cast.tag(r.who))) }
            }
        }
        return out
    }

    /// The camera's work in a word.
    var camera: String {
        guard moments.count > 3 else { return "" }
        let s = median(moments.map(\.shake)), p = median(moments.map(\.pan))
        if s > 1.6 { return "shaky" }
        if p > 1.2 { return "moving camera" }
        return s < 0.12 && p < 0.12 ? "tripod" : "handheld"
    }

    var movement: String {
        guard moments.count > 3 else { return "" }
        let m = median(moments.map(\.move))
        return m > 0.45 ? "a lot of movement" : m > 0.18 ? "movement" : "calm"
    }

    var people: Int { moments.map(\.faces).max() ?? 0 }

    /// Where across the picture (0 left, 1 right) the one who talks is between these times: of more people the one
    /// whose mouth moves most, otherwise the biggest. Nil without faces.
    func speaker(_ from: Double, _ to: Double) -> Double? {
        let here = moments.filter { $0.at >= from - 0.15 && $0.at <= to + 0.15 }
        var groups: [(x: [Double], size: Double, moved: Double, last: Double)] = []
        for f in here.flatMap({ $0.who ?? [] }) {
            if let k = groups.indices.min(by: { abs(groups[$0].x.last! - f.x) < abs(groups[$1].x.last! - f.x) }), abs(groups[k].x.last! - f.x) < 0.12 {
                groups[k].x.append(f.x)
                groups[k].size += f.size
                groups[k].moved += abs(f.mouth - groups[k].last)
                groups[k].last = f.mouth
            } else { groups.append(([f.x], f.size, 0, f.mouth)) }
        }
        // (someone passing by is not a person of this clip)
        groups.removeAll { $0.x.count * 4 < here.count }
        guard let best = groups.max(by: { ($0.moved, $0.size) < ($1.moved, $1.size) }) else { return nil }
        return median(best.x)
    }

    private func median(_ v: [Double]) -> Double { v.isEmpty ? 0 : v.sorted()[v.count / 2] }

    /// For a model, and readable for a person: what the file is, then the picture, then the sound.
    /// `src`: the short name in a project, `cast`: whose words they are.
    func text(_ src: String? = nil, words most: Int = 40, cast: Cast = Cast()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss"
        var head = [src, name].compactMap { $0 }.joined(separator: " ")
        head += shot.map { "  \(f.string(from: $0))\(dated ? "" : " (file date)")" } ?? "  no date"
        if let problem { return head + "\n  CAN'T BE USED: \(problem)" }
        if kind != .photo { head += "  \(length.short) s" }
        if kind != .sound { head += "  \(width)x\(height)" + (kind == .video ? " \(Int(fps.rounded())) fps" : "") }
        if let log { head += "  \(log)\(filter.map { " (filter \($0))" } ?? "")" }
        var out = [head]

        if unseen == true { out.append("  the picture isn't measured yet: calm and good parts, faces and what is in it come later (storyboard shows it already)") }
        if kind != .sound, unseen != true {
            var p = [night == true ? "night" : night == false ? "day" : nil, camera, movement].compactMap { $0 }.filter { !$0.isEmpty }
            if people > 0 { p.append("faces up to \(people)") }
            if !tags.isEmpty { p.append(tags.prefix(8).joined(separator: ", ")) }
            if !p.isEmpty { out.append("  picture: " + p.joined(separator: "; ")) }
            if !passes.isEmpty { out.append("  steady: " + passes.prefix(12).map { "\($0.from.short)-\($0.to.short) \($0.move.rawValue)" }.joined(separator: ", ")) }
            if !good.isEmpty { out.append("  good parts: " + good.prefix(6).map { "\($0.from.short)-\($0.to.short) (\($0.score))" }.joined(separator: ", ")) }
        }
        if let song {
            out.append("  song: \(song.bpm.short) BPM\(song.sure < 0.5 ? " (not sure)" : ""), bar line at \(song.bar.short), \(song.beats) beats a bar" + (loudness.map { ", \($0.short) LUFS" } ?? ""))
            if let s = song.lift { out.append("  it gets loud at \(s.map(\.short).joined(separator: ", ")) s") }
        }
        if kind == .photo { return out.joined(separator: "\n") }
        guard hasSound else { return (out + ["  no sound"]).joined(separator: "\n") }
        if song == nil {
            var s = [loudness.map { "\($0.short) LUFS" }, onlyNoise ? "ONLY NOISE" : nil, noise.isEmpty ? nil : "background \(noise.joined(separator: ", "))"].compactMap { $0 }
            s += sounds.sorted { $0.sure > $1.sure }.prefix(12).sorted { $0.from < $1.from }.map { "\($0.name) \($0.from.short)-\($0.to.short) (\(Int($0.sure * 100)) %)" }
            if !s.isEmpty { out.append("  sound: " + s.joined(separator: "; ")) }
        }
        if unheard == true { out.append("  someone speaks here, but it isn't written down yet") }
        if !talk.isEmpty { out.append("  talks to the camera: " + talk.map { "\($0.from.short)-\($0.to.short)" }.joined(separator: ", ")) }
        if most > 0, let v = cast.about(key) { out.append("  voices: \(v)") }
        var left = most
        for (a, b, who) in parts(cast) where left > 0 {
            let w = words[(a - 1)...(b - 1)]
            out.append("  w\(a)-\(b) \(w.first!.from.short)-\(w.last!.to.short) \(who.map { $0 + " " } ?? "")\"" + w.prefix(left).map(\.text).joined(separator: " ") + (w.count > left ? " ..." : "") + "\"")
            left -= w.count
        }
        if left <= 0, let l = sentences.last, l.to > most { out.append("  (\(words.count) words in all)") }
        return out.joined(separator: "\n")
    }
}

extension FootageFile.Song {
    func time(bar k: Int) -> Double { firstBar + Double(k) * 60 / bpm * Double(beats) }

    /// Where the song goes up: the first loud bar after a quieter stretch.
    var lift: [Double]? {
        guard bars.count > 8 else { return nil }
        var out: [Double] = []
        for k in 2..<bars.count - 2 {
            let before = (bars[k - 2] + bars[k - 1]) / 2, after = (bars[k] + bars[k + 1]) / 2
            if after - before > 4, after > -6, out.last.map({ time(bar: k) - $0 > 6 }) ?? true { out.append(time(bar: k)) }
        }
        return out.isEmpty ? nil : out
    }

    /// Beats from one moment of the file to another (seconds in the file); `every`: each n-th, counted from a bar line.
    func times(from a: Double, to b: Double, every n: Int = 1) -> [Double] {
        let beat = 60 / bpm, step = beat * Double(max(1, n))
        guard b > a, step > 0.05 else { return [] }
        var k = ((a - bar) / step).rounded(.up), out: [Double] = []
        while bar + k * step <= b + 1e-6 {
            out.append(bar + k * step)
            k += 1
        }
        return out
    }
}
