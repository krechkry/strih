import Foundation

// Changing the pitch and the length of a sound without the other one moving. Two ways: `VoiceShift` works on one voice
// period by period (pitch and color of the voice apart, any pitch at any moment), `Stretch` works on anything
// (music, several people, noise).

/// One voice, period by period (TD-PSOLA): the pitch and the size of the throat (the formants) set on their own.
enum VoiceShift {
    /// `ratio`: how many times higher each frame of the pitch track goes. `throat`: over 1 a smaller head (thin,
    /// nasal), under 1 a bigger one. Where there is no pitch (consonants, breath) only the throat changes.
    nonisolated static func run(_ s: FXSound, mono: [Float], rate: Double, track: Autotune.PitchTrack, ratio: [Double],
                                throat: Double) -> (l: [Float], r: [Float]) {
        let n = s.count
        guard n > 0, !track.f0.isEmpty, ratio.count == track.f0.count else { return (s.l, s.r) }
        let last = track.f0.count - 1
        @inline(__always) func frame(_ t: Double) -> Int { min(last, max(0, Int((t / Double(track.hop)).rounded()))) }
        let marks = Self.marks(mono, rate: rate, track: track)
        let plain = rate * 0.005
        var seed = FXNoise(0x51ED_270B)

        struct Grain { var from: Double; var at: Double; var half: Double }
        var plan: [Grain] = []
        plan.reserveCapacity(n / 100)
        var t = 0.0
        var k = 0
        while t < Double(n) {
            let fr = frame(t)
            while k + 1 < marks.count && abs(marks[k + 1].at - t) <= abs(marks[k].at - t) { k += 1 }
            if track.f0[fr] > 0, k < marks.count, abs(marks[k].at - t) <= marks[k].period {
                plan.append(Grain(from: marks[k].at, at: t, half: marks[k].period))
                t += marks[k].period / min(max(ratio[fr], 0.25), 8)
            } else {
                // not on a steady beat, or the hiss of an "s" gets a tone of its own
                let hop = plain * (1 + 0.3 * seed.next())
                plan.append(Grain(from: t, at: t, half: plain * throat))
                t += hop
            }
        }

        func lay(_ x: [Float]) -> [Float] {
            var out = [Float](repeating: 0, count: n), sum = out
            x.withUnsafeBufferPointer { x in
                out.withUnsafeMutableBufferPointer { out in
                    sum.withUnsafeMutableBufferPointer { sum in
                        for g in plan {
                            let half = g.half / throat
                            let a = max(0, Int((g.at - half).rounded(.up))), b = min(n - 1, Int(g.at + half))
                            guard a <= b else { continue }
                            // the window's cosine, turned step by step
                            let w = Double.pi / half
                            var c = cos((Double(a) - g.at) * w), sn = sin((Double(a) - g.at) * w)
                            let cw = cos(w), sw = sin(w)
                            for i in a...b {
                                let g0 = 0.5 + 0.5 * c
                                out[i] += Float(g0 * FXMath.read(x, g.from + (Double(i) - g.at) * throat))
                                sum[i] += Float(g0)
                                let c1 = c * cw - sn * sw
                                sn = sn * cw + c * sw
                                c = c1
                            }
                        }
                        for i in 0..<n where sum[i] > 1 { out[i] /= sum[i] }
                    }
                }
            }
            return out
        }
        let l = lay(s.l)
        return (l, s.same ? l : lay(s.r))
    }

    /// The top of each period of the voice.
    nonisolated private static func marks(_ x: [Float], rate: Double, track: Autotune.PitchTrack) -> [(at: Double, period: Double)] {
        let n = x.count
        let last = track.f0.count - 1
        func period(_ i: Int) -> Int? {
            let f = track.f0[min(last, max(0, Int((Double(i) / Double(track.hop)).rounded())))]
            return f > 0 ? max(16, Int((rate / f).rounded())) : nil
        }
        // the peak on a smoothed sound (a running sum over a short window)
        let h = max(1, Int(rate / 3000))
        func top(_ a: Int, _ b: Int) -> Int {
            let from = max(0, a), to = min(n, b)
            guard from < to else { return min(from, n) }
            var sum: Float = 0
            for k in max(0, from - h)..<min(n, from + h + 1) { sum += x[k] }
            var best = from, v = sum
            var i = from + 1
            while i < to {
                if i + h < n { sum += x[i + h] }
                if i - h - 1 >= 0 { sum -= x[i - h - 1] }
                if sum > v { v = sum; best = i }
                i += 1
            }
            return best
        }
        var out: [(at: Double, period: Double)] = []
        var pos = 0, before = -1
        while pos < n {
            guard let t = period(pos) else { before = -1; pos += max(16, Int(rate * 0.005)); continue }
            let m = before >= 0 ? max(before + t / 2, top(before + t - t / 4, before + t + t / 4 + 1)) : top(pos, pos + t)
            guard m < n else { break }
            out.append((Double(m), Double(t)))
            before = m
            pos = max(m + 1, m + t / 2)
        }
        return out
    }

    /// The pitch track without holes: a creaking or very deep end of a word has no clear pitch, but it is still the
    /// voice. It keeps the last pitch before it (or the next one); real hiss ("s", "f", breath) stays without one.
    nonisolated static func filled(_ track: Autotune.PitchTrack, mono x: [Float], rate: Double) -> Autotune.PitchTrack {
        let n = track.f0.count, hop = track.hop
        guard n > 2, hop > 0 else { return track }
        var low = [Double](repeating: 0, count: n), all = low
        var a = Biquad.low(900, rate: rate)
        for i in x.indices {
            let v = Double(x[i]), w = a.run(v)
            let f = min(n - 1, (i + hop / 2) / hop)
            low[f] += w * w; all[f] += v * v
        }
        func around(_ e: [Double], _ i: Int) -> Double { e[max(0, i - 2)...min(n - 1, i + 2)].reduce(0, +) }
        let top = all.max() ?? 0
        let voiced = (0..<n).map { i in
            track.f0[i] > 0 || (around(all, i) > top * 5 * 0.0016 && around(low, i) > 0.25 * around(all, i))
        }
        var f0 = track.f0
        var last = 0.0
        for i in 0..<n { if f0[i] > 0 { last = f0[i] } else if voiced[i] { f0[i] = last } }
        for i in stride(from: n - 1, through: 0, by: -1) { if f0[i] > 0 { last = f0[i] } else if voiced[i] { f0[i] = last } }
        return Autotune.PitchTrack(hop: hop, f0: f0)
    }

    /// The middle pitch of a voice (Hz), nil when it has none.
    nonisolated static func middle(_ track: Autotune.PitchTrack) -> Double? {
        let p = track.f0.filter { $0 > 0 }.sorted()
        return p.count >= 6 ? p[p.count / 2] : nil
    }
}

/// Longer or shorter without changing the pitch, for any sound: pieces of it laid over each other, each one moved by
/// a few milliseconds to where it fits the one before (WSOLA). Both sides move together.
enum Stretch {
    /// `out` samples made from `length` samples of the source starting at `from`.
    nonisolated static func run(_ l: UnsafeBufferPointer<Float>, _ r: UnsafeBufferPointer<Float>, from: Int, length: Int,
                                out: Int, rate: Double) -> (l: [Float], r: [Float]) {
        var ol = [Float](repeating: 0, count: max(out, 0)), or = ol
        guard out > 0, length > 0 else { return (ol, or) }
        let n = l.count
        let hop = max(8, Int(rate * 0.014)), win = 2 * hop
        let seek = Int(rate * 0.008)
        let win0: [Float] = (0..<win).map { Float(0.5 - 0.5 * cos(2 * .pi * (Double($0) + 0.5) / Double(win))) }
        let speed = Double(length) / Double(out)
        @inline(__always) func m(_ i: Int) -> Float { i >= 0 && i < n ? l[i] + r[i] : 0 }
        // the source at a quarter of the detail, for the first look
        let q = 4
        let lo = from - win - seek - q, hi = from + length + 2 * win + seek + q
        let coarse: [Float] = stride(from: lo, to: hi, by: q).map { i in m(i) + m(i + 1) + m(i + 2) + m(i + 3) }
        @inline(__always) func c(_ i: Int) -> Float { i >= 0 && i < coarse.count ? coarse[i] : 0 }

        var before = from - hop                // where the piece before was taken
        var at = -hop
        var first = true
        while at < out {
            let want = from + Int((Double(at) * speed).rounded())
            var take = want
            if !first {
                // the piece before would have gone on here
                let on = before + hop
                var best = -Float.infinity
                let onQ = (on - lo) / q, len = hop / q
                var lag = -seek
                while lag <= seek {
                    let wq = (want + lag - lo) / q
                    var dot: Float = 0, e: Float = 1e-9
                    for k in 0..<len {
                        let v = c(wq + k)
                        dot += v * c(onQ + k); e += v * v
                    }
                    let score = dot / e.squareRoot()
                    if score > best { best = score; take = want + lag }
                    lag += q
                }
                best = -Float.infinity
                let near = take
                for t in (near - q)...(near + q) {
                    var dot: Float = 0, e: Float = 1e-9
                    var k = 0
                    while k < hop {
                        let v = m(t + k)
                        dot += v * m(on + k); e += v * v
                        k += 2
                    }
                    let score = dot / e.squareRoot()
                    if score > best { best = score; take = t }
                }
            }
            for k in max(0, -at)..<max(max(0, -at), min(win, out - at)) {
                let i = take + k
                guard i >= 0, i < n else { continue }
                ol[at + k] += l[i] * win0[k]
                or[at + k] += r[i] * win0[k]
            }
            before = take
            first = false
            at += hop
        }
        return (ol, or)
    }

    /// The same sound at another speed (and pitch), `out` samples from `from` on, read `speed` samples a step. A short
    /// windowed sinc: what would fold back from above half the rate is taken out first.
    nonisolated static func resample(_ x: [Float], speed: Double, out: Int) -> [Float] {
        let reach = 12, steps = 256
        let cut = min(1, 1 / speed) * 0.95
        let half = Double(reach) / cut
        // the curve between two whole samples, read from a table
        let size = Int(half * Double(steps)) + 2
        let table: [Float] = (0...size).map { i in
            let t = Double(i) / Double(steps)
            guard t < half else { return 0 }
            let s = t < 1e-9 ? 1 : sin(.pi * t * cut) / (.pi * t * cut)
            let w = 0.42 + 0.5 * cos(.pi * t / half) + 0.08 * cos(2 * .pi * t / half)
            return Float(cut * s * w)
        }
        var y = [Float](repeating: 0, count: out)
        x.withUnsafeBufferPointer { x in
            table.withUnsafeBufferPointer { table in
                for i in 0..<out {
                    let at = Double(i) * speed
                    let a = max(0, Int((at - half).rounded(.up))), b = min(x.count - 1, Int(at + half))
                    guard a <= b else { continue }
                    var s: Float = 0
                    for k in a...b {
                        let d = abs(Double(k) - at) * Double(steps)
                        let j = Int(d), f = Float(d - Double(j))
                        s += x[k] * (table[j] + (table[j + 1] - table[j]) * f)
                    }
                    y[i] = s
                }
            }
        }
        return y
    }
}

/// Gives a sound back the color another one had (the smooth shape of its spectrum, moment by moment).
enum VoiceColor {
    /// `s` with the color of `like` (same length, same moments), `amount` 0 to 1.
    nonisolated static func restore(_ s: inout FXSound, like o: FXSound, rate: Double, amount: Double) {
        let n = s.count, size = 1024, hop = 256, half = size / 2
        guard n > 0, o.count == n, amount > 0.005 else { return }
        let ft = FXFourier(size)
        let win: [Double] = (0..<size).map { 0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(size)) }
        // how wide the smoothing is: over the voice's own overtones, under its formants
        let bins = Int(260 / (rate / Double(size))) + 1
        var outL = [Float](repeating: 0, count: n), outR = outL
        var re = [Double](repeating: 0, count: size), im = re, ore = re, oim = re
        var ea = [Double](repeating: 0, count: half + 1), eb = ea, pre = [Double](repeating: 0, count: half + 2)
        func smooth(_ p: inout [Double]) {
            for k in 0...half { pre[k + 1] = pre[k] + p[k] }
            for k in 0...half {
                let a = max(0, k - bins), b = min(half, k + bins)
                p[k] = (pre[b + 1] - pre[a]) / Double(b - a + 1)
            }
        }
        var at = -size + hop
        while at < n {
            for j in 0..<size {
                let i = at + j
                let on = i >= 0 && i < n
                re[j] = on ? Double(s.l[i]) * win[j] : 0
                im[j] = on ? Double(s.r[i]) * win[j] : 0
                ore[j] = on ? Double(o.l[i]) * win[j] : 0
                oim[j] = on ? Double(o.r[i]) * win[j] : 0
            }
            ft.run(&re, &im)
            ft.run(&ore, &oim)
            for k in 0...half {
                let m = (size - k) & (size - 1)
                ea[k] = re[k] * re[k] + im[k] * im[k] + re[m] * re[m] + im[m] * im[m]
                eb[k] = ore[k] * ore[k] + oim[k] * oim[k] + ore[m] * ore[m] + oim[m] * oim[m]
            }
            smooth(&ea); smooth(&eb)
            var top = 0.0
            for k in 0...half { top = max(top, ea[k]) }
            let floor = top * 1e-6 + 1e-12
            for k in 0...half {
                let g = min(max(pow((eb[k] + floor) / (ea[k] + floor), 0.5 * amount), 0.06), 16)
                re[k] *= g; im[k] *= g
                if k > 0 && k < half { re[size - k] *= g; im[size - k] *= g }
            }
            ft.run(&re, &im, back: true)
            let scale = 1 / (1.5 * Double(size))
            for j in 0..<size {
                let i = at + j
                guard i >= 0, i < n else { continue }
                outL[i] += Float(re[j] * win[j] * scale)
                outR[i] += Float(im[j] * win[j] * scale)
            }
            at += hop
        }
        s.l = outL; s.r = outR
    }
}
