import Accelerate
import AVFoundation
import Foundation

/// A musical key: its tonic (0 = C ... 11 = B) and major or minor.
struct MusicKey: Codable, Hashable, Sendable {
    var extra = Extra()
    var tonic: Int
    var minor: Bool

    nonisolated static let names = ["C", "C#", "D", "Eb", "E", "F", "F#", "G", "Ab", "A", "Bb", "B"]
    /// Czech note names: H is B, B is Bb.
    nonisolated static let namesCS = ["C", "C#", "D", "Es", "E", "F", "F#", "G", "As", "A", "B", "H"]

    /// The notes of its scale (natural minor), as pitch classes.
    nonisolated var notes: [Int] {
        (minor ? [0, 2, 3, 5, 7, 8, 10] : [0, 2, 4, 5, 7, 9, 11]).map { ($0 + tonic) % 12 }
    }

    /// "A minor", or in Czech "a moll" / "C dur".
    nonisolated func title(czech: Bool) -> String {
        if czech {
            let n = Self.namesCS[(tonic % 12 + 12) % 12]
            return minor ? n.lowercased() + " moll" : n + " dur"
        }
        return Self.names[(tonic % 12 + 12) % 12] + (minor ? " minor" : " major")
    }

    /// All 24 keys: the majors, then the minors.
    nonisolated static var all: [MusicKey] {
        (0..<12).map { MusicKey(tonic: $0, minor: false) } + (0..<12).map { MusicKey(tonic: $0, minor: true) }
    }
}

/// Autotune on a voice (AUD-01, Krystof 2026-11-27): the pitch snaps to the notes of the key at once (0 ms retune,
/// the typical autotune sound, Krystof 2026-12-06). Vocoder and Robo add more on top. Lives with the speech settings,
/// so it is made once into the cleaned sound WAV and the preview and the export play the very same file.
struct AutotuneFX: Codable, Hashable, Sendable {
    var extra = Extra()
    /// How far the voice is pulled onto the note: 1 = all the way.
    var strength = 1.0
    /// Retune speed, like Auto-Tune's: 1 = 0 ms. Since 2026-12-06 always 0 ms (the slider is gone); kept so older
    /// projects still open.
    var speed = 1.0
    /// The key picked by hand; nil = Auto.
    var key: MusicKey?
    /// What Auto found (the project's music, or the voice itself).
    var found: MusicKey?
    /// Vocoder layer, 0 to 1: a synth on the tuned notes, shaped by the voice, mixed in.
    var vocoder = 0.0
    /// Robot character, 0 to 1: metallic ring, tin-can resonance, a bit of digital grit.
    var robo = 0.0

    init(strength: Double = 1, speed: Double = 1, key: MusicKey? = nil, found: MusicKey? = nil,
         vocoder: Double = 0, robo: Double = 0) {
        self.strength = strength; self.speed = speed; self.key = key; self.found = found
        self.vocoder = vocoder; self.robo = robo
    }

    enum CodingKeys: String, CodingKey { case extra, strength, speed, key, found, vocoder, robo }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        strength = try c.decodeIfPresent(Double.self, forKey: .strength) ?? 1
        speed = try c.decodeIfPresent(Double.self, forKey: .speed) ?? 1
        key = try c.decodeIfPresent(MusicKey.self, forKey: .key)
        found = try c.decodeIfPresent(MusicKey.self, forKey: .found)
        vocoder = try c.decodeIfPresent(Double.self, forKey: .vocoder) ?? 0
        robo = try c.decodeIfPresent(Double.self, forKey: .robo) ?? 0
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    /// Retune speed in milliseconds (0 = the autotune effect, up to 400 = natural).
    var retuneMs: Double { (1 - min(max(speed, 0), 1)) * Autotune.slowestRetuneMs }

    /// The key the voice is tuned to (nil: found from the voice while it is made).
    var used: MusicKey? { key ?? found }
}

enum Autotune {
    /// Goes into the cleaned sound's cache key: change it when the sound it makes changes.
    nonisolated static let version = "3"
    /// The slowest retune speed (Auto-Tune's range is 0 to 400 ms).
    nonisolated static let slowestRetuneMs = 400.0

    /// The pitch of a voice: one value every `hop` samples, 0 where there is no clear pitch (breath, consonants, silence).
    struct PitchTrack {
        var hop: Int          // samples at the sound's own rate
        var f0: [Double]      // Hz, 0 = no pitch
    }

    // MARK: Whole sound

    /// Tunes a stereo sound (both sides follow the pitch of their mix), then adds Vocoder and Robo. Same length out.
    /// Always 0 ms retune and full correction (Krystof 2026-12-06: that sound is the base).
    nonisolated static func process(_ l: [Float], _ r: [Float], rate: Double, fx: AutotuneFX) -> ([Float], [Float]) {
        let n = min(l.count, r.count)
        guard n > Int(rate * 0.05) else { return (l, r) }
        // the plan comes from the mix; the mix is let go before the sides are made (long clips: memory)
        let (plan, notes): ([Grain], PitchTrack) = {
            var mono = [Float](repeating: 0, count: n)
            vDSP_vadd(l, 1, r, 1, &mono, 1, vDSP_Length(n))
            var half: Float = 0.5
            vDSP_vsmul(mono, 1, &half, &mono, 1, vDSP_Length(n))
            let track = pitch(mono, rate: rate)
            let key = fx.used ?? KeyDetect.key(fromPitch: track) ?? MusicKey(tonic: 0, minor: false)
            let ratios = corrections(track, key: key, strength: 1, speed: 1)
            // the notes the voice now sings (for the vocoder's synth)
            let tuned = PitchTrack(hop: track.hop, f0: zip(track.f0, ratios).map { $0 * $1 })
            return (synthesisPlan(mono, rate: rate, track: track, ratios: ratios), tuned)
        }()
        var outL = render(l, plan: plan)
        var outR = l == r ? outL : render(r, plan: plan)
        let voc = min(max(fx.vocoder, 0), 1), robo = min(max(fx.robo, 0), 1)
        if voc > 0.001 {
            var mono = [Float](repeating: 0, count: n)
            vDSP_vadd(outL, 1, outR, 1, &mono, 1, vDSP_Length(n))
            var half: Float = 0.5
            vDSP_vsmul(mono, 1, &half, &mono, 1, vDSP_Length(n))
            let layer = Vocoder.layer(mono, rate: rate, notes: notes)
            // the voice steps back as the synth comes in, so 100 % is mostly synth with the words still clear
            let dry = Float(1 - 0.75 * voc), wet = Float(voc)
            for i in 0..<n {
                outL[i] = outL[i] * dry + layer[i] * wet
                outR[i] = outR[i] * dry + layer[i] * wet
            }
        }
        if robo > 0.001 {
            let same = outL == outR
            outL = Robo.apply(outL, rate: rate, amount: robo)
            outR = same ? outL : Robo.apply(outR, rate: rate, amount: robo)
        }
        if voc > 0.001 || robo > 0.001 {
            limit(&outL); limit(&outR)
        }
        return (outL, outR)
    }

    /// Soft limit at the top so the extra layers can never clip.
    nonisolated static func limit(_ x: inout [Float]) {
        for i in x.indices {
            let v = x[i]
            if abs(v) > 0.8 { x[i] = (v > 0 ? 1 : -1) * (0.8 + 0.2 * tanh((abs(v) - 0.8) / 0.2)) }
        }
    }

    /// Tunes a mono sound. Same length out.
    nonisolated static func process(_ x: [Float], rate: Double, fx: AutotuneFX) -> [Float] {
        process(x, x, rate: rate, fx: fx).0
    }

    // MARK: Pitch (YIN)

    /// The pitch track of a mono sound (YIN on a 16 kHz copy, every 5 ms, 65 to 1100 Hz).
    nonisolated static func pitch(_ x: [Float], rate: Double) -> PitchTrack {
        let factor = max(1, Int((rate / 16_000).rounded()))
        let low = downsample(x, by: factor)
        let r = rate / Double(factor)
        let hop = max(1, Int(r * 0.005))
        let w = Int(r * 0.032)
        let tauMin = max(2, Int(r / 1100))
        let tauMax = Int(r / 65)
        let span = w + tauMax + 1
        let frames = low.count / hop + 1
        guard low.count > span else { return PitchTrack(hop: hop * factor, f0: [Double](repeating: 0, count: frames)) }

        // zero padding so every frame (centered on its time) has its whole span
        let pad = w / 2
        var buf = [Float](repeating: 0, count: pad) + low + [Float](repeating: 0, count: span)
        // running sum of squares, for the energy of any window
        var sq = [Double](repeating: 0, count: buf.count + 1)
        for i in 0..<buf.count { sq[i + 1] = sq[i] + Double(buf[i]) * Double(buf[i]) }
        // how loud the loudest part is: quiet frames don't count as pitched
        var peakRMS = 0.0
        for f in 0..<frames {
            let s = f * hop
            peakRMS = max(peakRMS, ((sq[s + w] - sq[s]) / Double(w)).squareRoot())
        }
        let floorRMS = max(peakRMS * 0.03, 1e-4)

        var f0 = [Double](repeating: 0, count: frames)
        var d = [Double](repeating: 0, count: tauMax + 2)
        buf.withUnsafeMutableBufferPointer { b in
            let p = b.baseAddress!
            for f in 0..<frames {
                let s = f * hop
                let e0 = sq[s + w] - sq[s]
                guard (e0 / Double(w)).squareRoot() > floorRMS else { continue }
                // difference function from the energies and the cross product
                for tau in 1...tauMax {
                    var dot: Float = 0
                    vDSP_dotpr(p + s, 1, p + s + tau, 1, &dot, vDSP_Length(w))
                    let et = sq[s + tau + w] - sq[s + tau]
                    d[tau] = max(0, e0 + et - 2 * Double(dot))
                }
                // cumulative mean normalized
                var run = 0.0
                d[0] = 1
                for tau in 1...tauMax {
                    run += d[tau]
                    d[tau] = run > 0 ? d[tau] * Double(tau) / run : 1
                }
                var best = -1
                var tau = tauMin
                while tau <= tauMax {
                    if d[tau] < 0.15 {
                        while tau + 1 <= tauMax && d[tau + 1] < d[tau] { tau += 1 }
                        best = tau
                        break
                    }
                    tau += 1
                }
                if best < 0 {
                    var m = tauMin
                    for t in tauMin...tauMax where d[t] < d[m] { m = t }
                    guard d[m] < 0.3 else { continue }
                    best = m
                }
                // between the samples
                var t = Double(best)
                if best > 1 && best < tauMax {
                    let a = d[best - 1], b0 = d[best], c = d[best + 1]
                    let den = a - 2 * b0 + c
                    if abs(den) > 1e-12 { t += max(-0.5, min(0.5, 0.5 * (a - c) / den)) }
                }
                f0[f] = r / t
            }
        }
        return PitchTrack(hop: hop * factor, f0: clean(f0))
    }

    /// Median over neighbors (octave slips and one-frame blips out), short pitched bits (under 25 ms) dropped.
    nonisolated static func clean(_ f0: [Double]) -> [Double] {
        var out = f0
        let n = f0.count
        for i in 0..<n where f0[i] > 0 {
            var near: [Double] = []
            for j in max(0, i - 3)...min(n - 1, i + 3) where f0[j] > 0 { near.append(f0[j]) }
            near.sort()
            let med = near[near.count / 2]
            // a jump of an octave against the neighbors: take the neighbors' octave
            let ratio = f0[i] / med
            if ratio > 1.8 && ratio < 2.2 { out[i] = f0[i] / 2 }
            else if ratio > 0.45 && ratio < 0.55 { out[i] = f0[i] * 2 }
        }
        var i = 0
        while i < n {
            guard out[i] > 0 else { i += 1; continue }
            var j = i
            while j < n && out[j] > 0 { j += 1 }
            if j - i < 5 { for k in i..<j { out[k] = 0 } }
            i = j
        }
        return out
    }

    /// Lowpass and keep every `factor`-th sample.
    nonisolated static func downsample(_ x: [Float], by factor: Int) -> [Float] {
        guard factor > 1, x.count > 64 else { return x }
        let taps = 8 * factor + 1
        let fc = 0.45 / Double(factor)
        var h = [Float](repeating: 0, count: taps)
        let mid = Double(taps - 1) / 2
        var sum: Float = 0
        for i in 0..<taps {
            let t = Double(i) - mid
            let sinc = t == 0 ? 2 * fc : sin(2 * .pi * fc * t) / (.pi * t)
            let win = 0.54 - 0.46 * cos(2 * .pi * Double(i) / Double(taps - 1))
            h[i] = Float(sinc * win)
            sum += h[i]
        }
        for i in 0..<taps { h[i] /= sum }
        let padded = x + [Float](repeating: 0, count: taps)
        let count = x.count / factor
        var out = [Float](repeating: 0, count: count)
        vDSP_desamp(padded, vDSP_Stride(factor), h, &out, vDSP_Length(count), vDSP_Length(taps))
        return out
    }

    // MARK: Correction

    /// The note a pitch snaps to (MIDI number). Like Auto-Tune at 0 ms it switches about halfway between two notes,
    /// so a glide becomes clean steps; a few cents of margin keep the pitch wobble right at the middle from flipping
    /// the note back and forth.
    nonisolated static func snap(_ midi: Double, notes: [Int], last: Double?) -> Double {
        if let last, abs(midi - last) < 0.55, notes.contains(((Int(last) % 12) + 12) % 12) { return last }
        let base = midi.rounded(.down)
        var best = base, dist = Double.infinity
        for k in -2...3 {
            let c = base + Double(k)
            let pc = ((Int(c) % 12) + 12) % 12
            guard notes.contains(pc) else { continue }
            if abs(c - midi) < dist { dist = abs(c - midi); best = c }
        }
        return best
    }

    /// The pitch ratio for each frame of the track (1 where there is no pitch).
    nonisolated static func corrections(_ track: PitchTrack, key: MusicKey, strength: Double, speed: Double) -> [Double] {
        let notes = key.notes
        let s = min(max(strength, 0), 1)
        let tauMs = (1 - min(max(speed, 0), 1)) * slowestRetuneMs
        let frameMs = 5.0
        let alpha = tauMs < 0.5 ? 1 : 1 - exp(-frameMs / tauMs)
        var out = [Double](repeating: 1, count: track.f0.count)
        var corr = 0.0
        var last: Double?
        for i in track.f0.indices {
            let f = track.f0[i]
            // no pitch: the next note starts from the voice itself (with a slow retune it glides in, as in Auto-Tune)
            guard f > 0 else { last = nil; corr = 0; continue }
            let m = 69 + 12 * log2(f / 440)
            let target = snap(m, notes: notes, last: last)
            last = target
            let want = (target - m) * s
            corr += alpha * (want - corr)
            out[i] = pow(2, max(-2, min(2, corr)) / 12)
        }
        return out
    }

    // MARK: Pitch shifting (TD-PSOLA)

    /// One grain: taken around `from` in the source, laid down around `at`, `half` samples each side.
    struct Grain {
        var from: Int
        var at: Int
        var half: Int
    }

    /// Where the grains go: pitch marks on each period of the voice, laid down again at the new period (the voice's
    /// own color stays, it doesn't go chipmunk). Where there is no pitch, the sound is laid down as it was.
    nonisolated static func synthesisPlan(_ x: [Float], rate: Double, track: PitchTrack, ratios: [Double]) -> [Grain] {
        let n = x.count
        guard n > 0, !track.f0.isEmpty else { return [] }
        let unpitched = max(16, Int(rate * 0.005))
        func frame(_ i: Int) -> Int { min(track.f0.count - 1, max(0, Int((Double(i) / Double(track.hop)).rounded()))) }
        func period(_ i: Int) -> Int? {
            let f = track.f0[frame(i)]
            return f > 0 ? max(16, Int((rate / f).rounded())) : nil
        }
        // the peak of each period, found on a smoothed sound (high detail out): a running sum over a short window
        let smoothHalf = max(1, Int(rate / 3000))
        func peak(_ a: Int, _ b: Int) -> Int {
            let from = max(0, a), to = min(n, b)
            guard from < to else { return from }
            var sum: Float = 0
            for k in max(0, from - smoothHalf)..<min(n, from + smoothHalf + 1) { sum += x[k] }
            var best = from, v = sum
            var i = from + 1
            while i < to {
                if i + smoothHalf < n { sum += x[i + smoothHalf] }
                if i - smoothHalf - 1 >= 0 { sum -= x[i - smoothHalf - 1] }
                if sum > v { v = sum; best = i }
                i += 1
            }
            return best
        }

        // analysis marks: one per period where there is pitch
        var marks: [(pos: Int, half: Int)] = []
        var pos = 0
        var lastPitched = false
        while pos < n {
            guard let t = period(pos) else { lastPitched = false; pos += unpitched; continue }
            let m: Int
            if lastPitched, let prev = marks.last {
                let guess = prev.pos + t
                m = max(prev.pos + t / 2, peak(guess - t / 4, guess + t / 4 + 1))
            } else {
                m = peak(pos, pos + t)
            }
            guard m < n else { break }
            marks.append((m, t))
            lastPitched = true
            pos = m + 1
            // the next mark is searched a period on; jump there
            pos = max(pos, m + t / 2)
        }

        var plan: [Grain] = []
        plan.reserveCapacity(n / 200)
        var ts = 0.0
        var k = 0
        while Int(ts) < n {
            let t = Int(ts)
            // the analysis mark nearest to this point, if the voice is pitched here
            while k + 1 < marks.count && abs(marks[k + 1].pos - t) <= abs(marks[k].pos - t) { k += 1 }
            if period(t) != nil, k < marks.count, abs(marks[k].pos - t) <= marks[k].half {
                let half = marks[k].half
                let ratio = ratios[frame(t)]
                plan.append(Grain(from: marks[k].pos, at: t, half: half))
                ts += Double(half) / max(0.5, min(2, ratio))
            } else {
                plan.append(Grain(from: t, at: t, half: unpitched))
                ts += Double(unpitched)
            }
        }
        return plan
    }

    /// Lays the grains down (Hann windows), divided by how much window landed on each sample, so the level stays.
    nonisolated static func render(_ x: [Float], plan: [Grain]) -> [Float] {
        let n = x.count
        guard !plan.isEmpty else { return x }
        var out = [Float](repeating: 0, count: n)
        var wsum = [Float](repeating: 0, count: n)
        var windows: [Int: [Float]] = [:]
        for g in plan {
            let len = 2 * g.half
            let w: [Float]
            if let c = windows[g.half] { w = c } else {
                w = (0..<len).map { Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(len))) }
                windows[g.half] = w
            }
            for j in 0..<len {
                let s = g.at - g.half + j
                let a = g.from - g.half + j
                guard s >= 0, s < n, a >= 0, a < n else { continue }
                out[s] += w[j] * x[a]
                wsum[s] += w[j]
            }
        }
        for i in 0..<n { out[i] = wsum[i] > 1e-4 ? out[i] / wsum[i] : x[i] }
        return out
    }
}

/// Finds the key: of a voice from its pitch, of music from its chroma (how much of each of the 12 notes sounds),
/// matched against the Krumhansl-Kessler key profiles.
enum KeyDetect {
    nonisolated static let majorProfile: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    nonisolated static let minorProfile: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    /// The best key for 12 note weights (C first), nil when there is nothing to go on.
    nonisolated static func key(fromChroma c: [Double]) -> MusicKey? {
        guard c.count == 12, c.reduce(0, +) > 1e-9 else { return nil }
        func corr(_ a: [Double], _ b: [Double]) -> Double {
            let ma = a.reduce(0, +) / 12, mb = b.reduce(0, +) / 12
            var s = 0.0, na = 0.0, nb = 0.0
            for i in 0..<12 { s += (a[i] - ma) * (b[i] - mb); na += (a[i] - ma) * (a[i] - ma); nb += (b[i] - mb) * (b[i] - mb) }
            return na > 0 && nb > 0 ? s / (na * nb).squareRoot() : -1
        }
        var best: (MusicKey, Double)?
        for minor in [false, true] {
            let prof = minor ? minorProfile : majorProfile
            for t in 0..<12 {
                // the profile turned to start on this tonic
                let p = (0..<12).map { prof[(($0 - t) % 12 + 12) % 12] }
                let v = corr(c, p)
                if best == nil || v > best!.1 { best = (MusicKey(tonic: t, minor: minor), v) }
            }
        }
        return best?.0
    }

    /// Note weights of a voice: how long it sits on each note.
    nonisolated static func chroma(fromPitch t: Autotune.PitchTrack) -> [Double] {
        var c = [Double](repeating: 0, count: 12)
        for f in t.f0 where f > 0 {
            let m = 69 + 12 * log2(f / 440)
            let pc = ((Int(m.rounded()) % 12) + 12) % 12
            c[pc] += 1
        }
        return c
    }

    nonisolated static func key(fromPitch t: Autotune.PitchTrack) -> MusicKey? {
        let c = chroma(fromPitch: t)
        // under half a second of pitched voice: not enough to tell
        return c.reduce(0, +) >= 100 ? key(fromChroma: c) : nil
    }

    /// Note weights of music (mono): spectrum frames folded onto the 12 notes, 80 Hz to 4 kHz.
    nonisolated static func chroma(ofMusic x: [Float], rate: Double) -> [Double] {
        let log2n = 12
        let size = 1 << log2n
        var c = [Double](repeating: 0, count: 12)
        guard x.count >= size, let setup = vDSP_create_fftsetup(vDSP_Length(log2n), FFTRadix(kFFTRadix2)) else { return c }
        defer { vDSP_destroy_fftsetup(setup) }
        let window = vDSP.window(ofType: Float.self, usingSequence: .hanningDenormalized, count: size, isHalfWindow: false)
        // which note each bin feeds
        var binNote = [Int](repeating: -1, count: size / 2)
        for b in 1..<(size / 2) {
            let f = Double(b) * rate / Double(size)
            guard f >= 80, f <= 4000 else { continue }
            binNote[b] = ((Int((69 + 12 * log2(f / 440)).rounded()) % 12) + 12) % 12
        }
        var re = [Float](repeating: 0, count: size / 2)
        var im = [Float](repeating: 0, count: size / 2)
        var frame = [Float](repeating: 0, count: size)
        var mags = [Float](repeating: 0, count: size / 2)
        var start = 0
        while start + size <= x.count {
            vDSP_vmul(Array(x[start..<(start + size)]), 1, window, 1, &frame, 1, vDSP_Length(size))
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    frame.withUnsafeBufferPointer { fp in
                        fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: size / 2) {
                            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(size / 2))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, vDSP_Length(log2n), FFTDirection(FFT_FORWARD))
                    vDSP_zvabs(&split, 1, &mags, 1, vDSP_Length(size / 2))
                }
            }
            var fc = [Double](repeating: 0, count: 12)
            for b in 1..<(size / 2) where binNote[b] >= 0 { fc[binNote[b]] += Double(mags[b]) }
            // each frame counts the same, loud or quiet
            let total = fc.reduce(0, +)
            if total > 1e-6 { for i in 0..<12 { c[i] += fc[i] / total } }
            start += size / 2
        }
        return c
    }

    nonisolated static func key(ofMusic x: [Float], rate: Double) -> MusicKey? {
        key(fromChroma: chroma(ofMusic: x, rate: rate))
    }

    // MARK: Files

    /// A stretch of a file's sound as 16 kHz mono (at most `maxSeconds`).
    nonisolated static func read(_ url: URL, from: Double, seconds: Double, maxSeconds: Double = 150) async -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = await AudioPick.track(asset), let reader = try? AVAssetReader(asset: asset) else { return [] }
        let start = CMTime(seconds: max(0, from), preferredTimescale: 48_000)
        reader.timeRange = CMTimeRange(start: start, duration: CMTime(seconds: max(0.1, min(seconds, maxSeconds)), preferredTimescale: 48_000))
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 16_000,
            AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        out.alwaysCopiesSampleData = false
        guard reader.canAdd(out) else { return [] }
        reader.add(out)
        guard reader.startReading() else { return [] }
        var x: [Float] = []
        while let sb = out.copyNextSampleBuffer() {
            autoreleasepool {
                guard let block = sb.dataBuffer else { return }
                let bytes = CMBlockBufferGetDataLength(block)
                var data = [Float](repeating: 0, count: bytes / 4)
                data.withUnsafeMutableBytes { raw in
                    _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: raw.baseAddress!)
                }
                x.append(contentsOf: data)
            }
        }
        return x
    }

    /// The key of a song file (a stretch of it).
    nonisolated static func key(ofMusicFile url: URL, from: Double, seconds: Double) async -> MusicKey? {
        let x = await read(url, from: from, seconds: seconds)
        return key(ofMusic: x, rate: 16_000)
    }

    /// The key a voice sings or speaks in (a stretch of its file).
    nonisolated static func key(ofVoiceFile url: URL, from: Double, seconds: Double) async -> MusicKey? {
        let x = await read(url, from: from, seconds: seconds)
        return key(fromPitch: Autotune.pitch(x, rate: 16_000))
    }
}
