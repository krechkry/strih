import Foundation

// Audio FX (AUD-00, 1.6): effects on the sound of a clip or a sound item, one after another. Plain math on arrays of
// samples (Foundation only), so the Mac app takes the files as they are and Android can port them line by line.
//
// Every effect has one main slider (`amount`, 0 to 1) and at most one more (`second`). The loudness (LUFS) stays what
// it was before the effect, the peaks stay under -1 dBFS, and the clip never gets longer: what rings on after its end
// (echo, reverb) comes back as `tail`, to be played over whatever follows.

/// The effects. Names in files: never rename a case, only add.
enum AudioFXKind: String, Codable, CaseIterable, Hashable, Sendable {
    // three candidates for the mosquito voice; one stays once Krystof picks it
    case mosquito, mosquitoFlutter, mosquitoSynth
    case fried
    case echo, reverb, pitch
    case phone, megaphone, underwater, wall, robot, tape, orbit
    case fan, stutter, brake

    /// Where a new one starts: strong enough to hear at once what it is.
    var defaults: (amount: Double, second: Double) {
        switch self {
        case .mosquito, .mosquitoFlutter, .mosquitoSynth: return (0.8, 0.5)
        case .fried: return (0.7, 0.5)
        case .echo: return (0.5, 0.4)
        case .reverb: return (0.5, 0.5)
        case .pitch: return (0.75, 0)
        case .phone: return (0.8, 0)
        case .megaphone: return (0.7, 0.4)
        case .underwater: return (0.7, 0.4)
        case .wall: return (0.75, 0)
        case .robot: return (0.8, 0)
        case .tape: return (0.7, 0.4)
        case .orbit: return (1, 0.4)
        case .fan: return (0.8, 0.4)
        case .stutter: return (0.5, 0.4)
        case .brake: return (0.5, 0)
        }
    }

}

/// One effect as set on a clip or a sound.
struct AudioFXItem: Codable, Hashable, Sendable {
    var extra = Extra()
    var kind: AudioFXKind
    /// The main slider, 0 to 1 (0: no effect; Pitch: 0.5 is the voice as it is, 0 an octave down, 1 an octave up).
    var amount: Double
    /// The other slider, 0 to 1 (what it does depends on the effect).
    var second: Double

    init(_ kind: AudioFXKind, amount: Double? = nil, second: Double? = nil) {
        self.kind = kind
        self.amount = amount ?? kind.defaults.amount
        self.second = second ?? kind.defaults.second
    }

    var a: Double { min(max(amount.isFinite ? amount : 0, 0), 1) }
    var b: Double { min(max(second.isFinite ? second : 0, 0), 1) }

    /// It changes nothing at this setting.
    var idle: Bool { kind == .pitch ? abs(a - 0.5) < 0.005 : a < 0.005 }

    /// It rings on after the clip, or it depends on where the clip starts and ends: made from the clip's own stretch
    /// only (a word that was cut out must not echo into it). The others are made from the whole file, so trimming
    /// needs no new sound.
    var placed: Bool {
        switch kind {
        case .echo, .reverb, .wall, .brake: return true
        case .megaphone: return b > 0.005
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

    var count: Int { l.count }
    var same: Bool { l == r }

    /// Makes room for `n` more samples of silence at the end.
    mutating func ring(_ n: Int) {
        guard n > 0 else { return }
        l.append(contentsOf: repeatElement(0, count: n))
        r.append(contentsOf: repeatElement(0, count: n))
    }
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
    ///
    /// How much louder or quieter an effect has to be made is always measured on the whole source, so the pieces of
    /// a clip that was cut up all have the same level, and a clip split in two has no seam.
    nonisolated static func render(_ l: [Float], _ r: [Float], rate: Double, chain: [AudioFXItem],
                                   range: Range<Int>? = nil) -> FXSound {
        let n = min(l.count, r.count)
        let cut = (range ?? 0..<n).clamped(to: 0..<n)
        let items = chain.filter { !$0.idle }
        guard !cut.isEmpty, !items.isEmpty else {
            return FXSound(l: Array(l[cut]), r: Array(r[cut]), body: cut.count, start: cut.lowerBound)
        }
        // the whole source on its way through the effects, and from the first effect that rings on also the clip's piece
        var whole = FXSound(l: l.count == n ? l : Array(l[0..<n]), r: r.count == n ? r : Array(r[0..<n]), body: n)
        // a file that starts in the middle of a sound: the effects shouldn't hear a knock
        fadeIn(&whole, rate: rate)
        var piece: FXSound?
        var bent = false
        let steps = items.flatMap(Self.steps)
        for (i, step) in steps.enumerated() {
            if step.placed && piece == nil { piece = stretch(whole, cut, rate: rate) }
            guard var p = piece else {
                level(step, &whole, rate: rate)
                continue
            }
            // all of the source is the clip: nothing else to measure
            if cut.count == n || step.part == .brake {
                level(step, &p, rate: rate)
            } else if let before = Loudness.of(whole) {
                apply(step, to: &whole, rate: rate, loudness: before)
                let k = same(before, Loudness.of(whole))
                apply(step, to: &p, rate: rate, loudness: before)
                p.gain(k)
                // the last step: the whole one was only needed to measure
                if i < steps.count - 1 { whole.gain(k) }
            }
            bent = bent || step.bends
            piece = p
        }
        var s = piece ?? stretch(whole, cut, rate: rate)
        // an effect that overdrives makes a jump out of the soft edge: the start gets it again
        if bent { fadeIn(&s, rate: rate) }
        limit(&s, rate: rate)
        trimTail(&s, rate: rate)
        return s
    }

    /// Seconds the chain may ring on after the clip (for the picture of it on the timeline, before it is made).
    nonisolated static func tail(_ chain: [AudioFXItem]) -> Double {
        min(longestTail, chain.filter { !$0.idle }.reduce(0) { $0 + ringing($1) })
    }

    // MARK: One effect

    /// An effect is one step, the megaphone two: the horn, then the street that answers.
    private struct Step {
        enum Part { case effect, street, brake }
        var item: AudioFXItem
        var part = Part.effect
        var placed: Bool
        /// It overdrives: soft edges don't stay soft.
        var bends: Bool {
            switch item.kind {
            case .mosquito, .mosquitoFlutter, .mosquitoSynth, .fried, .phone, .tape: return true
            case .megaphone: return part != .street
            default: return false
            }
        }
    }

    nonisolated private static func steps(_ item: AudioFXItem) -> [Step] {
        switch item.kind {
        case .megaphone:
            let horn = Step(item: item, placed: false)
            return item.placed ? [horn, Step(item: item, part: .street, placed: true)] : [horn]
        case .brake: return [Step(item: item, part: .brake, placed: true)]
        default: return [Step(item: item, placed: item.placed)]
        }
    }

    /// One step, as loud after it as before (the brake only touches the end: the rest stays as it was).
    nonisolated private static func level(_ step: Step, _ s: inout FXSound, rate: Double) {
        // very short or silent: nothing to work on
        guard s.body > 0, let before = Loudness.of(s) else { return }
        apply(step, to: &s, rate: rate, loudness: before)
        if step.part != .brake { s.gain(same(before, Loudness.of(s))) }
    }

    /// The gain that brings a sound back to the loudness it had.
    nonisolated private static func same(_ before: Double, _ after: Double?) -> Double {
        guard let after else { return 1 }
        return pow(10, min(max(before - after, -60), 40) / 20)
    }

    nonisolated private static func apply(_ step: Step, to s: inout FXSound, rate: Double, loudness: Double) {
        let item = step.item, a = item.a, b = item.b
        let rings = step.placed ? ringing(item) : 0
        s.ring(min(max(0, Int(rate * longestTail) - (s.count - s.body)), Int(rate * rings)))
        switch item.kind {
        case .mosquito: Mosquito.hardTuned(&s, rate: rate, amount: a, height: b)
        case .mosquitoFlutter: Mosquito.flutter(&s, rate: rate, amount: a, height: b)
        case .mosquitoSynth: Mosquito.synth(&s, rate: rate, amount: a, height: b)
        case .fried: Fried.apply(&s, rate: rate, amount: a, bass: b, loudness: loudness)
        case .echo: Echo.apply(&s, rate: rate, amount: a, time: b)
        case .reverb: Room.apply(&s, rate: rate, amount: a, size: b)
        case .pitch: PitchFX.apply(&s, rate: rate, semitones: (a - 0.5) * 24, natural: b)
        case .phone: Phone.apply(&s, rate: rate, amount: a, loudness: loudness)
        case .megaphone:
            if step.part == .street { Megaphone.street(&s, rate: rate, amount: b) }
            else { Megaphone.horn(&s, rate: rate, amount: a, loudness: loudness) }
        case .underwater: Underwater.apply(&s, rate: rate, amount: a, bubbles: b, loudness: loudness)
        case .wall: Wall.apply(&s, rate: rate, amount: a)
        case .robot: RobotFX.apply(&s, rate: rate, amount: a, oneNote: b)
        case .tape: OldTape.apply(&s, rate: rate, amount: a, hiss: b, loudness: loudness)
        case .orbit: Orbit.apply(&s, rate: rate, amount: a, speed: b)
        case .fan: Fan.apply(&s, rate: rate, amount: a, speed: b)
        case .stutter: Stutter.apply(&s, rate: rate, amount: a, slice: b)
        case .brake: Brake.apply(&s, rate: rate, amount: a)
        }
    }

    /// Seconds an effect rings on after the sound ends.
    nonisolated private static func ringing(_ item: AudioFXItem) -> Double {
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
    nonisolated private static func stretch(_ s: FXSound, _ cut: Range<Int>, rate: Double) -> FXSound {
        let e = min(Int(rate * edge), cut.count)
        let more = min(e, s.count - cut.upperBound)
        var out = FXSound(l: Array(s.l[cut.lowerBound..<(cut.upperBound + more)]),
                          r: Array(s.r[cut.lowerBound..<(cut.upperBound + more)]),
                          body: cut.count, start: s.start + cut.lowerBound)
        guard e > 0 else { return out }
        fadeIn(&out, rate: rate)
        // past the end the source plays on while it fades; at the end of the file there is nothing to play on
        let from = more == e ? cut.count : out.count - e
        for i in max(0, from)..<out.count {
            let g = 1 - Float(i - from) / Float(e)
            out.l[i] *= g; out.r[i] *= g
        }
        return out
    }

    nonisolated private static func fadeIn(_ s: inout FXSound, rate: Double) {
        let e = min(Int(rate * edge), s.body)
        for i in 0..<e {
            let g = Float(i) / Float(e)
            s.l[i] *= g; s.r[i] *= g
        }
    }

    /// Cuts the tail where it can't be heard any more, with a soft end.
    nonisolated private static func trimTail(_ s: inout FXSound, rate: Double) {
        guard s.count - s.body > Int(rate * edge) else { return }
        var peak: Float = 0
        for i in 0..<s.body { peak = max(peak, abs(s.l[i]), abs(s.r[i])) }
        let quiet = max(peak * 0.0004, 1e-5)          // -68 dB under the loudest sample
        var end = s.count
        while end > s.body && abs(s.l[end - 1]) < quiet && abs(s.r[end - 1]) < quiet { end -= 1 }
        s.l.removeLast(s.count - end)
        s.r.removeLast(s.r.count - end)
        let tail = end - s.body
        let fade = min(tail, tail > Int(rate * 0.2) ? Int(rate * 0.1) : tail / 2)
        guard fade > 1 else { return }
        for k in 0..<fade {
            let g = Float(k) / Float(fade)
            s.l[end - 1 - k] *= g; s.r[end - 1 - k] *= g
        }
    }

    // MARK: Peaks

    /// Keeps every sample under the ceiling: the gain goes down just before a peak and comes back in about 40 ms,
    /// the same on both sides. If that made the whole sound quieter, it is turned up again, a few times at most.
    nonisolated static func limit(_ s: inout FXSound, rate: Double) {
        guard s.peak > ceiling else { return }
        let want = Loudness.of(s)
        for turn in 0..<5 {
            squash(&s, rate: rate)
            guard turn < 4, let want, let now = Loudness.of(s), want - now > 0.15 else { return }
            s.gain(pow(10, min(want - now, 6) / 20))
            if s.peak <= ceiling { return }
        }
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
        var buf = [Float](repeating: 0, count: 2 * chunk)
        var i = 0
        while i < n {
            let m = min(chunk, n - i)
            for k in 0..<m { buf[2 * k] = l[i + k]; buf[2 * k + 1] = r[i + k] }
            buf.withUnsafeBufferPointer { meter.add(UnsafeBufferPointer(rebasing: $0[0..<(2 * m)])) }
            i += m
        }
        if n >= 4 * chunk { return meter.integrated() }
        if n >= chunk { return meter.momentaryMax() }
        var e = 0.0
        for k in 0..<n { e += Double(l[k]) * Double(l[k]) + Double(r[k]) * Double(r[k]) }
        let lufs = -0.691 + 10 * log10(max(e / Double(n), 1e-12))
        return lufs > -70 ? lufs : nil
    }
}
