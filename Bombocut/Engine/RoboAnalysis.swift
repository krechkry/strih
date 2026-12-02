import Accelerate
import Foundation

// MARK: Robo songs: tempo and key of the picked song, on the device
//
// Deezer often has the BPM (often it's 0). The 30 s preview is read once into a temp file, its tempo and key
// found right here (BeatDetector for the beat, a chroma key profile for the key), and the file deleted. The
// tempo found from 30 s is easily half or double the real one, so the two are put together: Deezer says which
// octave, the analysis says how exact.

enum RoboTempo {
    /// What a robo track plays at, from Deezer's BPM (nil or 0: unknown) and the one found in the preview.
    /// `estimated`: neither could be trusted (the user should check it against the real song).
    static func reconcile(deezer: Double?, measured: Double?) -> (bpm: Double, estimated: Bool) {
        let d = deezer.flatMap { (40...260).contains($0) ? $0 : nil }
        let m = measured.flatMap { (30...300).contains($0) ? $0 : nil }
        switch (d, m) {
        case let (d?, m?):
            // the analysis an octave (or a third) off: the version nearest Deezer's
            let candidates = [m, m * 2, m / 2, m * 3 / 2, m * 2 / 3]
            let best = candidates.min { abs(log($0 / d)) < abs(log($1 / d)) }!
            if abs(log(best / d)) < log(1.04) { return (tidy(best), false) }
            // they don't agree at all: Deezer's number, but marked as a guess
            return (tidy(d), true)
        case let (d?, nil):
            return (tidy(d), false)
        case let (nil, m?):
            var v = m
            while v < 70 { v *= 2 }
            while v > 180 { v /= 2 }
            return (tidy(v), false)
        case (nil, nil):
            return (120, true)
        }
    }

    /// Songs are almost always made at a whole BPM: a found 127.8 is 128. Else one decimal.
    static func tidy(_ bpm: Double) -> Double {
        let r = bpm.rounded()
        if abs(bpm - r) < 0.35 { return r }
        return (bpm * 10).rounded() / 10
    }
}

/// The key of a piece of music: how much of each of the 12 notes sounds (chroma), compared with the
/// Krumhansl-Kessler major and minor key profiles turned to all 12 roots.
enum KeyDetector {
    static let major: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    static let minor: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    /// Root (0 = C) and minor or major, from mono samples at `sampleRate` (nil: too short or silent).
    static func key(_ x: [Float], sampleRate: Double = BeatDetector.sampleRate) -> (root: Int, minor: Bool)? {
        guard let c = chroma(x, sampleRate: sampleRate) else { return nil }
        return key(chroma: c)
    }

    static func key(chroma c: [Double]) -> (root: Int, minor: Bool)? {
        guard c.count == 12, c.reduce(0, +) > 1e-9 else { return nil }
        var best: (score: Double, root: Int, minor: Bool)?
        for root in 0..<12 {
            for (profile, isMinor) in [(major, false), (minor, true)] {
                let rotated = (0..<12).map { profile[($0 - root + 12) % 12] }
                let s = correlation(c, rotated)
                if s > (best?.score ?? -.infinity) { best = (s, root, isMinor) }
            }
        }
        return best.map { ($0.root, $0.minor) }
    }

    private static func correlation(_ a: [Double], _ b: [Double]) -> Double {
        let ma = a.reduce(0, +) / 12, mb = b.reduce(0, +) / 12
        var num = 0.0, da = 0.0, db = 0.0
        for i in 0..<12 {
            num += (a[i] - ma) * (b[i] - mb)
            da += (a[i] - ma) * (a[i] - ma)
            db += (b[i] - mb) * (b[i] - mb)
        }
        return num / max(sqrt(da * db), 1e-12)
    }

    /// The 12 note strengths (C first), 55 Hz to 2 kHz.
    static func chroma(_ x: [Float], sampleRate: Double) -> [Double]? {
        let n = 4096, half = n / 2, hop = 2048
        guard x.count > n else { return nil }
        let log2n = vDSP_Length(log2(Double(n)))
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetup(setup) }
        var pitchOf = [Int](repeating: -1, count: half)
        for k in 1..<half {
            let f = Double(k) * sampleRate / Double(n)
            guard f >= 55, f <= 2000 else { continue }
            let midi = Int((69 + 12 * log2(f / 440)).rounded())
            pitchOf[k] = ((midi % 12) + 12) % 12
        }
        var window = [Float](repeating: 0, count: n)
        vDSP_hann_window(&window, vDSP_Length(n), Int32(vDSP_HANN_NORM))
        var frame = [Float](repeating: 0, count: n)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var power = [Float](repeating: 0, count: half)
        var c = [Double](repeating: 0, count: 12)
        var s = 0
        while s + n <= x.count {
            x.withUnsafeBufferPointer { p in vDSP_vmul(p.baseAddress! + s, 1, window, 1, &frame, 1, vDSP_Length(n)) }
            re.withUnsafeMutableBufferPointer { rp in
                im.withUnsafeMutableBufferPointer { ip in
                    var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                    frame.withUnsafeBufferPointer { fp in
                        fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                            vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                        }
                    }
                    vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&split, 1, &power, 1, vDSP_Length(half))
                }
            }
            // each frame counts the same (a loud chorus doesn't outvote the rest); magnitudes, not power
            var frameC = [Double](repeating: 0, count: 12)
            for k in 1..<half where pitchOf[k] >= 0 { frameC[pitchOf[k]] += Double(sqrt(power[k])) }
            let total = frameC.reduce(0, +)
            if total > 1e-6 { for i in 0..<12 { c[i] += frameC[i] / total } }
            s += hop
        }
        return c.reduce(0, +) > 0 ? c : nil
    }
}

enum RoboAnalysis {
    /// Tempo (nil: no steady beat) and key of a preview file. The file is deleted when this returns, always.
    static func analyzePreview(_ file: URL) async -> (bpm: Double?, key: (root: Int, minor: Bool)?) {
        defer { try? FileManager.default.removeItem(at: file) }
        guard let x = await BeatDetector.samples(file), x.count > Int(BeatDetector.sampleRate * 4) else { return (nil, nil) }
        return (BeatDetector.tempo(x), KeyDetector.key(x))
    }

    /// The robo song for a picked hit: Deezer's details, then the preview read on the device (and deleted).
    static func song(for picked: SongHit) async -> RoboSong {
        let hit = await SongSearch.details(picked)
        var measured: Double?
        var key: (root: Int, minor: Bool)?
        if let p = hit.preview, let file = await SongSearch.downloadPreview(p) {
            (measured, key) = await analyzePreview(file)
        }
        let tempo = RoboTempo.reconcile(deezer: hit.bpm, measured: measured)
        // no key found: one from the song's ID (always the same for this song), marked as a guess
        let fallback = Int(RoboRandom.seed(hit.id) % 12)
        return RoboSong(id: hit.id, title: hit.title, artist: hit.artist, bpm: tempo.bpm,
                        key: key?.root ?? fallback, minor: key?.minor ?? false,
                        estimated: tempo.estimated || key == nil ? true : nil)
    }
}
