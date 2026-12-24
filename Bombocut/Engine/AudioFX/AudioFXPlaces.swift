import Foundation

// Effects that put the sound somewhere: echo, rooms, behind a wall, under water, around the head.

enum Echo {
    /// Seconds between the repeats.
    nonisolated static func gap(_ time: Double) -> Double { FXMath.glide(0.07, 0.75, time) }
    nonisolated private static func back(_ amount: Double) -> Double { 0.22 + 0.5 * amount }

    /// Until the repeats are 55 dB down.
    nonisolated static func tail(amount: Double, time: Double) -> Double {
        let hops = (55 / (-20 * log10(back(amount)))).rounded(.up)
        return min(AudioFX.longestTail, (hops + 1) * gap(time))
    }

    /// Repeats that go from side to side, each one darker and quieter.
    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount: Double, time: Double) {
        let d = max(8, Int(gap(time) * rate)), fb = back(amount), wet = 0.25 + 0.6 * amount
        var a = [Double](repeating: 0, count: d), b = a
        var hpA = Biquad.high(170, rate: rate), hpB = hpA
        var lpA = Biquad.low(5200, rate: rate), lpB = lpA
        var p = 0
        for i in 0..<s.count {
            let l = Double(s.l[i]), r = Double(s.r[i])
            let ea = a[p], eb = b[p]
            // the sound goes in on the left, the left answers on the right
            a[p] = hpA.run(lpA.run(0.5 * (l + r) + fb * eb))
            b[p] = hpB.run(lpB.run(fb * ea))
            p = p + 1 == d ? 0 : p + 1
            s.l[i] = Float(l + wet * (0.95 * ea + 0.45 * eb))
            s.r[i] = Float(r + wet * (0.45 * ea + 0.95 * eb))
        }
    }
}

/// Reverb: 0 is a room, 0.5 a hall, 1 a church, and everything between.
enum Room {
    nonisolated static func seconds(_ size: Double) -> Double {
        size < 0.5 ? FXMath.glide(0.55, 1.9, size * 2) : FXMath.glide(1.9, 5.5, size * 2 - 1)
    }

    nonisolated static func tail(size: Double) -> Double { min(AudioFX.longestTail, seconds(size) * 1.1) }

    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount: Double, size: Double) {
        let sim = RoomSim(seconds: seconds(size), scale: FXMath.glide(0.42, 1.75, size),
                          damp: FXMath.glide(6500, 3600, size), delay: 0.004 + 0.032 * size, early: FXMath.mix(0.9, 0.35, size))
        mixIn(sim, to: &s, rate: rate, wet: 0.2 + 1.1 * amount, dry: 1 - 0.55 * amount)
    }

    nonisolated static func mixIn(_ sim: RoomSim, to s: inout FXSound, rate: Double, wet: Double, dry: Double) {
        let w = sim.answer(to: FXMath.mono(s), rate: rate)
        let k = Float(wet), d = Float(dry)
        for i in 0..<s.count {
            s.l[i] = s.l[i] * d + w.l[i] * k
            s.r[i] = s.r[i] * d + w.r[i] * k
        }
    }
}

/// The party next door: only the low end gets through, the wall itself hums along.
enum Wall {
    nonisolated static let tail = 0.6

    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount a: Double) {
        let hi = FXMath.glide(1800, 260, a)
        let leak = Float(0.16 * (1 - a) + 0.006)
        let dry = s
        let bank: [Biquad] = [.high(45, rate: rate), .peak(105, db: 7 * a, q: 0.9, rate: rate), .peak(240, db: 3 * a, q: 1.5, rate: rate),
                              .low(hi, q: 0.541, rate: rate), .low(hi, q: 1.307, rate: rate)]
        FilterBank.apply(bank, to: &s.l)
        FilterBank.apply(bank, to: &s.r)
        for i in 0..<s.count { s.l[i] += dry.l[i] * leak; s.r[i] += dry.r[i] * leak }
        Room.mixIn(RoomSim(seconds: 0.5, scale: 0.4, damp: 900, delay: 0.004, early: 0.7), to: &s, rate: rate, wet: 0.5 * a, dry: 1)
    }
}

/// Head under water: dull and wobbling, with bubbles going by.
enum Underwater {
    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount a: Double) {
        for side in 0..<2 {
            let sound = side == 0 ? s.l : s.r
            var out = [Float](repeating: 0, count: sound.count)
            sound.withUnsafeBufferPointer { (x: UnsafeBufferPointer<Float>) -> Void in
                sink(x, into: &out, from: s.start, side: Double(side), rate: rate, amount: a)
            }
            if side == 0 { s.l = out } else { s.r = out }
        }
    }

    /// A resonant lowpass that moves (state variable filter, twice), and the pitch sways with it.
    /// On its own and in short typed steps: GitHub's older compiler gives up on long sums inside a closure.
    nonisolated private static func sink(_ x: UnsafeBufferPointer<Float>, into out: inout [Float], from start: Int, side: Double,
                                         rate: Double, amount a: Double) {
        let base: Double = FXMath.glide(2600, 430, a)
        let around: Double = 2 * Double.pi
        let k1: Double = 1 / 1.3, k2: Double = 1 / 0.75
        var s1: Double = 0, s2: Double = 0, t1: Double = 0, t2: Double = 0
        var g: Double = 0
        for i in 0..<x.count {
            let t: Double = Double(i + start) / rate
            let slow: Double = sin(around * 0.41 * t + side * 0.6)
            let quick: Double = sin(around * 1.13 * t)
            let sway: Double = 0.6 * slow + 0.4 * quick
            if i % 32 == 0 {
                let open: Double = base * pow(2, 0.55 * a * sway)
                g = tan(Double.pi * min(open, rate * 0.45) / rate)
            }
            let swell: Double = 0.0022 * sin(around * 0.8 * t)
            let shiver: Double = 0.00035 * sin(around * 4.1 * t + side)
            let v: Double = FXMath.read(x, Double(i) + a * rate * (swell + shiver))
            let h: Double = (v - (k1 + g) * s1 - s2) / (1 + g * (g + k1))
            let bp: Double = g * h + s1; s1 = g * h + bp
            let lp: Double = g * bp + s2; s2 = g * bp + lp
            let h2: Double = (lp - (k2 + g) * t1 - t2) / (1 + g * (g + k2))
            let bp2: Double = g * h2 + t1; t1 = g * h2 + bp2
            let lp2: Double = g * bp2 + t2; t2 = g * bp2 + lp2
            out[i] = Float(lp2 + 0.012 * v)
        }
    }

    /// `loudness`: how loud the sound under them is.
    nonisolated static func bubbles(_ s: inout FXSound, rate: Double, amount b: Double, loudness: Double) {
        blow(&s, rate: rate, level: FXMath.gain(loudness + 7) * (0.25 + 0.95 * b), often: 0.35 + 0.6 * b)
    }

    /// Bubbles: short tones that shoot up as the bubble gets smaller, in little groups. The same place in the source
    /// always has the same ones.
    nonisolated private static func blow(_ s: inout FXSound, rate: Double, level: Double, often: Double) {
        let slot = 0.55
        let first = Int(Double(s.start) / rate / slot) - 2, last = Int(Double(s.start + s.body) / rate / slot)
        guard first <= last else { return }
        for k in first...last where FXNoise.at(k, 0xB0BB) < often {
            var at = (Double(k) + 0.8 * FXNoise.at(k, 0x11)) * slot
            let many = 2 + Int(5 * FXNoise.at(k, 0x22))
            let pan = 0.25 + 0.5 * FXNoise.at(k, 0x33)
            for j in 0..<many {
                let u = FXNoise.at(k &* 31 &+ j, 0x44), v = FXNoise.at(k &* 31 &+ j, 0x55)
                let hz = 380 + 620 * u, len = 0.045 + 0.06 * v, up = 1.5 + 1.4 * u
                let from = Int(at * rate) - s.start, n = Int(len * rate)
                var ph = 0.0
                for i in 0..<n {
                    let t = Double(i) / Double(n)
                    ph += 2 * .pi * hz * pow(up, t) / rate
                    let q = from + i
                    guard q >= 0, q < s.body else { continue }
                    let w = min(1, t * 12) * pow(1 - t, 1.5) * level * (0.5 + 0.5 * v)
                    let y = w * (sin(ph) + 0.25 * sin(2 * ph))
                    s.l[q] += Float(y * (1 - pan) * 1.4); s.r[q] += Float(y * pan * 1.4)
                }
                at += 0.05 + 0.07 * v
            }
        }
    }
}

/// 8D: the sound flies in a circle around the head (for headphones). Each ear hears it at its own time, its own level
/// and with the head in the way, and a small room makes it stand outside the head.
enum Orbit {
    /// Seconds for one circle.
    nonisolated static func circle(_ speed: Double) -> Double { FXMath.glide(14, 2.5, speed) }

    nonisolated static func apply(_ s: inout FXSound, rate: Double, amount a: Double, speed: Double) {
        let n = s.count
        let mono = FXMath.mono(s)
        let period = circle(speed)
        var l = [Float](repeating: 0, count: n), r = l
        let head = 0.0875 / 343, beta = 2 / head, c = 2 * rate
        // the ear: how late, how loud, how much of the high end gets round the head
        func ear(_ out: inout [Float], at place: Double, side: Double) {
            var x1 = 0.0, y1 = 0.0
            var late = 0.0, level = 1.0, bright = 1.0, back = 0.0
            var lp = 0.0
            let step = 32
            var from = (late, level, bright, back), to = from
            func aim(_ i: Int) -> (Double, Double, Double, Double) {
                let th = 2 * .pi * Double(i + s.start) / rate / period
                var inc = abs((th - place).truncatingRemainder(dividingBy: 2 * .pi))
                if inc > .pi { inc = 2 * .pi - inc }
                let way = inc < .pi / 2 ? 1 - cos(inc) : 1 + inc - .pi / 2
                let shade = 1.05 + 0.95 * cos(inc / (150.0 / 180) )
                return (a * head * way * rate, 1 + 0.38 * a * cos(inc), FXMath.mix(1, shade, a), a * max(0, -cos(th)))
            }
            to = aim(0)
            mono.withUnsafeBufferPointer { x in
                for i in 0..<n {
                    let f = Double(i % step) / Double(step)
                    if i % step == 0 { from = to; to = aim(i + step) }
                    late = from.0 + (to.0 - from.0) * f
                    level = from.1 + (to.1 - from.1) * f
                    bright = from.2 + (to.2 - from.2) * f
                    back = from.3 + (to.3 - from.3) * f
                    let v = FXMath.read(x, Double(i) - late)
                    let y = ((bright * c + beta) * v + (beta - bright * c) * x1 - (beta - c) * y1) / (c + beta)
                    x1 = v; y1 = y
                    // behind the head it is duller
                    lp += (y - lp) * 0.38
                    out[i] = Float(level * (y + (lp - y) * 0.6 * back))
                }
            }
        }
        ear(&l, at: -.pi / 2, side: -1)
        ear(&r, at: .pi / 2, side: 1)
        // what was only on one side of the original stays a little
        let room = RoomSim(seconds: 0.7, scale: 0.6, damp: 5000, delay: 0.008, early: 0.6).answer(to: mono, rate: rate)
        let wet = Float(0.2 * a), keep = Float(0.25 * (1 - a))
        for i in 0..<n {
            let side = 0.5 * (s.l[i] - s.r[i]) * keep
            l[i] += room.l[i] * wet + side
            r[i] += room.r[i] * wet - side
        }
        s.l = l; s.r = r
    }
}
