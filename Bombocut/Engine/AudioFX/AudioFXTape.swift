import Foundation

// Long sounds in the effects (iPhones with 4 GB of memory): a sound of any length goes through every effect piece by
// piece, never all of it at once. An effect keeps its memory (an echo, a filter) because every piece starts a while
// before the part that is used from it, and two neighbours go over into each other where they agree the most.

/// What an effect has to know about the whole sound when it only gets a piece of it.
struct FXKnown {
    /// The voice's middle pitch in Hz (nil: no voice in it) and the key it speaks in.
    var middle: Double?
    var key: MusicKey?
    /// Where Stutter repeats (samples).
    var spots: [Int] = []

    func moved(_ d: Int) -> FXKnown {
        var k = self
        k.spots = spots.map { $0 + d }
        return k
    }
}

/// A stereo sound of any length. A short one is in memory, a long one in two files that are gone as soon as nobody
/// uses it (they have no name any more once they are open).
final class FXTape {
    let rate: Double
    private(set) var count = 0
    /// Samples that belong to the clip; the rest rings on after it.
    var body: Int
    /// Which sample of the source the first one is.
    let start: Int
    private var gain: Float = 1
    private var l: [Float] = [], r: [Float] = []
    private var files: [Int32] = []

    /// Seconds that go through an effect in one piece (only the tests change it).
    nonisolated(unsafe) static var whole = 24.0
    /// How long the pieces of a longer sound are.
    static let piece = 15.0
    /// Seconds two neighbouring pieces both have, to find the best place to go over.
    static let shared = 1.0

    struct Failed: Error {}

    /// `room`: how long it is going to be (samples).
    init(rate: Double, room: Int, body: Int, start: Int = 0) throws {
        self.rate = rate; self.body = body; self.start = start
        guard Double(room) > rate * 30 else { return }
        for _ in 0..<2 {
            let path = FileManager.default.temporaryDirectory.appendingPathComponent("fx-" + UUID().uuidString).path
            let f = open(path, O_RDWR | O_CREAT | O_EXCL, 0o600)
            guard f >= 0 else { close(); throw Failed() }
            unlink(path)
            files.append(f)
        }
    }

    /// A sound that is in memory already.
    init(_ s: FXSound, rate: Double) {
        self.rate = rate; body = s.body; start = s.start
        l = s.l; r = s.r
        count = s.count
    }

    deinit { close() }

    private func close() {
        for f in files { Foundation.close(f) }
        files = []
    }

    /// Short enough to go through in one piece.
    var short: Bool { Double(count) <= rate * Self.whole }

    // MARK: Samples

    func append(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) throws {
        let n = min(a.count, b.count)
        guard n > 0 else { return }
        try store(a.prefix(n), b.prefix(n), at: count)
        count += n
    }

    /// Writes over what is there.
    func put(_ s: FXSound, at i: Int) throws {
        guard i >= 0, s.count > 0, i + s.count <= count else { return }
        var s = s
        if gain != 1 { s.gain(1 / Double(gain)) }
        try store(s.l[...], s.r[...], at: i)
    }

    private func store(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>, at i: Int) throws {
        guard files.count == 2 else {
            if i == l.count {
                l.append(contentsOf: a); r.append(contentsOf: b)
            } else {
                l.replaceSubrange(i..<(i + a.count), with: a); r.replaceSubrange(i..<(i + b.count), with: b)
            }
            return
        }
        for (f, x) in zip(files, [a, b]) {
            try x.withUnsafeBytes { p in
                var done = 0
                while done < p.count {
                    let n = pwrite(f, p.baseAddress! + done, p.count - done, off_t(i * 4 + done))
                    guard n > 0 else { throw Failed() }
                    done += n
                }
            }
        }
    }

    /// A piece of it, silence where there is nothing.
    func sound(_ range: Range<Int>) throws -> FXSound {
        let n = range.count
        let a = min(max(range.lowerBound, 0), count), b = min(max(range.upperBound, a), count)
        let lead = max(0, min(n, a - range.lowerBound))
        func side(_ k: Int) throws -> [Float] {
            if files.isEmpty {
                let x = k == 0 ? l : r
                if range == 0..<count { return x }
                return [Float](repeating: 0, count: lead) + x[a..<b] + [Float](repeating: 0, count: max(0, n - lead - (b - a)))
            }
            var out = [Float](repeating: 0, count: n)
            guard b > a else { return out }
            try out.withUnsafeMutableBytes { p in
                let total = (b - a) * 4
                var done = 0
                while done < total {
                    let got = pread(files[k], p.baseAddress! + lead * 4 + done, total - done, off_t(a * 4 + done))
                    guard got > 0 else { throw Failed() }
                    done += got
                }
            }
            return out
        }
        var s = FXSound(l: try side(0), r: try side(1), body: min(max(body - range.lowerBound, 0), n), start: start + range.lowerBound)
        s.gain(Double(gain))
        return s
    }

    /// Louder or quieter (only noted, the samples come out that way).
    func turn(_ g: Double) { gain *= Float(g) }

    func cut(to n: Int) {
        guard n < count else { return }
        count = n
        if files.isEmpty { l.removeLast(l.count - n); r.removeLast(r.count - n) }
    }

    /// Goes over it in stretches of a few seconds.
    func each(_ range: Range<Int>? = nil, _ look: (FXSound) throws -> Void) throws {
        let all = range ?? 0..<count, step = Int(rate * 5)
        var i = all.lowerBound
        while i < all.upperBound {
            let e = min(i + step, all.upperBound)
            try look(sound(i..<e))
            i = e
        }
    }

    func peak(_ range: Range<Int>? = nil) throws -> Double {
        var p = 0.0
        try each(range) { p = max(p, $0.peak) }
        return p
    }

    func loudness() throws -> Double? {
        if files.isEmpty { return Loudness.of(try sound(0..<count)) }
        var meter = LoudnessMeter(channels: 2)
        try each(0..<min(body, count)) { Loudness.add($0.l, $0.r, count: $0.count, to: &meter) }
        return meter.integrated()
    }

    // MARK: Through an effect

    /// The sound after `work`, `ring` samples longer. `before` and `after`: seconds the effect has to hear around a
    /// piece to do the same as with all of it. `tick` hears how far it is (0 to 1) and can stop it by throwing.
    func through(ring: Int = 0, before: Double, after: Double, known: FXKnown? = nil, tick: (Double) throws -> Void = { _ in },
                 _ work: (inout FXSound) -> Void) throws -> FXTape {
        let n = count + ring
        let out = try FXTape(rate: rate, room: n, body: body, start: start)
        if short {
            var s = try sound(0..<n)
            s.body = body
            s.known = known
            work(&s)
            try out.append(s.l[...], s.r[...])
            try tick(1)
            return out
        }
        // pieces start on whole tenths of a second, so whatever works in small steps keeps its steps
        let grid = max(1, Int(rate * 0.1))
        func whole(_ seconds: Double) -> Int { Int((seconds * rate / Double(grid)).rounded(.up)) * grid }
        let step = whole(Self.piece), pre = whole(before), post = whole(after), shared = whole(Self.shared)
        let over = max(8, Int(rate * 0.012))
        var at = 0
        var held: FXSound?
        while at < n {
            let from = max(0, at - pre)
            // no tiny last piece
            let end = n - at - step < step / 3 ? n : at + step
            var s = try sound(from..<min(n, end + shared + post))
            s.known = known?.moved(-from)
            work(&s)
            var i = at - from
            if let h = held {
                let p = Self.agree(h, s, at: i, over: over)
                try out.append(h.l[0..<p], h.r[0..<p])
                var ml = [Float](repeating: 0, count: over), mr = ml
                for k in 0..<over {
                    let g = (Float(k) + 0.5) / Float(over)
                    ml[k] = h.l[p + k] * (1 - g) + s.l[i + p + k] * g
                    mr[k] = h.r[p + k] * (1 - g) + s.r[i + p + k] * g
                }
                try out.append(ml[...], mr[...])
                i += p + over
            }
            let stop = end - from
            try out.append(s.l[i..<stop], s.r[i..<stop])
            if end < n {
                let e = min(stop + shared, s.count)
                held = FXSound(l: Array(s.l[stop..<e]), r: Array(s.r[stop..<e]), body: e - stop)
            }
            at = end
            try tick(Double(at) / Double(n))
        }
        return out
    }

    /// Where the piece before (`h`) and the next one (`s`, from `i` on) differ the least: a pause between two words,
    /// or anywhere when the effect does the same in both.
    private static func agree(_ h: FXSound, _ s: FXSound, at i: Int, over: Int) -> Int {
        let last = min(h.count, s.count - i) - over
        guard last > 0 else { return 0 }
        var best = 0, least = Float.infinity
        var p = 0
        while p <= last {
            var d: Float = 0
            for k in p..<(p + over) {
                let a = h.l[k] - s.l[i + k], b = h.r[k] - s.r[i + k]
                d += a * a + b * b
            }
            if d < least { least = d; best = p }
            p += over / 2
        }
        return best
    }

    /// The same sound with only its first seconds worked on (what they end with must stay as it was).
    func beginning(_ seconds: Double, _ work: (inout FXSound) -> Void) throws -> FXTape {
        let to = min(count, Int(rate * seconds))
        let out = try FXTape(rate: rate, room: count, body: body, start: start)
        var s = try sound(0..<to)
        work(&s)
        try out.append(s.l[...], s.r[...])
        try each(to..<count) { try out.append($0.l[...], $0.r[...]) }
        return out
    }

    /// The same sound with only its last seconds worked on (what they start with must stay as it was).
    func ending(_ seconds: Double, _ work: (inout FXSound) -> Void) throws -> FXTape {
        let from = max(0, body - Int(rate * seconds))
        let out = try copy(0..<from, room: count)
        var s = try sound(from..<count)
        work(&s)
        try out.append(s.l[...], s.r[...])
        return out
    }

    /// A piece of it as a sound of its own.
    func copy(_ range: Range<Int>, room: Int? = nil, body b: Int? = nil) throws -> FXTape {
        let out = try FXTape(rate: rate, room: room ?? range.count, body: b ?? body, start: start + range.lowerBound)
        try each(range) { try out.append($0.l[...], $0.r[...]) }
        return out
    }

    // MARK: Listening to all of it

    /// The voice's pitch from the first sample to the last, heard piece by piece.
    func voice() throws -> (middle: Double?, key: MusicKey?) {
        var f0: [Double] = []
        var hop = 0
        let step = Int(rate * 0.1) * 150, around = Int(rate * 0.1) * 3
        var at = 0
        while at < count {
            let from = max(0, at - around), end = min(count, at + step)
            let track = Autotune.pitch(FXMath.mono(try sound(from..<min(count, end + around))), rate: rate)
            hop = track.hop
            let a = (at - from) / hop, b = min(track.f0.count, (end - from) / hop)
            if a < b { f0 += track.f0[a..<b] }
            at = end
        }
        let track = Autotune.PitchTrack(hop: max(hop, 1), f0: f0)
        return (VoiceShift.middle(track), KeyDetect.key(fromPitch: track))
    }

    /// How loud every hundredth of a second is.
    func levels() throws -> [Double] {
        var e: [Double] = []
        try each { e += Stutter.levels(FXMath.mono($0), rate: self.rate) }
        return e
    }
}
