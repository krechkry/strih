import Accelerate
import CoreML
import Foundation

// MARK: Beat This! on the device: where the beats and the bar lines are, from the sound
//
// Beat This! (CPJKU, JKU Linz, 2024, MIT licence for code and weights) is the best open beat and downbeat tracker.
// Its small model (2 M parameters) is converted to Core ML by `bench/beatthis/convert.py` and ships in the app
// (`Models/BeatThis/BeatThis.mlmodelc`, 5 MB). Here: its input (a log mel spectrogram made exactly like
// torchaudio's, checked by a test against `shared/beatthis/mel_fixture.json`), running it in 30 s pieces like the
// original does, and fitting a straight grid (the song's BPM) to what it hears. The sound itself never leaves this
// function and is never kept.

enum BeatThis {
    static let sampleRate = 22050.0
    static let nFFT = 1024
    static let hop = 441
    /// Frames a second (22 050 / 441).
    static let fps = 50.0
    static let mels = 128
    /// The model's piece: 1 500 frames (30 s); 6 frames on each side are thrown away (the model wasn't trained on
    /// its edges), so pieces overlap by 6.
    static let chunk = 1500
    static let border = 6

    /// Beat and downbeat logits (above 0: more likely than not), one per frame (20 ms).
    struct Activations: Equatable {
        var beat: [Float]
        var downbeat: [Float]
        var frames: Int { beat.count }
    }

    enum Failure: Error { case noModel, model(String) }

    // MARK: The spectrogram (like torchaudio MelSpectrogram: Hann, centered with reflection, magnitude, Slaney mel,
    // normalized by the window, then log(1 + 1000 x))

    /// Periodic Hann window (torch.hann_window).
    static let window: [Float] = (0..<nFFT).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(nFFT))) }

    /// Slaney mel triangles, 30 Hz to 11 kHz, 513 FFT bins x 128 bands (torchaudio melscale_fbanks, norm None).
    static let filterbank: [Float] = {
        func hzToMel(_ f: Double) -> Double {
            let fsp = 200.0 / 3, minLogHz = 1000.0, minLogMel = minLogHz / fsp, step = log(6.4) / 27
            return f >= minLogHz ? minLogMel + log(f / minLogHz) / step : f / fsp
        }
        func melToHz(_ m: Double) -> Double {
            let fsp = 200.0 / 3, minLogHz = 1000.0, minLogMel = minLogHz / fsp, step = log(6.4) / 27
            return m >= minLogMel ? minLogHz * exp(step * (m - minLogMel)) : fsp * m
        }
        let bins = nFFT / 2 + 1
        let lo = hzToMel(30), hi = hzToMel(11000)
        let pts = (0..<(mels + 2)).map { melToHz(lo + (hi - lo) * Double($0) / Double(mels + 1)) }
        var fb = [Float](repeating: 0, count: bins * mels)
        for k in 0..<bins {
            let f = sampleRate / 2 * Double(k) / Double(bins - 1)
            for m in 0..<mels {
                let down = (f - pts[m]) / (pts[m + 1] - pts[m])
                let up = (pts[m + 2] - f) / (pts[m + 2] - pts[m + 1])
                fb[k * mels + m] = Float(max(0, min(down, up)))
            }
        }
        return fb
    }()

    /// Mono samples at 22 050 Hz to frames x 128 (row after row).
    static func melSpectrogram(_ x: [Float]) -> [Float] {
        let n = nFFT, half = n / 2, bins = half + 1
        guard x.count > half + 1 else { return [] }
        // reflect half a window on both sides
        var padded = [Float](repeating: 0, count: x.count + n)
        for i in 0..<half { padded[i] = x[half - i] }
        for i in 0..<x.count { padded[half + i] = x[i] }
        for i in 0..<half { padded[half + x.count + i] = x[x.count - 2 - i] }
        let frames = 1 + x.count / hop
        let log2n = vDSP_Length(10)
        guard let setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2)) else { return [] }
        defer { vDSP_destroy_fftsetup(setup) }
        // normalized = "frame_length": torch.stft(normalized: true), divided by the square root of the frame length;
        // vDSP's real FFT is 2x the plain DFT
        let scale = 1 / (2 * Float(Double(n).squareRoot()))

        var out = [Float](repeating: 0, count: frames * mels)
        let block = 512
        var mags = [Float](repeating: 0, count: block * bins)
        var frame = [Float](repeating: 0, count: n)
        var re = [Float](repeating: 0, count: half), im = [Float](repeating: 0, count: half)
        var start = 0
        while start < frames {
            let count = min(block, frames - start)
            for f in 0..<count {
                let s = (start + f) * hop
                padded.withUnsafeBufferPointer { p in vDSP_vmul(p.baseAddress! + s, 1, window, 1, &frame, 1, vDSP_Length(n)) }
                re.withUnsafeMutableBufferPointer { rp in
                    im.withUnsafeMutableBufferPointer { ip in
                        var split = DSPSplitComplex(realp: rp.baseAddress!, imagp: ip.baseAddress!)
                        frame.withUnsafeBufferPointer { fp in
                            fp.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) {
                                vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half))
                            }
                        }
                        vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                    }
                }
                let row = f * bins
                mags[row] = abs(re[0]) * scale
                mags[row + half] = abs(im[0]) * scale
                for k in 1..<half { mags[row + k] = (re[k] * re[k] + im[k] * im[k]).squareRoot() * scale }
            }
            out.withUnsafeMutableBufferPointer { o in
                vDSP_mmul(mags, 1, filterbank, 1, o.baseAddress! + start * mels, 1,
                          vDSP_Length(count), vDSP_Length(mels), vDSP_Length(bins))
            }
            start += count
        }
        for i in 0..<out.count { out[i] = log1p(1000 * out[i]) }
        return out
    }

    // MARK: The model

    private static let lock = NSLock()
    nonisolated(unsafe) private static var loaded: MLModel?

    /// The model from the app (or a given folder, for the Mac measurement tool).
    static func model(_ url: URL? = nil) throws -> MLModel {
        lock.lock()
        defer { lock.unlock() }
        if let loaded { return loaded }
        guard let url = url ?? Bundle.bombocut.url(forResource: "BeatThis", withExtension: nil)?
            .appendingPathComponent("BeatThis.mlmodelc") else { throw Failure.noModel }
        let config = MLModelConfiguration()
        config.computeUnits = .all
        do {
            let m = try MLModel(contentsOf: url, configuration: config)
            loaded = m
            return m
        } catch { throw Failure.model(error.localizedDescription) }
    }

    /// Frees the model (after a listen, the editor gets its memory back).
    static func unload() {
        lock.lock()
        loaded = nil
        lock.unlock()
    }

    /// Where the model's 30 s pieces start (in frames, the first one before 0), like beat_this split_piece.
    static func pieceStarts(frames: Int) -> [Int] {
        var starts = Array(stride(from: -border, to: frames - border, by: chunk - 2 * border))
        if frames > chunk - 2 * border, !starts.isEmpty { starts[starts.count - 1] = frames - (chunk - border) }
        return starts
    }

    /// Beat and downbeat logits of mono 22 050 Hz samples.
    static func activations(_ x: [Float], modelURL: URL? = nil) throws -> Activations {
        let spect = melSpectrogram(x)
        return try activations(spectrogram: spect, model: try model(modelURL))
    }

    static func activations(spectrogram spect: [Float], model: MLModel) throws -> Activations {
        let frames = spect.count / mels
        var beat = [Float](repeating: -1000, count: frames), down = beat
        var filled = [Bool](repeating: false, count: frames)
        let input = try MLMultiArray(shape: [1, NSNumber(value: chunk), NSNumber(value: mels)], dataType: .float32)
        for start in pieceStarts(frames: frames) {
            let p = input.dataPointer.assumingMemoryBound(to: Float.self)
            p.initialize(repeating: 0, count: chunk * mels)
            let from = max(0, start), to = min(frames, start + chunk)
            if to > from {
                spect.withUnsafeBufferPointer { s in
                    (p + (from - start) * mels).update(from: s.baseAddress! + from * mels, count: (to - from) * mels)
                }
            }
            let out = try model.prediction(from: MLDictionaryFeatureProvider(dictionary: ["spect": input]))
            guard let b = out.featureValue(for: "beat")?.multiArrayValue,
                  let d = out.featureValue(for: "downbeat")?.multiArrayValue else { throw Failure.model("no output") }
            // the first piece wins where pieces overlap (beat_this "keep_first")
            for i in border..<(chunk - border) {
                let f = start + i
                guard f >= 0, f < frames, !filled[f] else { continue }
                beat[f] = b[i].floatValue
                down[f] = d[i].floatValue
                filled[f] = true
            }
        }
        return Activations(beat: beat, downbeat: down)
    }

    /// Frames that are peaks (the highest within 70 ms) and more likely than not, close doubles merged
    /// (beat_this "minimal" postprocessing).
    static func peaks(_ logits: [Float]) -> [Int] {
        var out: [Int] = []
        for i in 0..<logits.count where logits[i] > 0 {
            let lo = max(0, i - 3), hi = min(logits.count - 1, i + 3)
            var isMax = true
            for k in lo...hi where logits[k] > logits[i] { isMax = false; break }
            guard isMax else { continue }
            if let last = out.last, i - last <= 1 { continue }
            out.append(i)
        }
        return out
    }
}

// MARK: A straight grid through what the model heard

/// Fits the song's grid (steady tempo, 4/4) to the beats and bar lines the model found.
enum BeatFit {
    struct Grid: Equatable {
        /// Tempo, refined from the beats (the known BPM when there were too few).
        var bpm: Double
        /// A bar line (seconds into the analysed sound; any one, the grid runs both ways).
        var barLine: Double
        /// How many of the grid's beats the model heard as beats (0 to 1).
        var hits: Double
        /// How clear the bar line was (0: no idea, 1: sure).
        var barSure: Double
    }

    /// The grid through the beat and downbeat activations. `bpm`: the known tempo (Deezer) or nil to measure it.
    /// `refineTempo`: let the beats nudge the tempo (a whole song: a 0.1 BPM error is a quarter second at the end).
    static func grid(_ a: BeatThis.Activations, bpm known: Double?, beatsPerBar: Int = 4, refineTempo: Bool = true) -> Grid? {
        let fps = BeatThis.fps
        let peaks = BeatThis.peaks(a.beat).map { Double($0) / fps }
        guard peaks.count >= 6 else { return nil }
        // tempo: the known one (in the 70 to 180 range), else the typical spacing of the beats (the mean of the
        // gaps near the median one: the frames are 20 ms, one gap alone is too rough)
        var bpm: Double
        if let known, known > 0 {
            bpm = known
        } else {
            let gaps = zip(peaks.dropFirst(), peaks).map { $0 - $1 }.filter { $0 > 0.25 && $0 < 1.5 }.sorted()
            guard !gaps.isEmpty else { return nil }
            let mid = gaps[gaps.count / 2]
            let near = gaps.filter { abs($0 - mid) < 0.1 * mid }
            bpm = 60 / (near.reduce(0, +) / Double(near.count))
        }
        while bpm < 70 { bpm *= 2 }
        while bpm > 180 { bpm /= 2 }
        // probabilities, softened over 3 frames (a beat between two frames counts on both)
        func soft(_ l: [Float]) -> [Double] {
            let p = l.map { 1 / (1 + exp(-Double($0))) }
            return p.indices.map { i in
                0.5 * p[i] + 0.25 * p[max(0, i - 1)] + 0.25 * p[min(p.count - 1, i + 1)]
            }
        }
        let prob = soft(a.beat)

        // phase: the offset where the grid's beats collect the most beat probability (5 ms steps)
        func sample(_ p: [Double], _ t: Double) -> Double {
            let f = t * fps, i = Int(f.rounded(.down))
            guard i >= 0, i + 1 < p.count else { return 0 }
            let w = f - Double(i)
            return p[i] * (1 - w) + p[i + 1] * w
        }
        func score(_ phase: Double, _ period: Double) -> Double {
            var s = 0.0, t = phase
            let end = Double(prob.count) / fps
            while t < end {
                s += sample(prob, t)
                t += period
            }
            return s
        }
        var period = 60 / bpm
        func bestPhase(_ period: Double, step: Double) -> (phase: Double, score: Double) {
            var best = (0.0, -1.0)
            for p in stride(from: 0.0, to: period, by: step) {
                let s = score(p, period)
                if s > best.1 { best = (p, s) }
            }
            return best
        }
        // a whole song: the tempo within 1.5 % of the known one that collects the most (0.05 % steps), since 0.3 %
        // off is already half a beat apart at the end of a 3 minute song
        if refineTempo, Double(prob.count) / fps > 60 {
            var best = (period, -1.0)
            for i in -30...30 {
                let p = period / (1 + Double(i) * 0.0005)
                let s = bestPhase(p, step: 0.01).score
                if s > best.1 { best = (p, s) }
            }
            period = best.0
        }
        var phase = bestPhase(period, step: 0.005).phase

        // tempo and phase together: a straight line through the beats near the grid
        if refineTempo {
            for _ in 0..<2 {
                var idx: [Double] = [], ts: [Double] = []
                for t in peaks {
                    let k = ((t - phase) / period).rounded()
                    if abs(t - (phase + k * period)) < 0.07 { idx.append(k); ts.append(t) }
                }
                guard idx.count >= 8 else { break }
                let n = Double(idx.count), mi = idx.reduce(0, +) / n, mt = ts.reduce(0, +) / n
                var num = 0.0, den = 0.0
                for (k, t) in zip(idx, ts) { num += (k - mi) * (t - mt); den += (k - mi) * (k - mi) }
                guard den > 0, num > 0 else { break }
                let p = num / den
                // a straight line can't move far from the known tempo (a skipped beat would)
                guard abs(log(p / period)) < log(1.02) else { break }
                period = p
                phase = mt - mi * period
                phase -= (phase / period).rounded(.down) * period
            }
        }
        bpm = 60 / period

        // how many grid beats are heard as beats
        var on = 0, all = 0
        var t = phase
        let end = Double(prob.count) / fps
        while t < end {
            all += 1
            if peaks.contains(where: { abs($0 - t) < 0.07 }) { on += 1 }
            t += period
        }

        // the bar line: which of the beats in a bar collects the most downbeat probability
        let dprob = soft(a.downbeat)
        var sums = [Double](repeating: 0, count: beatsPerBar)
        t = phase
        var k = 0
        while t < end {
            sums[k % beatsPerBar] += max(sample(dprob, t - 1 / fps), sample(dprob, t), sample(dprob, t + 1 / fps))
            t += period
            k += 1
        }
        let best = sums.indices.max { sums[$0] < sums[$1] } ?? 0
        let total = sums.reduce(0, +)
        let sorted = sums.sorted(by: >)
        let sure = total > 0 && sorted.count > 1 ? min(1, max(0, (sorted[0] - sorted[1]) / max(sorted[0], 1e-9))) : 0
        return Grid(bpm: bpm, barLine: phase + Double(best) * period, hits: all > 0 ? Double(on) / Double(all) : 0,
                    barSure: sure)
    }
}
