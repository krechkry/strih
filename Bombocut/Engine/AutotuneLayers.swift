import Accelerate
import Foundation

/// Vocoder layer for Autotune (Krystof 2026-12-06): a synth plays the notes the tuned voice sings, and the voice
/// shapes it (a channel vocoder, the voice is the modulator, the synth the carrier). Where the voice has no pitch
/// (consonants, breath) the carrier is noise, so the words stay clear.
enum Vocoder {
    /// Number of bands the voice's shape is measured in (log spaced, 100 Hz up to 10 kHz).
    nonisolated static let bands = 28

    /// The vocoded layer for a mono (already tuned) voice, same length, about the voice's own loudness.
    nonisolated static func layer(_ voice: [Float], rate: Double, notes: Autotune.PitchTrack) -> [Float] {
        let n = voice.count
        guard n > 0, !notes.f0.isEmpty, notes.hop > 0 else { return [Float](repeating: 0, count: n) }
        let carrier = Self.carrier(count: n, rate: rate, notes: notes)
        return shape(carrier, by: voice, rate: rate)
    }

    /// The synth: two slightly detuned saws on the notes (band limited, PolyBLEP), noise where there is no pitch,
    /// with a short crossfade between them.
    nonisolated static func carrier(count n: Int, rate: Double, notes: Autotune.PitchTrack) -> [Float] {
        var out = [Float](repeating: 0, count: n)
        var ph1 = 0.0, ph2 = 0.37
        var freq = 0.0
        var tone = 0.0
        var seed: UInt32 = 0x2545_F491
        let fade = 1 - exp(-1 / (rate * 0.008))
        let last = notes.f0.count - 1
        func blep(_ t: Double, _ dt: Double) -> Double {
            if t < dt { let x = t / dt; return x + x - x * x - 1 }
            if t > 1 - dt { let x = (t - 1) / dt; return x * x + x + x + 1 }
            return 0
        }
        for i in 0..<n {
            let f = notes.f0[min(last, i / notes.hop)]
            let voiced = f > 0
            if voiced { freq = f }
            tone += ((voiced ? 1 : 0) - tone) * fade
            let fr = freq > 0 ? freq : 110
            let dt1 = min(0.45, fr / rate), dt2 = min(0.45, fr * 1.0041 / rate)
            let saw = 0.5 * ((2 * ph1 - 1 - blep(ph1, dt1)) + (2 * ph2 - 1 - blep(ph2, dt2)))
            ph1 += dt1; if ph1 >= 1 { ph1 -= 1 }
            ph2 += dt2; if ph2 >= 1 { ph2 -= 1 }
            seed = seed &* 1_664_525 &+ 1_013_904_223
            let noise = Double(Int32(bitPattern: seed)) / Double(Int32.max)
            out[i] = Float(tone * saw + (1 - tone) * noise * 0.5)
        }
        return out
    }

    /// Gives `carrier` the spectral shape of `voice`, band by band (STFT, Hann windows, 75 % overlap).
    nonisolated static func shape(_ carrier: [Float], by voice: [Float], rate: Double) -> [Float] {
        let n = min(carrier.count, voice.count)
        let size = rate > 30_000 ? 1024 : 512
        let hop = size / 4
        let half = size / 2
        let log2n = vDSP_Length(log2(Double(size)).rounded())
        guard n > 0, let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else {
            return [Float](repeating: 0, count: n)
        }
        defer { vDSP_destroy_fftsetup(setup) }

        let win: [Float] = (0..<size).map { Float(0.5 - 0.5 * cos(2 * .pi * Double($0) / Double(size))) }
        let lo = 100.0, hi = min(rate / 2 * 0.95, 10_000)
        let bandOf: [Int] = (0..<half).map { k in
            let f = Double(k) * rate / Double(size)
            guard f > lo else { return 0 }
            return min(bands - 1, Int(Double(bands) * log(f / lo) / log(hi / lo)))
        }

        let pad = [Float](repeating: 0, count: size)
        let vp = pad + voice[0..<n] + pad
        let cp = pad + carrier[0..<n] + pad
        var out = [Float](repeating: 0, count: vp.count)
        var norm = [Float](repeating: 0, count: vp.count)

        var vr = [Float](repeating: 0, count: half), vi = vr, cr = vr, ci = vr
        var frame = [Float](repeating: 0, count: size)
        var env = [Float](repeating: 0, count: bands)
        var ev = [Float](repeating: 0, count: bands), ec = ev, gain = ev
        let scale = 1 / Float(2 * size)

        func forward(_ src: [Float], at s: Int, _ re: inout [Float], _ im: inout [Float]) {
            src.withUnsafeBufferPointer { p in
                vDSP_vmul(p.baseAddress! + s, 1, win, 1, &frame, 1, vDSP_Length(size))
            }
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var z = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    frame.withUnsafeBytes { fb in
                        vDSP_ctoz(fb.bindMemory(to: DSPComplex.self).baseAddress!, 2, &z, 1, vDSP_Length(half))
                    }
                    vDSP_fft_zrip(setup, &z, 1, log2n, FFTDirection(FFT_FORWARD))
                }
            }
        }

        var s = 0
        while s + size <= vp.count {
            forward(vp, at: s, &vr, &vi)
            forward(cp, at: s, &cr, &ci)
            // DC and Nyquist out (packed into the first bin)
            vr[0] = 0; vi[0] = 0; cr[0] = 0; ci[0] = 0
            for b in 0..<bands { ev[b] = 0; ec[b] = 0 }
            var total: Float = 0
            for k in 1..<half {
                let b = bandOf[k]
                ev[b] += vr[k] * vr[k] + vi[k] * vi[k]
                let c = cr[k] * cr[k] + ci[k] * ci[k]
                ec[b] += c
                total += c
            }
            let floor = max(1e-12, total * 1e-4 / Float(bands))
            for b in 0..<bands {
                // quick to rise, about 10 ms to fall: the synth follows the words without fluttering
                env[b] = max(ev[b], env[b] * 0.6)
                gain[b] = (env[b] / (ec[b] + floor)).squareRoot()
            }
            for k in 1..<half {
                let g = gain[bandOf[k]] * scale
                cr[k] *= g; ci[k] *= g
            }
            cr.withUnsafeMutableBufferPointer { rp in
                ci.withUnsafeMutableBufferPointer { ip in
                    var z = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    vDSP_fft_zrip(setup, &z, 1, log2n, FFTDirection(FFT_INVERSE))
                    frame.withUnsafeMutableBytes { fb in
                        vDSP_ztoc(&z, 1, fb.bindMemory(to: DSPComplex.self).baseAddress!, 2, vDSP_Length(half))
                    }
                }
            }
            for j in 0..<size {
                out[s + j] += frame[j] * win[j]
                norm[s + j] += win[j] * win[j]
            }
            s += hop
        }
        var res = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let w = norm[i + size]
            res[i] = w > 1e-3 ? out[i + size] / w : 0
        }
        return res
    }
}

/// Robo for Autotune (Krystof 2026-12-06): the tuned voice made into a robot. A ring modulator (the metallic
/// sci-fi robot voice), a short resonance (talking through a tin can) and a bit of digital grit, all growing with
/// the amount. The level stays the same as the voice's.
enum Robo {
    /// Ring modulator frequency (low: metallic, the words still clear).
    nonisolated static let ringHz = 50.0
    /// Tin can resonance (a comb filter delay).
    nonisolated static let canMs = 3.5

    nonisolated static func apply(_ x: [Float], rate: Double, amount: Double) -> [Float] {
        let n = x.count
        let a = min(max(amount, 0), 1)
        guard n > 0, a > 0.001 else { return x }
        var y = [Float](repeating: 0, count: n)
        // ring modulation, deeper with the amount
        let depth = 0.85 * a
        let w = 2 * Double.pi * ringHz / rate
        for i in 0..<n { y[i] = x[i] * Float(1 - depth + depth * sin(w * Double(i))) }
        // tin can: a comb with feedback, mixed in
        let d = max(1, Int(rate * canMs / 1000))
        let g = Float(0.65 * a), wet = Float(0.6 * a)
        var z = [Float](repeating: 0, count: n)
        for i in 0..<n {
            z[i] = y[i] + (i >= d ? g * z[i - d] : 0)
        }
        let combNorm = 1 - g
        for i in 0..<n { y[i] = (1 - wet) * y[i] + wet * z[i] * combNorm }
        // digital grit: sample and hold at about 11 kHz, mixed in
        let hold = max(1, Int((rate / 11_025).rounded()))
        if hold > 1 {
            let grit = Float(0.5 * a)
            var held: Float = 0
            for i in 0..<n {
                if i % hold == 0 { held = y[i] }
                y[i] = (1 - grit) * y[i] + grit * held
            }
        }
        // same loudness as the voice
        var ex: Float = 0, ey: Float = 0
        vDSP_svesq(x, 1, &ex, vDSP_Length(n))
        vDSP_svesq(y, 1, &ey, vDSP_Length(n))
        if ey > 1e-12 {
            var k = (ex / ey).squareRoot()
            vDSP_vsmul(y, 1, &k, &y, 1, vDSP_Length(n))
        }
        return y
    }
}
