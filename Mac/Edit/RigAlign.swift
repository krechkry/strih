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

    static func align(_ files: [File], url: @escaping @Sendable (String) -> URL, say: @escaping @Sendable (Step) -> Void = { _ in }) async throws -> [Rig.Part] {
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
        let lines = try await lay(files, heard, url: url, say: say)
        return parts(files, lines.lines, heard, how: lines.how)
    }
    /// How much of every file was heard.
    private final class Far: @unchecked Sendable {
        private let lock = NSLock()
        private var by: [String: Double] = [:]
        func set(_ f: String, _ s: Double) -> Double { lock.lock(); defer { lock.unlock() }; by[f] = s; return by.values.reduce(0, +) }
    }

    /// Every file on the clock of the longest one.
    private static func lay(_ files: [File], _ heard: [String: Aligning.Heard], url: @escaping @Sendable (String) -> URL, say: @escaping @Sendable (Step) -> Void) async throws -> (lines: [String: Line], how: [String: String]) {
        var lines: [String: Line] = [:], how: [String: String] = [:]
        let some = files.filter { heard[$0.file] != nil }.sorted { rank($0) > rank($1) }
        guard let first = some.first else { return follow(files, lines, how) }
        lines[first.file] = Line(sure: 1)
        how[first.file] = Rig.Part.sound
        var left = Array(some.dropFirst()), grounds = [first], done = 1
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
                    if let l { lines[f.file] = l.then(base); how[f.file] = Rig.Part.sound; found.append(f); done += 1; say(.laying(done, of: files.count)) }
                    more()
                }
            }
            left.removeAll { lines[$0.file] != nil }
            grounds += found.sorted { rank($0) > rank($1) }
        }
        return follow(files, lines, how)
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

    static func parts(_ files: [File], _ lines: [String: Line], _ heard: [String: Aligning.Heard], how: [String: String]) -> [Rig.Part] {
        var out = files.map { f in
            var p = Rig.Part(file: f.file, name: f.name, length: f.length, isMic: f.isSound)
            if let l = lines[f.file] { (p.at, p.rate, p.sure, p.torn, p.how) = (l.at, 1 / l.slope, l.sure, l.torn, how[f.file]) } else { p.how = Rig.Part.lost }
            return p
        }
        // mixes a recorder made of its own tracks would be heard twice
        let tracked = Set(files.filter { $0.isSound && !isMix($0.name) && lines[$0.file] != nil }.map { stem($0.name) })
        for k in out.indices where out[k].isMic && out[k].at != nil { out[k].heard = !(isMix(out[k].name) && tracked.contains(stem(out[k].name))) }
        if !out.contains(where: \.heard) {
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
        if let main = out.filter({ $0.heard && $0.at != nil }).max(by: { $0.length < $1.length }), let l = lines[main.file] {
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
        return out.sorted { a, b in
            if a.isMic != b.isMic { return b.isMic }
            if (a.at == nil) != (b.at == nil) { return b.at == nil }
            return (a.number, a.at ?? 0, a.name) < (b.number, b.at ?? 0, b.name)
        }
    }
    private static func isMix(_ name: String) -> Bool { name.lowercased().range(of: "([ _-](lr|mix|ms|xy|st)|mix)$", options: .regularExpression) != nil }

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
