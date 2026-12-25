import Foundation

// Effects that play the sound through something: a broken speaker, a phone, a megaphone, an old cassette, a fan,
// and the two that cut it up (stutter, brake).

/// Fried: turned up until it breaks, then brought back down, so it is burnt but not loud. `bass` is how much the low
/// end pushes it.
enum Fried {
    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount a: Double, bass b: Double, loudness: Double) {
        // every sound goes in at the same level: a quiet one fries as much as a loud one
        let into = FXMath.gain(-18 - loudness)
        let push = FXMath.gain(4 + 40 * a), again = FXMath.gain(9 * a)
        let hold = 1 + Int((3.4 * max(0, a - 0.35) / 0.65).rounded())
        let levels = pow(2, FXMath.mix(11, 4.2, a))
        let crush = 0.75 * max(0, (a - 0.25) / 0.75)
        let same = s.same
        func fry(_ x: inout [Float]) {
            var pre = FilterBank([.high(32, rate: rate), .lowShelf(130, db: 3 + 17 * b, rate: rate),
                                  .peak(2700, db: 7 * a, q: 0.8, rate: rate)])
            var post = FilterBank([.high(28, rate: rate), .peak(3600, db: 5 * a, q: 0.9, rate: rate)])
            var end = FilterBank([.high(28, rate: rate), .low(FXMath.glide(16_000, 9000, a), rate: rate)])
            // hiss and room between the words don't get fried up to full volume
            var gate = Follower(up: 0.003, down: 0.09, rate: rate)
            let thr = 0.0045
            var held = 0.0
            for i in x.indices {
                let v = Double(x[i]) * into
                let e = gate.run(v)
                let open = e * e / (e * e + thr * thr)
                let d = pre.run(v) * push
                let soft = tanh(d), hard = min(max(d, -1), 1)
                var y = FXMath.mix(soft, hard, a)
                y = min(max(post.run(y) * again, -1), 1)
                if i % hold == 0 { held = (y * levels).rounded() / levels }
                y = FXMath.mix(y, held, crush)
                x[i] = Float(end.run(y * open))
            }
        }
        fry(&s.l)
        if same { s.r = s.l } else { fry(&s.r) }
    }
}

/// An old phone line: only the middle of the voice, squeezed and grainy.
enum Phone {
    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount a: Double, loudness: Double) {
        let into = FXMath.gain(-18 - loudness)
        let lo = FXMath.glide(90, 430, a), hi = FXMath.glide(9000, 2900, a)
        let drive = FXMath.gain(3 + 11 * a)
        let hold = max(1, Int((rate / FXMath.glide(24_000, 8000, a)).rounded()))
        let mono = FXMath.mono(s)
        var one = FilterBank.band(lo, hi, [.peak(1900, db: 6 * a, q: 1.1, rate: rate)], rate: rate)
        var two = FilterBank.band(lo, hi, rate: rate)
        var env = Follower(up: 0.004, down: 0.12, rate: rate)
        var held = 0.0
        let mu = 255.0, scale = 1 / log(1 + mu)
        var out = [Float](repeating: 0, count: s.count)
        for i in 0..<s.count {
            var v = one.run(Double(mono[i]) * into)
            // the line keeps everything at one level
            let e = env.run(v)
            v *= 1 / (1 + 6 * a * e)
            v = tanh(v * drive)
            // 8 bits the way phones do it (finer for quiet sounds)
            if i % hold == 0 {
                let c = (v < 0 ? -1 : 1) * log(1 + mu * abs(v)) * scale
                let q = (c * 60).rounded() / 60
                held = (q < 0 ? -1 : 1) * (exp(abs(q) / scale) - 1) / mu
            }
            v = FXMath.mix(v, held, a)
            out[i] = Float(two.run(v))
        }
        // both ears hear the same phone; a weak setting leaves the sides as they were
        let k = Float(min(1, a * 2.5))
        for i in 0..<s.count {
            let side = 0.5 * (s.l[i] - s.r[i]) * Float(into) * (1 - k)
            s.l[i] = out[i] + side; s.r[i] = out[i] - side
        }
    }
}

/// A megaphone: a horn that shouts, and the street answering (`street`).
enum Megaphone {
    nonisolated static func tail(street: Double) -> Double { street > 0.005 ? 0.45 + 0.9 * street : 0 }

    nonisolated static func horn(_ s: inout FXSound, rate: Double, amount a: Double, loudness: Double) {
        let into = FXMath.gain(-18 - loudness)
        let lo = FXMath.glide(180, 520, a), hi = FXMath.glide(8000, 3900, a)
        let drive = FXMath.gain(6 + 20 * a)
        let mono = FXMath.mono(s)
        var one = FilterBank.band(lo, hi, [.peak(950, db: 7 * a, q: 2.2, rate: rate), .peak(2100, db: 8 * a, q: 2, rate: rate)], rate: rate)
        var two = FilterBank([.high(lo, rate: rate), .peak(1450, db: 5 * a, q: 1.4, rate: rate), .low(hi, rate: rate)])
        // the horn rings: a very short echo of itself
        let d = max(2, Int(rate * 0.0013))
        var horn = [Double](repeating: 0, count: d)
        var p = 0
        var out = [Float](repeating: 0, count: s.count)
        for i in 0..<s.count {
            var v = one.run(Double(mono[i]) * into) * drive
            v = tanh(1.3 * v + 0.25) - 0.245
            let ring = v + 0.42 * a * horn[p]
            horn[p] = ring
            p = p + 1 == d ? 0 : p + 1
            out[i] = Float(two.run(ring))
        }
        s.l = out; s.r = out
    }

    /// Two house fronts, one on each side, and a bit of open space.
    nonisolated static func street(_ s: inout FXSound, rate: Double, amount b: Double) {
        let taps: [(at: Double, g: Double, pan: Double)] = [(0.095, 0.30, 0.8), (0.170, 0.22, 0.2), (0.290, 0.14, 0.65), (0.410, 0.08, 0.35)]
        var far = FXMath.mono(s)
        FilterBank.apply([.low(1900, rate: rate), .high(400, rate: rate)], to: &far)
        for t in taps {
            let shift = Int(t.at * rate)
            guard shift < s.count else { continue }
            let gl = Float(t.g * b * 1.6 * (1 - t.pan)), gr = Float(t.g * b * 1.6 * t.pan)
            for i in shift..<s.count { s.l[i] += far[i - shift] * gl; s.r[i] += far[i - shift] * gr }
        }
        Room.mixIn(RoomSim(seconds: 0.4 + 0.8 * b, scale: 1.2, damp: 2600, delay: 0.03, early: 0), to: &s, rate: rate, wet: 0.22 * b, dry: 1)
    }
}

/// A cassette that has been in the car for twenty years: the speed drifts, the top end is gone, it hisses and
/// sometimes drops out.
enum OldTape {
    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount a: Double, loudness: Double) {
        let n = s.count
        let into = FXMath.gain(-18 - loudness)
        // how far off the speed gets, as a share of the speed, for each of the movements
        let moves: [(hz: Double, off: Double, ph: Double)] = [(0.43, 0.008, 0.3), (0.91, 0.015, 1.9), (1.67, 0.007, 4.0), (7.9, 0.0045, 0.8), (12.7, 0.002, 2.2)]
        let swing = moves.map { a * $0.off / (2 * .pi * $0.hz) * rate }
        let same = s.same
        var warp = [Double](repeating: 0, count: n)
        for i in 0..<n {
            let t = Double(i + s.start) / rate
            var w = 0.0
            for k in 0..<moves.count { w += swing[k] * sin(2 * .pi * moves[k].hz * t + moves[k].ph) }
            warp[i] = w
        }
        // dropouts: now and then the tape lifts off the head for a moment
        var level = [Float](repeating: 1, count: n)
        let slot = 0.9
        for k in Int(Double(s.start) / rate / slot)...Int(Double(s.start + n) / rate / slot) where FXNoise.at(k, 0xD0) < 0.15 + 0.45 * a {
            let at = Int((Double(k) + 0.75 * FXNoise.at(k, 0xD1)) * slot * rate) - s.start
            let len = Int((0.04 + 0.11 * FXNoise.at(k, 0xD2)) * rate), deep = a * (0.35 + 0.5 * FXNoise.at(k, 0xD3))
            for i in 0..<len where at + i >= 0 && at + i < n {
                level[at + i] *= Float(1 - deep * pow(sin(.pi * Double(i) / Double(len)), 2))
            }
        }
        let drive = FXMath.gain(2 + 10 * a)
        func play(_ x: [Float]) -> [Float] {
            var f = FilterBank([.high(FXMath.glide(30, 95, a), rate: rate), .peak(120, db: 3.5 * a, q: 0.8, rate: rate),
                                .peak(1100, db: 2.5 * a, q: 0.7, rate: rate),
                                .low(FXMath.glide(15_000, 3600, a), rate: rate), .low(FXMath.glide(17_000, 5000, a), rate: rate)])
            var out = [Float](repeating: 0, count: n)
            x.withUnsafeBufferPointer { x in
                for i in 0..<n {
                    let v = FXMath.read(x, min(max(Double(i) + warp[i], 0), Double(n - 1))) * into
                    out[i] = Float(f.run(tanh(v * drive)) * Double(level[i]))
                }
            }
            return out
        }
        s.l = play(s.l)
        s.r = same ? s.l : play(s.r)
    }

    /// The hiss, at the same distance under every sound (`loudness`: how loud the sound is).
    nonisolated static func hiss(_ s: inout FXSound, rate: Double, amount b: Double, loudness: Double) {
        let far = FXMath.gain(loudness - 0.691 + FXMath.mix(-38, -17, b.squareRoot()))
        for side in 0..<2 {
            var noise = FXNoise(side == 0 ? 0x1234_5677 : 0x7F4A_7C15)
            var f = FilterBank([.high(900, rate: rate), .peak(5200, db: 5, q: 0.7, rate: rate), .low(9500, rate: rate)])
            var y = side == 0 ? s.l : s.r
            for i in 0..<min(s.count, s.body) { y[i] += Float(f.run(noise.next()) * far * 0.6) }
            if side == 0 { s.l = y } else { s.r = y }
        }
    }
}

/// Talking into a fan: the blades chop the voice.
enum Fan {
    /// Blades a second.
    nonisolated static func blades(_ speed: Double) -> Double { FXMath.glide(9, 34, speed) }

    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount a: Double, speed: Double) {
        let hz = blades(speed)
        let same = s.same
        s.l = chop(s.l, from: s.start, hz: hz, rate: rate, amount: a)
        s.r = same ? s.l : chop(s.r, from: s.start, hz: hz, rate: rate, amount: a)
    }

    nonisolated private static func chop(_ sound: [Float], from start: Int, hz: Double, rate: Double, amount a: Double) -> [Float] {
        var out = [Float](repeating: 0, count: sound.count)
        sound.withUnsafeBufferPointer { (x: UnsafeBufferPointer<Float>) -> Void in
            chop(x, into: &out, from: start, hz: hz, rate: rate, amount: a)
        }
        return out
    }

    /// The loop on its own, in short typed steps: GitHub's older compiler gave up on it inside the closure.
    nonisolated private static func chop(_ x: UnsafeBufferPointer<Float>, into out: inout [Float], from start: Int, hz: Double,
                                         rate: Double, amount a: Double) {
        let around: Double = 2 * Double.pi
        let slow: Double = around * hz / 4
        let reach: Double = a * rate * 0.00055
        var lp: Double = 0
        for i in 0..<x.count {
            let t: Double = Double(i + start) / rate
            // not every blade is the same
            let turn: Double = hz * t + 0.06 * sin(slow * t)
            let u: Double = 0.5 + 0.5 * cos(around * turn)
            // open between the blades, quickly shut by one
            let shut: Double = u * u * (3 - 2 * u)
            let move: Double = reach * sin(around * turn)
            let v: Double = FXMath.read(x, Double(i) + move)
            // behind a blade the high end is gone too
            lp += (v - lp) * 0.16
            let k: Double = a * shut
            let dull: Double = v + (lp - v) * k
            out[i] = Float(dull * (1 - 0.88 * k))
        }
    }
}

/// St-st-stutter: the start of a word repeats, then the rest runs a little faster until it has caught up, so no word
/// is lost and everything after stays in sync.
enum Stutter {
    nonisolated private static let faster = 1.45
    /// Seconds from the start of a word to where the sound is itself again, at most.
    nonisolated static let longest = 2.4

    /// How long the repeated piece is, how many times it comes again, how long it takes to catch up (samples).
    nonisolated private static func shape(rate: Double, amount a: Double, slice b: Double) -> (piece: Int, times: Int, chase: Int) {
        let piece = Int(FXMath.mix(0.06, 0.15, b) * rate), times = 2 + Int((2.4 * a).rounded())
        return (piece, times, Int(Double(piece * times) * faster / (faster - 1)))
    }

    /// The words that stutter, out of how loud the sound is moment by moment (`levels`).
    nonisolated static func spots(_ levels: [Double], count n: Int, rate: Double, amount a: Double, slice b: Double) -> [Int] {
        let (piece, _, chase) = shape(rate: rate, amount: a, slice: b)
        let pause = FXMath.mix(1.8, 0.35, a)
        var out: [Int] = []
        var free = 0
        for o in onsets(levels, hop: Int(rate * 0.01)) where o >= free && o + piece + chase < n {
            out.append(o)
            free = o + piece + chase + Int(pause * rate)
        }
        return out
    }

    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount a: Double, slice b: Double) {
        let n = s.count
        let (piece, times, chase) = shape(rate: rate, amount: a, slice: b)
        let extra = piece * times
        let spots = (s.known?.spots ?? spots(levels(FXMath.mono(s), rate: rate), count: n, rate: rate, amount: a, slice: b))
            .filter { $0 >= 0 && $0 + piece + chase < n }
        guard !spots.isEmpty else { return }
        let xf = max(4, Int(rate * 0.004))
        let src = s
        var l = src.l, r = src.r
        src.l.withUnsafeBufferPointer { sl in
            src.r.withUnsafeBufferPointer { sr in
                /// Lays a piece down at `at`, blended over what is there for its first few milliseconds.
                func lay(_ pl: (Int) -> Float, _ pr: (Int) -> Float, at: Int, count: Int) {
                    for i in 0..<count where at + i >= 0 && at + i < n {
                        let g = i < xf ? Float(i) / Float(xf) : 1
                        l[at + i] = l[at + i] * (1 - g) + pl(i) * g
                        r[at + i] = r[at + i] * (1 - g) + pr(i) * g
                    }
                }
                @inline(__always) func at(_ x: UnsafeBufferPointer<Float>, _ i: Int) -> Float { i >= 0 && i < n ? x[i] : 0 }
                for o in spots {
                    // up to `o` + one piece it is the sound itself; the repeats and the rest go over what follows
                    for k in 1...times {
                        lay({ at(sl, o + $0) }, { at(sr, o + $0) }, at: o + k * piece, count: piece + xf)
                    }
                    let from = o + piece, out = chase - extra
                    let quick = Stretch.run(sl, sr, from: from, length: chase + Int(Double(xf) * faster), out: out + xf, rate: rate)
                    lay({ quick.l[$0] }, { quick.r[$0] }, at: o + piece + extra, count: out + xf)
                    // back to the sound itself
                    let back = o + piece + chase
                    lay({ at(sl, back + $0) }, { at(sr, back + $0) }, at: back, count: min(xf * 2, n - back))
                }
            }
        }
        s.l = l; s.r = r
    }

    /// How loud every hundredth of a second is.
    nonisolated static func levels(_ x: [Float], rate: Double) -> [Double] {
        let hop = Int(rate * 0.01)
        guard hop > 0 else { return [] }
        return (0..<(x.count / hop)).map { f in
            var v = 0.0
            for i in (f * hop)..<((f + 1) * hop) { v += Double(x[i]) * Double(x[i]) }
            return (v / Double(hop)).squareRoot()
        }
    }

    /// Where words start: the level jumps up after a quieter moment.
    nonisolated static func onsets(_ e: [Double], hop: Int) -> [Int] {
        guard e.count >= 12 else { return [] }
        let loud = e.sorted()[Int(Double(e.count - 1) * 0.95)]
        guard loud > 1e-5 else { return [] }
        var out: [Int] = []
        var f = 6
        while f < e.count - 4 {
            let before = e[(f - 6)..<f].reduce(0, +) / 6
            let after = max(e[f + 1], e[f + 2], e[f + 3])
            if e[f] > 0.06 * loud, e[f] > before * 2, after > 0.4 * loud, before < 0.25 * loud {
                out.append(max(0, f * hop - hop / 2))
                f += 12
            } else { f += 1 }
        }
        return out
    }
}

/// The power goes out: at the end of the clip the sound slows down to a stop, like a record with a finger on it. Or it
/// comes back on: the clip starts from a stop and gets up to speed, the same thing the other way round. Or both.
enum Brake {
    /// Where it happens, as the second number of the effect says it. 0 is what the first 1.6 build saved.
    enum Place: Double, CaseIterable {
        case start = 0.5, end = 0, both = 1

        init(_ v: Double) { self = v < 0.25 ? .end : v < 0.75 ? .start : .both }

        /// In the order the panel shows them.
        static let allCases: [Place] = [.start, .end, .both]
    }

    nonisolated static func seconds(_ amount: Double) -> Double { FXMath.glide(0.25, 2.6, amount) }

    /// Samples it takes: never the whole clip, and half of that when it is at both ends.
    nonisolated private static func length(_ s: FXSound, rate: Double, amount: Double, both: Bool) -> Double {
        min(seconds(amount) * rate, Double(s.body) * (both ? 0.45 : 0.9))
    }

    /// The way the record has gone after the share `u` of the time: the speed goes from 1 down to 0, faster towards the end.
    nonisolated private static func way(_ u: Double) -> Double { u - pow(u, 2.6) / 2.6 }
    /// Silent where it stands.
    nonisolated private static func level(_ u: Double) -> Double { u < 0.8 ? 1 : max(0, (1 - u) / 0.2) }

    nonisolated static func stop(_ s: inout FXSound, rate: Double, amount: Double, both: Bool) {
        let d = length(s, rate: rate, amount: amount, both: both)
        let from = Double(s.body) - d
        guard d > 32 else { return }
        turn(&s, Int(from.rounded(.up))..<s.count) { i in
            let u = min((i - from) / d, 1)
            return (from + d * way(u), level(u))
        }
    }

    nonisolated static func start(_ s: inout FXSound, rate: Double, amount: Double, both: Bool) {
        let d = length(s, rate: rate, amount: amount, both: both)
        guard d > 32 else { return }
        turn(&s, 0..<min(Int(d), s.count)) { i in
            let u = 1 - i / d
            return (d - d * way(u), level(u))
        }
    }

    /// Plays the samples of `range` from another place of the sound, at a level.
    nonisolated private static func turn(_ s: inout FXSound, _ range: Range<Int>, _ place: (Double) -> (at: Double, level: Double)) {
        let src = s
        src.l.withUnsafeBufferPointer { l in
            src.r.withUnsafeBufferPointer { r in
                for i in range {
                    let p = place(Double(i))
                    s.l[i] = Float(FXMath.read(l, p.at) * p.level)
                    s.r[i] = Float(FXMath.read(r, p.at) * p.level)
                }
            }
        }
    }
}
