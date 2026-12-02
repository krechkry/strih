import Accelerate
import Foundation

// MARK: Robo songs: tempo and key of the picked song, on the device
//
// Deezer often has the BPM (often it's 0). The 30 s preview is read once into a temp file, its tempo and key
// found right here (BeatDetector for the beat, a chroma key profile for the key), and the file deleted. The
// tempo found from 30 s is easily half, double or 2/3 of the real one and less exact than Deezer's (measured
// over the whole song). So when the two agree, Deezer's wins; when they don't, it's marked as a guess; when
// Deezer has none, the analysis (a straight line through all beats of the preview) gives it.

enum RoboTempo {
    /// What a robo track plays at, from Deezer's BPM (nil or 0: unknown) and the one found in the preview.
    /// `estimated`: the two disagree or neither is known (the user should check it against the real song).
    static func reconcile(deezer: Double?, measured: Double?) -> (bpm: Double, estimated: Bool) {
        let d = deezer.flatMap { (40...260).contains($0) ? $0 : nil }
        let m = measured.flatMap { (30...300).contains($0) ? $0 : nil }
        switch (d, m) {
        case let (d?, m?):
            // Deezer measured the whole song, the preview only 30 s: when the two agree (the analysis may be an
            // octave or a third off), Deezer's number wins; the analysis only confirms it
            let candidates = [m, m * 2, m / 2, m * 3 / 2, m * 2 / 3]
            let best = candidates.min { abs(log($0 / d)) < abs(log($1 / d)) }!
            return (tidy(d), abs(log(best / d)) >= log(1.03))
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
    /// What the preview says: its tempo (nil: no steady beat), key, the beats Beat This! heard in it (for the grid,
    /// once ShazamKit says where in the song the preview is) and that place (seconds into the song).
    struct Heard {
        var bpm: Double?
        var key: (root: Int, minor: Bool)?
        var activations: BeatThis.Activations?
        var songTime: Double?
    }

    /// Reads a preview file. The file is deleted when this returns, always; its sound is only kept in memory here.
    static func analyzePreview(_ file: URL, title: String = "", artist: String = "", recognize: Bool = RoboShazam.available) async -> Heard {
        defer { try? FileManager.default.removeItem(at: file) }
        guard let x = await BeatDetector.samples(file), x.count > Int(BeatDetector.sampleRate * 4) else { return Heard() }
        var heard = Heard(key: KeyDetector.key(x))
        heard.activations = try? BeatThis.activations(x)
        heard.bpm = heard.activations.flatMap { BeatFit.grid($0, bpm: nil)?.bpm } ?? preciseTempo(x)
        // where in the song the preview is (only when Shazam heard the same song, not a remix of another one)
        if recognize, let m = await RoboShazam.songTime(of: x, sampleRate: BeatDetector.sampleRate),
           RoboShazam.same((m.title, m.artist), (title, artist)) {
            heard.songTime = m.at
        }
        return heard
    }

    /// The tempo from the beats found over the whole preview (a straight line through them), much finer than the
    /// tempo estimate alone; that one when the beats are too few. (Without the Beat This! model.)
    static func preciseTempo(_ x: [Float]) -> Double? {
        let rough = BeatDetector.tempo(x)
        let b = BeatDetector.beats(x)
        guard b.count >= 8, let rough else { return rough }
        let n = Double(b.count)
        let idx = (0..<b.count).map(Double.init)
        let mi = idx.reduce(0, +) / n, mt = b.reduce(0, +) / n
        var num = 0.0, den = 0.0
        for (i, t) in zip(idx, b) { num += (i - mi) * (t - mt); den += (i - mi) * (i - mi) }
        guard den > 0, num > 0 else { return rough }
        let bpm = 60 / (num / den)
        // the tracker kept to the same tempo (not a beat skipped or doubled along the way)
        return abs(log(bpm / rough)) < log(1.04) ? bpm : rough
    }

    /// The song map for a picked hit: Deezer's details, the preview read on the device (and deleted), the lyric
    /// timing from LRCLIB (words dropped right away). `step` says what it's doing (0 tempo and key, 1 parts).
    static func map(for picked: SongHit, step: @escaping @MainActor (Int) -> Void = { _ in }) async -> SongMap {
        await step(0)
        let hit = await SongSearch.details(picked)
        var heard = Heard()
        if let p = hit.preview, let file = await SongSearch.downloadPreview(p) {
            heard = await analyzePreview(file, title: hit.title, artist: hit.artist)
        }
        let tempo = RoboTempo.reconcile(deezer: hit.bpm, measured: heard.bpm)
        await step(1)
        let lyrics = await SongSearch.lyricTiming(hit)
        let map = SongMapSource.map(id: hit.id, title: hit.title, artist: hit.artist, duration: hit.duration,
                                    bpm: tempo.bpm, tempoGuessed: tempo.estimated, key: heard.key, lyrics: lyrics)
        return placed(map, heard: heard)
    }

    /// The map on the bar lines heard in the preview, when ShazamKit said where in the song the preview is and the
    /// tempo is sure (a 30 s piece only places the whole song's grid when the tempo is exact).
    static func placed(_ map: SongMap, heard: Heard) -> SongMap {
        guard let at = heard.songTime, let a = heard.activations, !map.guesses.tempo,
              let g = BeatFit.grid(a, bpm: map.bpm, beatsPerBar: map.beatsPerBar, refineTempo: false), g.hits >= 0.7
        else { return map }
        return SongMapSource.withGrid(map, bpm: map.bpm, barLine: at + g.barLine, sure: g.barSure >= 0.25, from: "preview",
                                     at: at + Double(a.beat.count) / BeatThis.fps / 2)
    }
}
