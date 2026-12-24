import Foundation

// Which camera of a podcast is seen when, by who speaks. Who speaks comes from the microphones (everybody is loudest in
// their own) or from the voices told apart in one recording (Voices.swift). The rest is taste, and it is written here.

/// Somebody speaks from here to there. `who`: the file of their microphone, or "voice 1" of the recording that is heard.
struct Speaking: Equatable, Sendable {
    var who: String
    var from: Double, to: Double
    var length: Double { to - from }
}

enum Switching {
    enum Pace: String, Codable, CaseIterable, Sendable {
        case calm, normal, lively
        /// No camera is seen for less than this.
        var shortest: Double { switch self { case .calm: 6; case .normal: 3.5; case .lively: 2 } }
        /// Somebody who talks this long gets a look at everybody (or at who listens) in between.
        var breather: Double { switch self { case .calm: 60; case .normal: 32; case .lively: 18 } }
        var breath: Double { switch self { case .calm: 6; case .normal: 4.5; case .lively: 3 } }
    }
    /// A word or two into somebody else's talk ("yes", "really?") is no reason to look away.
    static let aside = 1.3

    // MARK: Who speaks, by the microphones

    struct Mic: Sendable {
        var id: String
        var bits: [Bit]
        /// One file of it. Loudness in dB, once a tenth of a second of its own time, and where it lies on the common clock.
        struct Bit: Sendable {
            var levels: [Float]
            var at: Double, rate: Double
            var end: Double { at + Double(levels.count) / 10 / rate }
        }
        func level(_ clock: Double) -> Float? {
            for b in bits {
                let k = Int(((clock - b.at) * b.rate * 10).rounded(.down))
                if b.levels.indices.contains(k) { return b.levels[k] }
            }
            return nil
        }
    }

    /// How loud a file is, ten times a second. Speech counts, a rumble of the table doesn't.
    static func loudness(_ url: URL, _ far: (Double) -> Void = { _ in }) async throws -> [Float] {
        let rate = 8000.0, step = 800
        var out: [Float] = [], sum: Float = 0, n = 0, last: Float = 0
        try await Aligning.read(url, rate: rate) { some, at in
            for x in some {
                let y = x - 0.95 * last
                last = x
                sum += y * y
                n += 1
                if n == step { out.append(10 * log10(sum / Float(step) + 1e-10)); (sum, n) = (0, 0) }
            }
            far(at)
        }
        return out
    }

    /// Everybody is loudest in their own microphone. nil: the microphones hear everybody alike (they lie on one table).
    static func speaking(_ mics: [Mic]) -> [Speaking]? {
        guard mics.count > 1 else { return nil }
        let all = mics.flatMap(\.bits)
        guard let from = all.map(\.at).min(), let to = all.map(\.end).max(), to - from > 10 else { return nil }
        let n = Int((to - from) * 10)
        // what is a voice and what the room
        let floors = mics.map { m in let s = m.bits.flatMap(\.levels).sorted(); return s.isEmpty ? 0 : s[s.count / 10] }
        var rows: [[Float]?] = []
        rows.reserveCapacity(n)
        for k in 0..<n {
            let t = from + (Double(k) + 0.5) / 10, l = mics.map { $0.level(t) }
            rows.append(l.allSatisfy { $0 != nil } ? l.map { $0! } : nil)
        }
        let loud = rows.map { r in r.map { r in zip(r, floors).contains { $0 - $1 > 12 } } ?? false }
        // one microphone is set louder than another: the middle between "mine speaks" and "the other one speaks"
        var set = [Float](repeating: 0, count: mics.count), apart = false
        for m in 1..<mics.count {
            var d: [Float] = []
            for (k, r) in rows.enumerated() where loud[k] { d.append(r![m] - r![0]) }
            guard d.count > 50 else { return nil }
            d.sort()
            let a = d[d.count / 50], b = d[d.count - 1 - d.count / 50]
            if b - a > 8 { apart = true }
            set[m] = (a + b) / 2
        }
        guard apart else { return nil }
        // whose tenth of a second it is, decided by the second around it
        var who = [Int](repeating: -1, count: n)
        for k in 0..<n where loud[k] {
            var sum = [Float](repeating: 0, count: mics.count), many: Float = 0
            for j in max(0, k - 3)...min(n - 1, k + 3) where loud[j] { for m in mics.indices { sum[m] += rows[j]![m] - set[m] }; many += 1 }
            who[k] = sum.indices.max { sum[$0] < sum[$1] }!
        }
        var out: [Speaking] = []
        for k in 0..<n where who[k] >= 0 {
            let a = from + Double(k) / 10, id = mics[who[k]].id
            // (a breath doesn't end what somebody says)
            if let l = out.last, l.who == id, a - l.to < 0.7 { out[out.count - 1].to = a + 0.1 } else { out.append(Speaking(who: id, from: a, to: a + 0.1)) }
        }
        return out.filter { $0.length >= 0.25 }
    }

    // MARK: Which camera

    struct Plan {
        /// Everything on the timeline: who speaks, the camera each of them is on, cameras with everybody.
        var said: [Speaking]
        var cameras: [String: Int]
        var wide: [Int]
        var length: Double
        var pace = Pace.normal
        /// Where every camera has a picture.
        var runs: [Int: [ClosedRange<Double>]] = [:]
    }

    static func shots(_ p: Plan) -> [Project.RigShot] {
        typealias Shot = Project.RigShot
        let shortest = p.pace.shortest, wide = p.wide.first
        guard p.length > 1, !p.said.isEmpty, Set(p.cameras.values).union(p.wide).count > 1 else { return [] }
        // whoever is on no camera of their own is seen with everybody
        func camera(_ who: String) -> Int? { p.cameras[who] ?? wide }
        let turns = main(p.said), pauses = breaths(p.said)

        // whose turn it is, from the first word (a little before it, when it is quiet there)
        var blocks: [Shot] = []
        for (k, t) in turns.enumerated() {
            guard let c = camera(t.who) else { continue }
            let quiet = k > 0 ? max(0, t.from - turns[k - 1].to) : t.from
            let from = blocks.isEmpty ? 0 : max(blocks.last!.from + 0.01, t.from - min(0.2, quiet / 2))
            if !blocks.isEmpty { blocks[blocks.count - 1].to = from }
            if let l = blocks.last, l.camera == c { continue }
            blocks.append(Shot(from: from, to: p.length, camera: c))
        }
        guard !blocks.isEmpty else { return [] }
        blocks[blocks.count - 1].to = p.length
        // both at once: everybody
        if let wide { for (a, b) in together(p.said) where b - a >= 1.5 { blocks = put(Shot(from: a, to: b, camera: wide), into: blocks) } }
        blocks = tidy(blocks)

        // a quick exchange is one picture of everybody, not tennis
        var out: [Shot] = [], k = 0
        while k < blocks.count {
            var j = k
            while j < blocks.count, blocks[j].length < shortest { j += 1 }
            if j - k >= 3 || j - k >= 1 && blocks[k..<j].reduce(0, { $0 + $1.length }) >= shortest {
                let some = blocks[k..<j], long = Dictionary(grouping: some, by: \.camera).max { a, b in a.value.reduce(0) { $0 + $1.length } < b.value.reduce(0) { $0 + $1.length } }!.key
                out.append(Shot(from: some.first!.from, to: some.last!.to, camera: j - k >= 2 ? wide ?? long : long))
                k = j
            } else if j > k {
                // too short to be seen: the one before stays, at the very start the next one is there already
                for b in blocks[k..<j] { if out.isEmpty { if j < blocks.count { blocks[j].from = b.from; break } else { out.append(b) } } else { out[out.count - 1].to = b.to } }
                k = j
            } else { out.append(blocks[k]); k += 1 }
        }
        out = tidy(out)
        out = lengthened(out, shortest)

        // somebody talks for long: a look at everybody, or at who listens
        var full: [Shot] = [], turn = 0
        for s in out {
            guard s.length > p.pace.breather + p.pace.breath + shortest + 1 else { full.append(s); continue }
            var at = s.from
            while s.to - at > p.pace.breather + p.pace.breath + shortest + 1 {
                let last = s.to - p.pace.breath - 1 - shortest, want = min(last, at + p.pace.breather * (turn % 2 == 0 ? 0.8 : 1.05))
                let near = pauses.filter { abs($0 - want) < p.pace.breather * 0.3 && $0 <= last }.min { abs($0 - want) < abs($1 - want) } ?? want
                let others = p.cameras.values.filter { $0 != s.camera }.sorted()
                guard let c = (p.wide.filter { $0 != s.camera } + (others.isEmpty ? [] : [others[turn % others.count]])).first(where: { runs(p, $0, near, near + p.pace.breath) }) else { break }
                let back = pauses.filter { abs($0 - near - p.pace.breath) < 1 && $0 - near > p.pace.shortest * 0.7 }.min { abs($0 - near - p.pace.breath) < abs($1 - near - p.pace.breath) } ?? near + p.pace.breath
                full.append(Shot(from: at, to: near, camera: s.camera))
                full.append(Shot(from: near, to: back, camera: c))
                at = back
                turn += 1
            }
            full.append(Shot(from: at, to: s.to, camera: s.camera))
        }
        // who is there, and good bye
        if let wide, let f = full.first, f.camera != wide, f.length > p.pace.breath + shortest { full = put(Shot(from: 0, to: p.pace.breath, camera: wide), into: full) }
        if let wide, let l = full.last, l.camera != wide, l.length > p.pace.breath + shortest { full = put(Shot(from: p.length - p.pace.breath, to: p.length, camera: wide), into: full) }

        // a camera that didn't run there
        var ran: [Shot] = []
        for s in full {
            guard let r = p.runs[s.camera] else { ran.append(s); continue }
            var at = s.from
            for x in r where x.upperBound > s.from && x.lowerBound < s.to {
                let a = max(at, x.lowerBound), b = min(s.to, x.upperBound)
                if a - at > 0.05 { ran.append(Shot(from: at, to: a, camera: other(p, s.camera, at, a))) }
                if b > a { ran.append(Shot(from: a, to: b, camera: s.camera)) }
                at = max(at, b)
            }
            if s.to - at > 0.05 { ran.append(Shot(from: at, to: s.to, camera: other(p, s.camera, at, s.to))) }
        }
        return seen(tidy(ran), p)
    }
    /// Where a camera was started or stopped a moment from a change, only a flash of it would be left: a neighbour that
    /// has a picture there stays instead, and what has to jump in for a camera is seen long enough.
    private static func seen(_ l: [Project.RigShot], _ p: Plan) -> [Project.RigShot] {
        var out = l, stays: Set<Double> = []
        for k in out.indices.dropFirst() { out[k].from = out[k - 1].to }
        if !out.isEmpty { out[0].from = 0; out[out.count - 1].to = p.length }
        // (a look at everybody that ends in a breath may be a little shorter)
        let shortest = p.pace.shortest, least = shortest * 0.7
        while out.count > 1 {
            // the shortest of them first
            let short = out.indices.filter { out[$0].length < least - 1e-6 && !stays.contains(out[$0].from) }
            guard let k = short.min(by: { out[$0].length < out[$1].length }) else { break }
            let s = out[k], near = [k - 1, k + 1].filter { out.indices.contains($0) }
            if let n = near.filter({ runs(p, out[$0].camera, s.from, s.to) }).max(by: { out[$0].length < out[$1].length }) {
                if n < k { out[n].to = s.to } else { out[n].from = s.from }
                out.remove(at: k)
                out = tidy(out)
                continue
            }
            let need = shortest - s.length
            if k + 1 < out.count, out[k + 1].length - need >= shortest, runs(p, s.camera, s.from, s.to + need) {
                (out[k].to, out[k + 1].from) = (s.to + need, s.to + need)
            } else if k > 0, out[k - 1].length - need >= shortest, runs(p, s.camera, s.from - need, s.to) {
                (out[k].from, out[k - 1].to) = (s.from - need, s.from - need)
            } else { stays.insert(s.from) }
        }
        return out
    }

    private static func runs(_ p: Plan, _ c: Int, _ a: Double, _ b: Double) -> Bool { p.runs[c].map { $0.contains { $0.lowerBound <= a + 0.05 && $0.upperBound >= b - 0.05 } } ?? true }
    private static func other(_ p: Plan, _ c: Int, _ a: Double, _ b: Double) -> Int { (p.wide + p.cameras.values.sorted()).first { $0 != c && runs(p, $0, a, b) } ?? c }

    /// Whose turn it is: short words into somebody else's talk don't count, what one says with breaths is one turn.
    static func main(_ said: [Speaking]) -> [Speaking] {
        let all = joined(said.sorted { $0.from < $1.from })
        // a word over what somebody else is just saying
        var some: [Speaking] = [], open: [Speaking] = []
        for (k, t) in all.enumerated() {
            open.removeAll { $0.to < t.from }
            var next = k + 1, over = open.contains { $0.who != t.who && $0.to >= t.to }
            while !over, next < all.count, all[next].from <= t.from { over = all[next].who != t.who && all[next].to >= t.to; next += 1 }
            open.append(t)
            if t.length >= aside || !over { some.append(t) }
        }
        // a word between two sentences of the same person
        var out: [Speaking] = []
        for t in joined(some) {
            out.append(t)
            while out.count > 2 {
                let n = out.count, (a, b, c) = (out[n - 3], out[n - 2], out[n - 1])
                guard a.who == c.who, b.length < aside, c.from - a.to < aside + 1.5 else { break }
                out.removeLast(2)
                out[n - 3].to = max(a.to, c.to)
            }
        }
        return out
    }
    private static func joined(_ l: [Speaking]) -> [Speaking] {
        var out: [Speaking] = [], last: [String: Int] = [:]
        for t in l {
            if let k = last[t.who], t.from - out[k].to < 1.2, k == out.count - 1 || out[k].to >= t.from { out[k].to = max(out[k].to, t.to) } else {
                last[t.who] = out.count
                out.append(t)
            }
        }
        return out
    }
    /// Where two talk at once.
    static func together(_ said: [Speaking]) -> [(Double, Double)] {
        let s = said.sorted { $0.from < $1.from }
        var out: [(Double, Double)] = []
        for k in s.indices.dropLast() {
            for j in s.index(after: k)..<s.count {
                if s[j].from >= s[k].to { break }
                if s[j].who != s[k].who { let a = s[j].from, b = min(s[k].to, s[j].to); if let l = out.last, a - l.1 < 0.5 { out[out.count - 1].1 = max(l.1, b) } else { out.append((a, b)) } }
            }
        }
        return out
    }
    /// Moments nobody says anything: a change is least in the way there.
    private static func breaths(_ said: [Speaking]) -> [Double] {
        let s = said.sorted { $0.from < $1.from }
        var out: [Double] = [], end = 0.0
        for t in s { if t.from - end > 0.15 { out.append((t.from + end) / 2) }; end = max(end, t.to) }
        return out
    }
    static func put(_ s: Project.RigShot, into l: [Project.RigShot]) -> [Project.RigShot] {
        var out: [Project.RigShot] = [], done = false
        for x in l {
            if x.to <= s.from || x.from >= s.to { if x.from >= s.to, !done { out.append(s); done = true }; out.append(x); continue }
            if x.from < s.from { out.append(.init(from: x.from, to: s.from, camera: x.camera)) }
            if !done { out.append(s); done = true }
            if x.to > s.to { out.append(.init(from: s.to, to: x.to, camera: x.camera)) }
        }
        return out
    }
    static func tidy(_ l: [Project.RigShot]) -> [Project.RigShot] {
        var out: [Project.RigShot] = []
        for s in l where s.length > 0.001 { if let k = out.last, k.camera == s.camera, s.from - k.to < 0.01 { out[out.count - 1].to = s.to } else { out.append(s) } }
        return out
    }
    /// Whatever is still too short takes a little from its longer neighbour, or gives way to it.
    private static func lengthened(_ l: [Project.RigShot], _ shortest: Double) -> [Project.RigShot] {
        var out: [Project.RigShot] = []
        for var s in l {
            if var last = out.last, last.length < shortest {
                let need = shortest - last.length
                if s.length - need >= shortest { last.to += need; s.from += need; out[out.count - 1] = last } else if out.count > 1 { out.removeLast(); out[out.count - 1].to = s.from }
            }
            out.append(s)
        }
        if out.count > 1, out.last!.length < shortest { let to = out.removeLast().to; out[out.count - 1].to = to }
        return tidy(out)
    }
}

extension Rig {
    /// Who is on a camera: a voice, everybody (`wide`), or nobody the app should know about.
    mutating func put(_ voice: String?, wide: Bool, on camera: Int) {
        for k in parts.indices where !parts[k].isMic && parts[k].number == camera { (parts[k].voice, parts[k].wide) = (wide ? nil : voice, wide) }
    }
    /// There is somewhere to switch to for these voices.
    func canSwitch(_ voices: [String]) -> Bool {
        let cams = parts.filter { !$0.isMic && $0.at != nil }
        return Set(cams.filter { $0.wide || $0.voice.map(voices.contains) == true }.map(\.number)).count > 1
    }
}

extension Project {
    /// Seconds of the common clock as they lie on the timeline now, what was cut out left out.
    func onTimeline(_ said: [Speaking]) -> [Speaking] {
        let spans = rigSpans.sorted { $0.clock < $1.clock }
        var out: [Speaking] = [], first = 0
        for t in said.sorted(by: { $0.from < $1.from }) {
            while first < spans.count, spans[first].clock + spans[first].length <= t.from { first += 1 }
            var k = first
            while k < spans.count, spans[k].clock < t.to {
                let s = spans[k], a = max(t.from, s.clock), b = min(t.to, s.clock + s.length)
                if b - a > 0.05 { out.append(Speaking(who: t.who, from: s.from + a - s.clock, to: s.from + b - s.clock)) }
                k += 1
            }
        }
        return out.sorted { $0.from < $1.from }
    }
    /// Where every camera has a picture on the timeline.
    var rigRuns: [Int: [ClosedRange<Double>]] {
        guard let rig else { return [:] }
        var out: [Int: [ClosedRange<Double>]] = [:]
        for n in rig.cameras {
            var some: [ClosedRange<Double>] = []
            for s in rigSpans {
                for p in rig.camera(n) {
                    let a = max(s.clock, p.at!), b = min(s.clock + s.length, p.end!)
                    guard b - a > Self.rigMin else { continue }
                    let r = (s.from + a - s.clock)...(s.from + b - s.clock)
                    if let l = some.last, r.lowerBound - l.upperBound < 0.02 { some[some.count - 1] = l.lowerBound...max(l.upperBound, r.upperBound) } else { some.append(r) }
                }
            }
            out[n] = some.sorted { $0.lowerBound < $1.lowerBound }
        }
        return out
    }
    /// Somebody (or the app) has changed the cameras: another one than the first is seen where the first one ran.
    var isSwitched: Bool {
        guard let rig, let first = rig.cameras.first else { return false }
        let ran = rigRuns[first] ?? []
        return rigShots.contains { s in s.camera != first && ran.contains { min($0.upperBound, s.to) - max($0.lowerBound, s.from) > 0.1 } }
    }
    /// The cameras by who speaks: `said` on the common clock.
    mutating func switchCameras(_ said: [Speaking], pace: Switching.Pace) -> Bool {
        let list = shots(by: said, pace: pace)
        guard !list.isEmpty else { return false }
        show(list)
        return true
    }
    func shots(by said: [Speaking], pace: Switching.Pace) -> [RigShot] {
        guard let rig else { return [] }
        let cams = rig.parts.filter { !$0.isMic && $0.at != nil }
        var by: [String: Int] = [:]
        for c in cams.sorted(by: { $0.number < $1.number }) { if !c.wide, let v = c.voice, by[v] == nil { by[v] = c.number } }
        let runs = rigRuns, wide = Array(Set(cams.filter(\.wide).map(\.number))).sorted()
        return inCuts(Switching.shots(.init(said: onTimeline(said), cameras: by, wide: wide, length: duration, pace: pace, runs: runs)), runs)
    }
    /// Beside a cut of the talk a change of the camera would be a flash of a few frames: it happens in the cut.
    static let besideCut = 0.4
    private func inCuts(_ list: [RigShot], _ runs: [Int: [ClosedRange<Double>]]) -> [RigShot] {
        var out = list
        let cuts = rigSpans.map(\.from).filter { $0 > 0.01 }
        for k in out.indices.dropFirst() {
            let t = out[k].from
            guard let c = cuts.min(by: { abs($0 - t) < abs($1 - t) }), c != t, abs(c - t) < Self.besideCut else { continue }
            guard abs(out[k - 1].to - t) < 0.02, c - out[k - 1].from > 1, out[k].to - c > 1 else { continue }
            // (whoever is seen longer has to have a picture there)
            let longer = c > t ? out[k - 1].camera : out[k].camera, a = min(c, t), b = max(c, t)
            guard runs[longer]?.contains(where: { $0.lowerBound <= a + 0.001 && $0.upperBound >= b - 0.001 }) == true else { continue }
            (out[k - 1].to, out[k].from) = (c, c)
        }
        return out
    }
}
