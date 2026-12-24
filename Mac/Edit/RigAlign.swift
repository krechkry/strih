import AVFoundation

/// All files of a podcast laid on one clock: which is a camera and which a microphone, which files are one camera that
/// cut its recording into pieces, whose sound is worth hearing. What can't be laid by its sound is said, not guessed.
enum RigAlign {
    struct File: Sendable, Equatable {
        var file: String, name: String, isSound: Bool, length: Double
        var aspect: Double?, taken: Date?
    }
    /// How far it is: seconds of sound heard out of all of them, then laying file after file.
    enum Step: Sendable, Equatable { case listening(Double), laying(Int, of: Int) }

    typealias Line = Aligning.Line

    /// `known`: recordings that lie on the clock already, the others are laid to them (then all of them come back).
    static func align(_ files: [File], known: [Rig.Part] = [], url: @escaping @Sendable (String) -> URL, say: @escaping @Sendable (Step) -> Void = { _ in }) async throws -> [Rig.Part] {
        let old = Dictionary(known.compactMap { p in p.at.map { (p.file, Line(at: $0, slope: 1 / p.rate, sure: 1)) } }, uniquingKeysWith: { a, _ in a })
        // (against two of the best of them, not against all: each is three hours)
        let ground = known.filter { old[$0.file] != nil }.sorted { ($0.heard ? 1 : 0, $0.length) > ($1.heard ? 1 : 0, $1.length) }.prefix(2)
        let files = ground.map { File(file: $0.file, name: $0.name, isSound: $0.isMic, length: $0.length) } + files.filter { old[$0.file] == nil }
        let all = max(1, files.reduce(0) { $0 + $1.length }), far = Far()
        var heard: [String: Aligning.Heard] = [:]
        // four at once: more only wait for the disk
        try await withThrowingTaskGroup(of: (String, Aligning.Heard?).self) { g in
            var next = files.makeIterator()
            func more() {
                guard let f = next.next() else { return }
                g.addTask(priority: .userInitiated) {
                    let h = try? await Aligning.listen(url(f.file)) { s in say(.listening(min(1, far.set(f.file, s) / all))) }
                    try Task.checkCancellation()
                    return (f.file, h)
                }
            }
            for _ in 0..<4 { more() }
            while let (f, h) = try await g.next() { if let h, h.frames > 300 { heard[f] = h }; more() }
        }
        say(.laying(0, of: files.count))
        let lines = try await lay(files, heard, old.filter { l in ground.contains { $0.file == l.key } }, url: url, say: say)
        guard !old.isEmpty else { return parts(files, lines.lines, heard, how: lines.how) }
        let new = files.filter { old[$0.file] == nil }
        return joined(known, parts(new, lines.lines.filter { old[$0.key] == nil }, heard, how: lines.how, based: false))
    }
    /// The new ones after those that are there, with numbers of their own. The first microphone takes over the sound.
    static func joined(_ known: [Rig.Part], _ new: [Rig.Part]) -> [Rig.Part] {
        var known = known.filter { k in !new.contains { $0.file == k.file } }, new = new
        for mic in [false, true] {
            let most = known.filter { $0.isMic == mic && $0.at != nil }.map(\.number).max() ?? 0
            for k in new.indices where new[k].isMic == mic { new[k].number += most }
        }
        for k in new.indices where !new[k].isMic { new[k].heard = false }
        if new.contains(where: { $0.isMic && $0.heard && $0.at != nil }) { for k in known.indices where !known[k].isMic { known[k].heard = false } }
        return sorted(known + new)
    }
    /// How much of every file was heard.
    private final class Far: @unchecked Sendable {
        private let lock = NSLock()
        private var by: [String: Double] = [:]
        func set(_ f: String, _ s: Double) -> Double { lock.lock(); defer { lock.unlock() }; by[f] = s; return by.values.reduce(0, +) }
    }

    /// Every file on one clock. Recordings that hear each other make a group, laid to its longest one.
    private static func lay(_ files: [File], _ heard: [String: Aligning.Heard], _ known: [String: Line], url: @escaping @Sendable (String) -> URL, say: @escaping @Sendable (Step) -> Void) async throws -> (lines: [String: Line], how: [String: String]) {
        var left = files.filter { heard[$0.file] != nil }.sorted { rank($0) > rank($1) }
        var groups: [[String: Line]] = []
        repeat {
            var lines = known
            if known.isEmpty {
                guard let first = left.first else { break }
                lines[first.file] = Line(sure: 1)
            }
            var grounds = left.filter { lines[$0.file] != nil }
            left.removeAll { lines[$0.file] != nil }
            // against the longest, then what is left against those that are laid already
            while let ground = grounds.first, !left.isEmpty {
                grounds.removeFirst()
                let h = heard[ground.file]!, field = Aligning.Field(h), base = lines[ground.file]!
                var found: [File] = []
                try await withThrowingTaskGroup(of: (File, Line?).self) { g in
                    var next = left.makeIterator()
                    func more() {
                        guard let f = next.next() else { return }
                        let x = heard[f.file]!
                        g.addTask(priority: .userInitiated) {
                            guard let r = Aligning.rough(x, in: h, field: field) else { return (f, nil) }
                            let l = try? await Aligning.fine(r, url(f.file), x, in: url(ground.file), h)
                            try Task.checkCancellation()
                            return (f, l)
                        }
                    }
                    for _ in 0..<3 { more() }
                    while let (f, l) = try await g.next() {
                        if let l { lines[f.file] = l.then(base); found.append(f); say(.laying(files.count - left.count + found.count, of: files.count)) }
                        more()
                    }
                }
                left.removeAll { lines[$0.file] != nil }
                grounds += found.sorted { rank($0) > rank($1) }
            }
            groups.append(lines)
        } while known.isEmpty && !left.isEmpty
        let lines = known.isEmpty ? inRow(groups, files) : groups.first ?? [:]
        return follow(files, lines, lines.mapValues { _ in Rig.Part.sound })
    }
    /// The group most of the talk is in. Another one with a camera and somebody it agrees with is the same talk after a
    /// break and goes on behind it. A recording that hears nobody belongs nowhere, however long it is.
    static func inRow(_ groups: [[String: Line]], _ files: [File]) -> [String: Line] {
        let by = Dictionary(files.map { ($0.file, $0) }, uniquingKeysWith: { a, _ in a })
        func seen(_ g: [String: Line]) -> Bool { g.keys.contains { by[$0]?.isSound == false } }
        func long(_ g: [String: Line]) -> Double { g.keys.reduce(0) { $0 + (by[$1]?.length ?? 0) } }
        let some = groups.filter { $0.count > 1 && seen($0) }
        guard some.count > 1 else { return some.first ?? groups.max { ($0.count > 1 ? 1 : 0, long($0)) < ($1.count > 1 ? 1 : 0, long($1)) } ?? [:] }
        func when(_ g: [String: Line]) -> Date? { g.keys.compactMap { by[$0]?.taken }.min() }
        func name(_ g: [String: Line]) -> String { g.keys.compactMap { by[$0] }.filter { !$0.isSound }.map(\.name).min { $0.localizedStandardCompare($1) == .orderedAscending } ?? "" }
        let row = some.sorted { a, b in
            if let x = when(a), let y = when(b), abs(x.timeIntervalSince(y)) > 1 { return x < y }
            return name(a).localizedStandardCompare(name(b)) == .orderedAscending
        }
        var out: [String: Line] = [:], end = 0.0
        for (n, g) in row.enumerated() {
            let from = g.values.map(\.at).min() ?? 0
            for (f, l) in g { var l = l; if n > 0 { l.at += end - from }; out[f] = l }
            end = out.map { f, l in l(by[f]?.length ?? 0) }.max() ?? end
        }
        return out
    }
    /// A recorder runs through, a camera is stopped: a sound a little shorter is still the better ground.
    private static func rank(_ f: File) -> Double { f.length * (f.isSound ? 1.25 : 1) }

    // MARK: What the sound didn't say

    /// Files from one recorder or one camera say where the others are.
    static func follow(_ files: [File], _ lines: [String: Line], _ how: [String: String]) -> (lines: [String: Line], how: [String: String]) {
        var lines = lines, how = how
        // tracks of one recorder: the same length to a hundredth, the same start of the name
        for a in files where a.isSound {
            for b in files where b.isSound && b.file != a.file && abs(a.length - b.length) < 0.02 && stem(a.name) == stem(b.name) {
                guard let l = lines[b.file] else { continue }
                if let own = lines[a.file] { if abs(own.at - l.at) < 0.03, (l.sure, b.file) > (own.sure, a.file) { lines[a.file] = l }; continue }
                (lines[a.file], how[a.file]) = (l, Rig.Part.same)
            }
        }
        // one file ends and another of the same camera begins: that is how the camera wrote them
        var went = true
        while went {
            went = false
            for u in files where lines[u.file] == nil {
                for q in files where q.isSound == u.isSound && lines[q.file] != nil && kin(q, u) {
                    guard let a = q.taken, let b = u.taken else { continue }
                    let d = b.timeIntervalSince(a), l = lines[q.file]!
                    var n = l
                    if abs(d - q.length) < 3 { n.at = l(q.length) } else if abs(-d - u.length) < 3 { n.at = l.at - u.length * l.slope } else { continue }
                    n.sure = min(l.sure, 0.5)
                    (lines[u.file], how[u.file]) = (n, Rig.Part.next)
                    went = true
                    break
                }
            }
        }
        // one camera, nothing else: its files come one after another
        let cams = files.filter { !$0.isSound }
        if cams.count == files.count, cams.count > 1, lines.count <= 1, cams.allSatisfy({ kin($0, cams[0]) }) {
            var at = 0.0
            for f in cams.sorted(by: { a, b in a.taken != nil && b.taken != nil && a.taken != b.taken ? a.taken! < b.taken! : a.name.localizedStandardCompare(b.name) == .orderedAscending }) {
                (lines[f.file], how[f.file]) = (Line(at: at, sure: 0.5), Rig.Part.next)
                at += f.length
            }
        }
        return (lines, how)
    }
    /// The name without its long numbers: C0012 and C0013 are one camera, Tr1 and Tr2 are two tracks.
    static func sort(of name: String) -> String { name.lowercased().replacingOccurrences(of: "[0-9]{3,}", with: "#", options: .regularExpression) }
    /// The name of a recording without the name of its track.
    static func stem(_ name: String) -> String { name.lowercased().replacingOccurrences(of: "[ _-]*(tr|ch|track|mic|input|lr|ms|mix|st|xy)?[ _-]?[0-9]{0,2}$", with: "", options: .regularExpression) }
    private static func kin(_ a: File, _ b: File) -> Bool { sort(of: a.name) == sort(of: b.name) && abs((a.aspect ?? 0) - (b.aspect ?? 0)) < 0.01 }

    // MARK: Who is who

    static func parts(_ files: [File], _ lines: [String: Line], _ heard: [String: Aligning.Heard], how: [String: String], based: Bool = true) -> [Rig.Part] {
        var lines = lines, how = how
        // no camera heard what the microphones did: the podcast is what the longest one saw, the rest is for the person
        if based, !files.contains(where: { !$0.isSound && lines[$0.file] != nil }), let c = files.filter({ !$0.isSound }).max(by: { $0.length < $1.length }) {
            (lines, how) = ([c.file: Line(sure: 1)], [c.file: Rig.Part.sound])
        }
        var out = files.map { f in
            var p = Rig.Part(file: f.file, name: f.name, length: f.length, isMic: f.isSound)
            if let l = lines[f.file] { (p.at, p.rate, p.sure, p.torn, p.how) = (l.at, 1 / l.slope, l.sure, l.torn, how[f.file]) } else { p.how = Rig.Part.lost }
            return p
        }
        // mixes a recorder made of its own tracks would be heard twice
        let tracked = Set(files.filter { $0.isSound && !isMix($0.name) && lines[$0.file] != nil }.map { stem($0.name) })
        for k in out.indices where out[k].isMic && out[k].at != nil { out[k].heard = !(isMix(out[k].name) && tracked.contains(stem(out[k].name))) }
        if based, !out.contains(where: \.heard) {
            // no microphone: the camera that hears the talk best
            let cams = out.indices.filter { out[$0].at != nil && heard[out[$0].file] != nil }
            let groups = grouped(files.filter { f in cams.contains { out[$0].file == f.file } }, lines)
            func good(_ g: [Int: [String]].Element) -> Double { g.value.reduce(0) { s, f in s + clear(heard[f]!) * heard[f]!.length } }
            if let best = groups.max(by: { good($0) < good($1) }) { for k in cams where best.value.contains(out[k].file) { out[k].heard = true } }
        }
        for sound in [false, true] {
            let mine = files.filter { $0.isSound == sound }, by = grouped(mine, lines)
            for (n, some) in by { for k in out.indices where some.contains(out[k].file) { out[k].number = n } }
        }
        // the clock runs as the sound that is heard does: it is never stretched, the pictures are
        if based, let main = out.filter({ $0.heard && $0.at != nil }).max(by: { $0.length < $1.length }), let l = lines[main.file] {
            for k in out.indices { if let x = lines[out[k].file] { let n = x.then(l.back); (out[k].at, out[k].rate) = (n.at, 1 / n.slope) } }
        }
        // a camera that cuts its recording loses nothing between the files: a hole of a frame there is a flash of another one
        for n in Set(out.filter { !$0.isMic && $0.at != nil }.map(\.number)) {
            let row = out.indices.filter { !out[$0].isMic && out[$0].number == n && out[$0].at != nil }.sorted { out[$0].at! < out[$1].at! }
            for (a, b) in zip(row, row.dropFirst()) {
                let gap = out[b].at! - out[a].end!
                if gap > 0, gap < 0.05 { out[b].at = out[a].end! }
            }
        }
        for k in out.indices where out[k].at != nil { out[k].rests = heard[out[k].file].flatMap { rests($0, out[k].rate) } }
        return sorted(out)
    }
    /// Cameras first, then microphones, what lies nowhere behind the others.
    static func sorted(_ l: [Rig.Part]) -> [Rig.Part] {
        l.sorted { a, b in
            if a.isMic != b.isMic { return b.isMic }
            if (a.at == nil) != (b.at == nil) { return b.at == nil }
            return (a.number, a.at ?? 0, a.name) < (b.number, b.at ?? 0, b.name)
        }
    }
    private static func isMix(_ name: String) -> Bool { name.lowercased().range(of: "([ _-](lr|mix|ms|xy|st)|mix)$", options: .regularExpression) != nil }

    /// Where a clock that runs wrong can be put right: the quietest tenth of a second around every place it is needed at.
    static func rests(_ h: Aligning.Heard, _ rate: Double) -> [Double]? {
        let drift = abs(rate - 1), long = Double(h.levels.count) / 10
        guard drift * long > RigSound.slip else { return nil }
        let every = RigSound.slip / drift, reach = min(every * 0.45, 20)
        var out: [Double] = [], t = every / 2
        while t < long - 1 {
            let a = max(1, Int((t - reach) * 10)), b = min(h.levels.count - 2, Int((t + reach) * 10))
            if a <= b, let k = (a...b).min(by: { h.levels[$0] < h.levels[$1] }) { out.append((Double(k) + 0.5) / 10) }
            t += every
        }
        return out
    }

    /// How far the talk stands out of the noise, in dB.
    static func clear(_ h: Aligning.Heard) -> Double {
        let s = h.levels.sorted()
        guard s.count > 20 else { return 0 }
        return Double(s[s.count * 9 / 10] - s[s.count / 10])
    }

    /// Files that are one camera, by number. The one that has most of the talk is the first.
    private static func grouped(_ files: [File], _ lines: [String: Line]) -> [Int: [String]] {
        struct Group { var files: [File], end: Double, long: Double }
        var some: [Group] = []
        for f in files.filter({ lines[$0.file] != nil }).sorted(by: { lines[$0.file]!.at < lines[$1.file]!.at }) {
            let l = lines[f.file]!, end = l(f.length)
            // the one of the same kind that ended last before this one began
            let k = some.indices.filter { some[$0].end <= l.at + 1 && kin(some[$0].files.last!, f) }.max { some[$0].end < some[$1].end }
            if let k { some[k].files.append(f); some[k].end = end; some[k].long += f.length } else { some.append(Group(files: [f], end: end, long: f.length)) }
        }
        let most = some.map(\.long).max() ?? 0
        some.sort { a, b in
            // (a few minutes more don't make a camera the first one, its name does)
            let x = a.long > most * 0.9, y = b.long > most * 0.9
            if x != y { return x }
            return a.files[0].name.localizedStandardCompare(b.files[0].name) == .orderedAscending
        }
        return Dictionary(uniqueKeysWithValues: some.enumerated().map { ($0.offset + 1, $0.element.files.map(\.file)) })
    }
}

extension RigAlign {
    /// A recording the person put at `at` to the exact place by its sound. nil: the sound says nothing there.
    static func nudge(_ p: Rig.Part, at: Double, to ground: Rig.Part, url: @escaping @Sendable (String) -> URL) async -> (at: Double, rate: Double, rests: [Double]?)? {
        guard let a = try? await Aligning.listen(url(ground.file)), let b = try? await Aligning.listen(url(p.file)) else { return nil }
        let base = Line(at: ground.at ?? 0, slope: 1 / ground.rate)
        // where the hand put it, as a line on the ground
        let hand = Line(at: at, slope: 1).then(base.back)
        guard let l = try? await Aligning.fine(hand, url(p.file), b, in: url(ground.file), a) else { return nil }
        let n = l.then(base)
        return abs(n.at - at) < 0.2 ? (n.at, 1 / n.slope, rests(b, 1 / n.slope)) : nil
    }
}
