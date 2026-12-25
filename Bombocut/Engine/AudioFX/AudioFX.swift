import Foundation

// Audio FX (AUD-00, 1.6): effects on the sound of a clip or a sound item, one after another. Plain math on arrays of
// samples (Foundation only), so the Mac app takes the files as they are and Android can port them line by line.
//
// Every effect has one main slider (`amount`, 0 to 1) and at most one more (`second`). The loudness (LUFS) stays what
// it was before the effect, the peaks stay under -1 dBFS, and the clip never gets longer: what rings on after its end
// (echo, reverb) comes back as `tail`, to be played over whatever follows.

/// The effects. Names in files: never rename a case, only add.
enum AudioFXKind: String, Codable, CaseIterable, Hashable, Sendable {
    /// The mosquito is the voice itself, tiny and hard tuned; the buzzer a synth that speaks instead of it.
    case mosquito, buzzer
    case fried
    case echo, reverb, pitch
    case phone, megaphone, underwater, wall, robot, tape, orbit
    case fan, stutter, brake
    /// Left and right (Krystof 2026-12-25).
    case pan

    /// Where a new one starts: strong enough to hear at once what it is.
    var defaults: (amount: Double, second: Double) {
        switch self {
        case .mosquito, .buzzer: return (0.8, 0.5)
        case .fried: return (0.7, 0.5)
        case .echo: return (0.5, 0.4)
        case .reverb: return (0.5, 0.5)
        case .pitch: return (0.75, 0)
        case .phone: return (0.8, 0)
        case .megaphone: return (0.7, 0.4)
        case .underwater: return (0.7, 0)
        case .wall: return (0.75, 0)
        case .robot: return (0.8, 0)
        case .tape: return (0.7, 0.4)
        case .orbit: return (1, 0.4)
        case .fan: return (0.8, 0.4)
        case .stutter: return (0.5, 0.4)
        case .brake: return (0.5, 0)
        case .pan: return (0.85, 0)
        }
    }

    /// Where the main slider changes nothing: the middle of Voice pitch and Panning, else all the way down.
    var rest: Double { self == .pitch || self == .pan ? 0.5 : 0 }

    /// It makes one sound out of both sides, or burns them both to the same level.
    var joinsSides: Bool {
        switch self {
        case .mosquito, .buzzer, .fried, .phone, .megaphone, .tape, .orbit: return true
        default: return false
        }
    }
}

/// One effect as set on a clip or a sound.
struct AudioFXItem: Codable, Hashable, Sendable {
    var extra = Extra()
    /// The effect's name in files. One this version doesn't know (from a newer app) stays in its place, plays nothing
    /// and goes back into the file as it was.
    var name: String
    /// The main slider, 0 to 1 (0: no effect; Pitch: 0.5 is the voice as it is, 0 an octave down, 1 an octave up;
    /// Panning: 0 is left, 0.5 the middle, 1 right).
    var amount: Double
    /// The other slider, 0 to 1 (what it does depends on the effect).
    var second: Double

    var kind: AudioFXKind? { AudioFXKind(rawValue: name) }

    init(_ kind: AudioFXKind, amount: Double? = nil, second: Double? = nil) {
        name = kind.rawValue
        self.amount = amount ?? kind.defaults.amount
        self.second = second ?? kind.defaults.second
    }

    enum CodingKeys: String, CodingKey { case extra, name = "kind", amount, second }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        name = try c.decode(String.self, forKey: .name)
        let usual: (amount: Double, second: Double) = AudioFXKind(rawValue: name)?.defaults ?? (0, 0)
        amount = (try? c.decodeIfPresent(Double.self, forKey: .amount)) ?? usual.amount
        second = (try? c.decodeIfPresent(Double.self, forKey: .second)) ?? usual.second
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    var a: Double { min(max(amount.isFinite ? amount : 0, 0), 1) }
    /// As it plays. Robot's One note is a yes or no and Power cut has three places, so what a slider of the first 1.6
    /// build saved between them goes to the nearest one; Underwater has no bubbles any more, whatever the file says.
    var b: Double {
        let v = min(max(second.isFinite ? second : 0, 0), 1)
        switch kind {
        case .robot: return v > 0.5 ? 1 : 0
        case .brake: return Brake.Place(v).rawValue
        case .underwater: return 0
        default: return v
        }
    }

    /// It changes nothing at this setting (or this version doesn't know it).
    var idle: Bool {
        guard let kind else { return true }
        return abs(a - kind.rest) < 0.005
    }

    /// It rings on after the clip, or it depends on where the clip starts and ends: made from the clip's own stretch
    /// only (a word that was cut out must not echo into it). The others are made from more than the clip, so trimming
    /// needs no new sound.
    var placed: Bool {
        switch kind {
        case .echo?, .reverb?, .wall?, .brake?: return true
        case .megaphone?: return b > 0.005
        default: return false
        }
    }
}

/// A stereo sound on its way through the effects.
struct FXSound {
    var l: [Float]
    var r: [Float]
    /// Samples that belong to the clip; the rest rings on after it.
    var body: Int
    /// Which sample of the source the first one is (slow movements go on over a cut).
    var start = 0
    /// What was heard in the whole sound, when this is only a piece of a long one (nil: this is all of it).
    var known: FXKnown?

    var count: Int { l.count }
    var same: Bool { l == r }
}

enum AudioFX {
    /// Goes into the made sound's cache key: change it when any effect sounds different.
    nonisolated static let version = "1"
    /// No sample goes over this (-1 dBFS).
    nonisolated static let ceiling = 0.891
    /// The soft edge at the start and past the end of a stretch. The end plays on for this long while it fades, so
    /// two halves of a split clip add up to exactly the sound they were cut from.
    nonisolated static let edge = 0.005
    /// Nothing rings on longer than this.
    nonisolated static let longestTail = 8.0

    /// The sound with the effects on it. `range`: the clip's stretch of the source (nil: all of it). Comes back
    /// `range` long plus the tail; `body` says where the tail starts. No effects: the stretch as it was.
    nonisolated static func render(_ l: [Float], _ r: [Float], rate: Double, chain: [AudioFXItem],
                                   range: Range<Int>? = nil) -> FXSound {
        let n = min(l.count, r.count)
        let whole = FXSound(l: l.count == n ? l : Array(l[0..<n]), r: r.count == n ? r : Array(r[0..<n]), body: n)
        let tape = FXTape(whole, rate: rate)
        if let out = try? run(tape, chain: chain, range: range), let s = try? out.sound(0..<out.count) { return s }
        let cut = (range ?? 0..<n).clamped(to: 0..<n)
        return FXSound(l: Array(whole.l[cut]), r: Array(whole.r[cut]), body: cut.count, start: cut.lowerBound)
    }

    /// The same for a sound of any length (it is changed on the way). `tick` hears how far it is, 0 to 1, and stops
    /// it by throwing.
    ///
    /// How much louder or quieter an effect has to be made is always measured on the whole source, so the pieces of
    /// a clip that was cut up all have the same level, and a clip split in two has no seam.
    nonisolated static func run(_ source: FXTape, chain: [AudioFXItem], range: Range<Int>? = nil,
                                tick: (Double) throws -> Void = { _ in }) throws -> FXTape {
        let n = source.count, rate = source.rate
        let cut = (range ?? 0..<n).clamped(to: 0..<n)
        let steps = panned(chain.filter { !$0.idle }).flatMap(Self.steps)
        guard !cut.isEmpty, !steps.isEmpty else { return try source.copy(cut, body: cut.count) }
        // the whole source on its way through the effects, and from the first effect that rings on also the clip's piece
        var whole = source
        // a file that starts in the middle of a sound: the effects shouldn't hear a knock
        try fadeIn(whole)
        var piece: FXTape?
        var bent = false
        for (i, step) in steps.enumerated() {
            func part(_ f: Double) throws { try tick((Double(i) + f) / Double(steps.count + 1)) }
            if step.placed && piece == nil { piece = try stretch(whole, cut) }
            guard let p = piece else {
                whole = try level(step, whole, tick: part)
                continue
            }
            // all of the source is the clip: nothing else to measure
            if cut.count == n || step.part == .brake {
                piece = try level(step, p, tick: part)
            } else if let before = try whole.loudness() {
                let after = try apply(step, to: whole, loudness: before) { try part($0 * 0.5) }
                let k = same(before, try after.loudness())
                let q = try apply(step, to: p, loudness: before) { try part(0.5 + $0 * 0.5) }
                q.turn(k)
                piece = q
                // the last step: the whole one was only needed to measure
                if i < steps.count - 1 { after.turn(k); whole = after }
            }
            bent = bent || step.bends
        }
        var s = try piece ?? stretch(whole, cut)
        // an effect that overdrives makes a jump out of the soft edge: the start gets it again
        if bent { try fadeIn(s) }
        s = try limit(s)
        try trimTail(s)
        try tick(1)
        return s
    }

    /// Seconds the chain may ring on after the clip (for the picture of it on the timeline, before it is made).
    nonisolated static func tail(_ chain: [AudioFXItem]) -> Double {
        min(longestTail, chain.filter { !$0.idle }.reduce(0) { $0 + ringing($1) })
    }

    /// The order they are really made in: the chain's own, only Panning waits for the last effect after it that would
    /// put the sound back in the middle (a phone is one sound for both ears). Else it could be on and not heard.
    nonisolated static func panned(_ chain: [AudioFXItem]) -> [AudioFXItem] {
        guard let i = chain.firstIndex(where: { $0.kind == .pan }),
              let j = chain.lastIndex(where: { $0.kind?.joinsSides == true }), j > i else { return chain }
        var out = chain
        out.insert(out.remove(at: i), at: j)
        return out
    }

    // MARK: One effect

    /// An effect is one step, some are two: the horn of the megaphone, then the street that answers;
    /// the cassette, then its hiss.
    private struct Step {
        enum Part { case effect, street, brake, hiss }
        var item: AudioFXItem
        var kind: AudioFXKind
        var part = Part.effect
        var placed: Bool
        /// It overdrives: soft edges don't stay soft.
        var bends: Bool {
            switch kind {
            case .mosquito, .buzzer, .fried, .phone, .tape: return true
            case .megaphone: return part != .street
            default: return false
            }
        }
        /// Seconds it has to hear before and after a piece of a long sound.
        var around: (before: Double, after: Double) {
            switch kind {
            case .echo, .reverb, .wall: return (AudioFX.ringing(item), 0.1)
            case .megaphone: return part == .street ? (AudioFX.ringing(item), 0.1) : (0.4, 0.1)
            case .mosquito, .buzzer, .robot: return (0.7, 0.5)
            case .fried, .phone: return (0.8, 0.1)
            case .orbit: return (1, 0.1)
            case .stutter: return (Stutter.longest, Stutter.longest)
            case .pitch: return (0.4, 0.4)
            case .underwater, .tape, .fan, .brake: return (0.4, 0.1)
            case .pan: return (0.1, 0.1)
            }
        }
    }

    nonisolated private static func steps(_ item: AudioFXItem) -> [Step] {
        guard let kind = item.kind else { return [] }
        let main = Step(item: item, kind: kind, placed: item.placed)
        func more(_ part: Step.Part) -> Step { Step(item: item, kind: kind, part: part, placed: item.placed) }
        switch kind {
        case .megaphone:
            let horn = Step(item: item, kind: kind, placed: false)
            return item.placed ? [horn, more(.street)] : [horn]
        case .tape: return item.b > 0.005 ? [main, more(.hiss)] : [main]
        case .brake: return [more(.brake)]
        default: return [main]
        }
    }

    /// One step, as loud after it as before (the brake only touches the start and the end: the rest stays as it was).
    nonisolated private static func level(_ step: Step, _ s: FXTape, tick: (Double) throws -> Void) throws -> FXTape {
        // very short or silent: nothing to work on
        guard s.body > 0, let before = try s.loudness() else { return s }
        let out = try apply(step, to: s, loudness: before, tick: tick)
        if step.part != .brake { out.turn(same(before, try out.loudness())) }
        return out
    }

    /// The gain that brings a sound back to the loudness it had.
    nonisolated private static func same(_ before: Double, _ after: Double?) -> Double {
        guard let after else { return 1 }
        return pow(10, min(max(before - after, -60), 40) / 20)
    }

    nonisolated private static func apply(_ step: Step, to s: FXTape, loudness: Double, tick: (Double) throws -> Void) throws -> FXTape {
        let rate = s.rate, item = step.item
        if step.part == .brake {
            let place = Brake.Place(item.b)
            var out = s
            if place != .end { out = try out.beginning(10) { Brake.start(&$0, rate: rate, amount: item.a, both: place == .both) } }
            if place != .start { out = try out.ending(10) { Brake.stop(&$0, rate: rate, amount: item.a, both: place == .both) } }
            return out
        }
        let rings = step.placed ? ringing(item) : 0
        let ring = min(max(0, Int(rate * longestTail) - (s.count - s.body)), Int(rate * rings))
        var known: FXKnown?
        if !s.short {
            var k = FXKnown()
            switch step.kind {
            case .mosquito, .buzzer, .robot: (k.middle, k.key) = try s.voice()
            case .stutter: k.spots = Stutter.spots(try s.levels(), count: s.count, rate: rate, amount: item.a, slice: item.b)
            default: break
            }
            known = k
        }
        let around = step.around
        return try s.through(ring: ring, before: around.before, after: around.after, known: known, tick: tick) {
            play(step, on: &$0, rate: rate, loudness: loudness)
        }
    }

    nonisolated private static func play(_ step: Step, on s: inout FXSound, rate: Double, loudness: Double) {
        let a = step.item.a, b = step.item.b
        switch step.kind {
        case .mosquito: Mosquito.apply(&s, rate: rate, amount: a, height: b)
        case .buzzer: Mosquito.buzzer(&s, rate: rate, amount: a, height: b)
        case .fried: Fried.apply(&s, rate: rate, amount: a, bass: b, loudness: loudness)
        case .echo: Echo.apply(&s, rate: rate, amount: a, time: b)
        case .reverb: Room.apply(&s, rate: rate, amount: a, size: b)
        case .pitch: PitchFX.apply(&s, rate: rate, semitones: (a - 0.5) * 24, natural: b)
        case .phone: Phone.apply(&s, rate: rate, amount: a, loudness: loudness)
        case .megaphone:
            if step.part == .street { Megaphone.street(&s, rate: rate, amount: b) }
            else { Megaphone.horn(&s, rate: rate, amount: a, loudness: loudness) }
        case .underwater: Underwater.apply(&s, rate: rate, amount: a)
        case .wall: Wall.apply(&s, rate: rate, amount: a)
        case .robot: RobotFX.apply(&s, rate: rate, amount: a, oneNote: b)
        case .tape:
            if step.part == .hiss { OldTape.hiss(&s, rate: rate, amount: b, loudness: loudness) }
            else { OldTape.apply(&s, rate: rate, amount: a, loudness: loudness) }
        case .orbit: Orbit.apply(&s, rate: rate, amount: a, speed: b)
        case .fan: Fan.apply(&s, rate: rate, amount: a, speed: b)
        case .stutter: Stutter.apply(&s, rate: rate, amount: a, slice: b)
        case .pan: Pan.apply(&s, place: 2 * a - 1)
        case .brake: break
        }
    }

    /// Seconds an effect rings on after the sound ends.
    nonisolated fileprivate static func ringing(_ item: AudioFXItem) -> Double {
        switch item.kind {
        case .echo: return Echo.tail(amount: item.a, time: item.b)
        case .reverb: return Room.tail(size: item.b)
        case .megaphone: return Megaphone.tail(street: item.b)
        case .wall: return Wall.tail
        default: return 0
        }
    }

    // MARK: Edges

    /// The clip's stretch out of the whole sound, with soft edges (see `edge`).
    nonisolated private static func stretch(_ s: FXTape, _ cut: Range<Int>) throws -> FXTape {
        let e = min(Int(s.rate * edge), cut.count)
        let more = min(e, s.count - cut.upperBound)
        let out = try s.copy(cut.lowerBound..<(cut.upperBound + more), body: cut.count)
        guard e > 0 else { return out }
        try fadeIn(out)
        // past the end the source plays on while it fades; at the end of the file there is nothing to play on
        let from = max(0, more == e ? cut.count : out.count - e)
        var end = try out.sound(from..<out.count)
        for i in 0..<end.count {
            let g = 1 - Float(i) / Float(e)
            end.l[i] *= g; end.r[i] *= g
        }
        try out.put(end, at: from)
        return out
    }

    nonisolated private static func fadeIn(_ s: FXTape) throws {
        let e = min(Int(s.rate * edge), s.body, s.count)
        guard e > 0 else { return }
        var x = try s.sound(0..<e)
        for i in 0..<e {
            let g = Float(i) / Float(e)
            x.l[i] *= g; x.r[i] *= g
        }
        try s.put(x, at: 0)
    }

    /// Cuts the tail where it can't be heard any more, with a soft end.
    nonisolated private static func trimTail(_ s: FXTape) throws {
        let rate = s.rate, body = s.body
        guard s.count - body > Int(rate * edge) else { return }
        let quiet = Float(max(try s.peak(0..<body) * 0.0004, 1e-5))          // -68 dB under the loudest sample
        var x = try s.sound(body..<s.count)
        var tail = x.count
        while tail > 0 && abs(x.l[tail - 1]) < quiet && abs(x.r[tail - 1]) < quiet { tail -= 1 }
        s.cut(to: body + tail)
        let fade = min(tail, tail > Int(rate * 0.2) ? Int(rate * 0.1) : tail / 2)
        guard fade > 1 else { return }
        for k in 0..<fade {
            let g = Float(k) / Float(fade)
            x.l[tail - 1 - k] *= g; x.r[tail - 1 - k] *= g
        }
        try s.put(FXSound(l: Array(x.l[0..<tail]), r: Array(x.r[0..<tail]), body: 0), at: body)
    }

    // MARK: Peaks

    /// Keeps every sample under the ceiling: the gain goes down just before a peak and comes back in about 40 ms,
    /// the same on both sides. If that made the whole sound quieter, it is turned up again, a few times at most.
    nonisolated static func limit(_ tape: FXTape) throws -> FXTape {
        guard try tape.peak() > ceiling else { return tape }
        let want = try tape.loudness()
        var s = tape
        for turn in 0..<5 {
            s = try s.through(before: 0.5, after: 0.1) { squash(&$0, rate: tape.rate) }
            guard turn < 4, let want, let now = try s.loudness(), want - now > 0.15 else { return s }
            s.turn(pow(10, min(want - now, 6) / 20))
            if try s.peak() <= ceiling { return s }
        }
        return s
    }

    nonisolated private static func squash(_ s: inout FXSound, rate: Double) {
        let n = s.count, w = max(1, Int(rate * 0.004))
        var g = [Double](repeating: 1, count: n)
        for i in 0..<n {
            let p = Double(max(abs(s.l[i]), abs(s.r[i])))
            if p > ceiling { g[i] = ceiling / p }
        }
        // the lowest gain anyone within `w` samples needs (two running passes), slow to come back
        var low = g
        var last = -1, need = 1.0
        for i in 0..<n {                                 // looking back
            if g[i] <= need || i - last > w {
                if g[i] <= need { need = g[i]; last = i } else {
                    need = 1; last = i
                    for k in max(0, i - w)...i where g[k] <= need { need = g[k]; last = k }
                }
            }
            low[i] = need
        }
        last = n; need = 1
        for i in stride(from: n - 1, through: 0, by: -1) {   // looking ahead
            if g[i] <= need || last - i > w {
                if g[i] <= need { need = g[i]; last = i } else {
                    need = 1; last = i
                    for k in stride(from: min(n - 1, i + w), through: i, by: -1) where g[k] <= need { need = g[k]; last = k }
                }
            }
            low[i] = min(low[i], need)
        }
        let back = 1 - exp(-1 / (rate * 0.04))
        var env = 1.0
        for i in 0..<n {
            env = low[i] < env ? low[i] : env + (low[i] - env) * back
            g[i] = env
        }
        // averaged over the same window: no corners in the gain, and never above what a peak needs
        var sum = 0.0
        for k in 0..<min(n, w) { sum += g[k] }
        for i in 0..<n {
            if i + w < n { sum += g[i + w] }
            if i - w - 1 >= 0 { sum -= g[i - w - 1] }
            let c = min(n - 1, i + w) - max(0, i - w) + 1
            let k = Float(min(sum / Double(c), 1))
            let top = Float(ceiling)
            s.l[i] = min(max(s.l[i] * k, -top), top)
            s.r[i] = min(max(s.r[i] * k, -top), top)
        }
    }
}

extension FXSound {
    var peak: Double {
        var p: Float = 0
        for v in l { p = max(p, abs(v)) }
        for v in r { p = max(p, abs(v)) }
        return Double(p)
    }

    mutating func gain(_ g: Double) {
        guard abs(g - 1) > 1e-6 else { return }
        let k = Float(g)
        for i in l.indices { l[i] *= k }
        for i in r.indices { r[i] *= k }
    }
}

/// Loudness of a sound in LUFS, the way the platforms measure it (BS.1770, `LoudnessMeter`).
enum Loudness {
    /// Of the clip's own part (not the tail). Too short for the real measurement: its loudest moment, or its plain
    /// level. nil when there is nothing to hear.
    nonisolated static func of(_ s: FXSound) -> Double? { of(s.l, s.r, count: s.body) }

    nonisolated static func of(_ l: [Float], _ r: [Float], count: Int? = nil) -> Double? {
        let n = min(count ?? l.count, l.count, r.count)
        guard n > 0 else { return nil }
        var meter = LoudnessMeter(channels: 2)
        let chunk = 4800
        add(l, r, count: n, to: &meter)
        if n >= 4 * chunk { return meter.integrated() }
        if n >= chunk { return meter.momentaryMax() }
        var e = 0.0
        for k in 0..<n { e += Double(l[k]) * Double(l[k]) + Double(r[k]) * Double(r[k]) }
        let lufs = -0.691 + 10 * log10(max(e / Double(n), 1e-12))
        return lufs > -70 ? lufs : nil
    }

    nonisolated static func add(_ l: [Float], _ r: [Float], count n: Int, to meter: inout LoudnessMeter) {
        let chunk = 4800
        var buf = [Float](repeating: 0, count: 2 * chunk)
        var i = 0
        while i < n {
            let m = min(chunk, n - i)
            for k in 0..<m { buf[2 * k] = l[i + k]; buf[2 * k + 1] = r[i + k] }
            buf.withUnsafeBufferPointer { meter.add(UnsafeBufferPointer(rebasing: $0[0..<(2 * m)])) }
            i += m
        }
    }
}
