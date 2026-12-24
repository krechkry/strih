import Accelerate
import AVFoundation
import SoundAnalysis

/// What a whole sound is like: which of the three hundred sounds the system knows it could be, and its shape (where it is
/// loudest, whether it rises or falls, how low it is). `Footage` listens for what stands out in what was filmed, this is
/// for telling downloaded sounds apart: a whoosh from a click from a song. A tenth of a second a file, on this Mac.
struct Ear: Codable, Equatable, Sendable {
    /// Goes up when it listens in another way: what was heard before is heard again.
    static let version = 1

    var version = Ear.version
    var length = 0.0
    /// Kinds of sound by the system's names: at the surest moment, and on average.
    var top: [String: Double] = [:], mean: [String: Double] = [:]
    /// From where it begins to be heard to where it ends (seconds), and where in it the loudest moment is (0 to 1).
    var heard = 0.0, peak = 0.0
    /// How much its loudness changes (dB), how many times it strikes.
    var sway = 0.0, hits = 0
    /// Where the middle of its spectrum is (Hz), how much of it is under 160 Hz (0 to 1), and how its end differs from its
    /// beginning (2: an octave higher).
    var pitch = 0.0, low = 0.0, bend = 1.0
    /// How close to a plain hiss it is (dB: -3 noise, -30 a clean tone).
    var hiss = -60.0
    /// Written in the file by who made it.
    var title: String?, artist: String?

    func at(_ names: String...) -> Double { names.map { top[$0] ?? 0 }.max() ?? 0 }
    func mostly(_ names: String...) -> Double { names.map { mean[$0] ?? 0 }.max() ?? 0 }

    private final class Hearing: NSObject, SNResultsObserving {
        var windows: [[String: Double]] = []
        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let r = result as? SNClassificationResult else { return }
            windows.append(Dictionary(r.classifications.filter { $0.confidence > 0.02 }.map { ($0.identifier, $0.confidence) }) { a, _ in a })
        }
    }

    private static let rate = 48_000.0, window = 3.0

    static func listen(_ url: URL) async throws -> Ear {
        let asset = AVURLAsset(url: url)
        guard let track = try await asset.loadTracks(withMediaType: .audio).first else { throw EditError("there is no sound in it") }
        var e = Ear()
        e.length = try await asset.load(.duration).seconds
        guard e.length.isFinite, e.length > 0 else { throw EditError("it is empty") }
        for m in (try? await asset.load(.metadata)) ?? [] {
            guard let k = m.commonKey, k == .commonKeyTitle || k == .commonKeyArtist, let t = try? await m.load(.stringValue)?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { continue }
            if k == .commonKeyTitle { e.title = e.title ?? t } else { e.artist = e.artist ?? t }
        }
        // (three parts of a song say as much as all of it)
        var parts: [[Float]] = []
        if e.length > 66 { for a in [0.15, 0.5, 0.8] { parts.append(try samples(asset, track, from: a * e.length, for: 20)) } } else { parts = [try samples(asset, track, from: 0, for: nil)] }
        guard parts.contains(where: { !$0.isEmpty }) else { throw EditError("its sound can't be read") }
        e.classify(parts)
        e.shape(parts)
        return e
    }

    private static func samples(_ asset: AVAsset, _ track: AVAssetTrack, from: Double, for long: Double?) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        let o = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(o) else { throw EditError("its sound can't be read") }
        reader.add(o)
        if let long { reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), duration: CMTime(seconds: long, preferredTimescale: 600)) }
        guard reader.startReading() else { throw reader.error ?? EditError("its sound can't be read") }
        var out: [Float] = []
        while let b = o.copyNextSampleBuffer() {
            guard let d = CMSampleBufferGetDataBuffer(b) else { continue }
            let n = CMBlockBufferGetDataLength(d), was = out.count
            out.append(contentsOf: repeatElement(0, count: n / 4))
            _ = out.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n / 4 * 4, destination: $0.baseAddress! + was * 4) }
        }
        return out
    }

    private mutating func classify(_ parts: [[Float]]) {
        guard let request = try? SNClassifySoundRequest(classifierIdentifier: .version1), let format = AVAudioFormat(standardFormatWithSampleRate: Self.rate, channels: 1) else { return }
        request.windowDuration = CMTime(seconds: Self.window, preferredTimescale: 48_000)
        request.overlapFactor = 0.5
        let ears = Hearing(), analyzer = SNAudioStreamAnalyzer(format: format)
        guard (try? analyzer.add(request, withObserver: ears)) != nil else { return }
        // (as loud as any other, and a short one with silence around it, so that it fits a window)
        var loud: Float = 0
        for p in parts { var m: Float = 0; vDSP_maxmgv(p, 1, &m, vDSP_Length(p.count)); loud = max(loud, m) }
        guard loud > 0.0001 else { return }
        var gain = 0.7 / loud, all: [Float] = []
        let whole = Int(Self.window * Self.rate) + 4800
        for p in parts {
            var q = [Float](repeating: 0, count: p.count)
            vDSP_vsmul(p, 1, &gain, &q, 1, vDSP_Length(p.count))
            let free = max(0, whole - q.count)
            all += [Float](repeating: 0, count: free / 3) + q + [Float](repeating: 0, count: free - free / 3)
        }
        all += [Float](repeating: 0, count: Int(Self.window * Self.rate / 2))
        guard let b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(all.count)), let d = b.floatChannelData?[0] else { return }
        all.withUnsafeBufferPointer { d.update(from: $0.baseAddress!, count: all.count) }
        b.frameLength = AVAudioFrameCount(all.count)
        analyzer.analyze(b, atAudioFramePosition: 0)
        analyzer.completeAnalysis()
        let n = Double(max(1, ears.windows.count))
        for w in ears.windows { for (k, v) in w { top[k] = max(top[k] ?? 0, v); mean[k, default: 0] += v / n } }
        top = top.filter { $0.value > 0.08 }.mapValues { ($0 * 1000).rounded() / 1000 }
        mean = mean.filter { top[$0.key] != nil }.mapValues { ($0 * 1000).rounded() / 1000 }
    }

    private mutating func shape(_ parts: [[Float]]) {
        let hop = 480
        var level: [Float] = []
        for p in parts {
            p.withUnsafeBufferPointer { b in
                for k in stride(from: 0, to: b.count - hop + 1, by: hop) {
                    var r: Float = 0
                    vDSP_rmsqv(b.baseAddress! + k, 1, &r, vDSP_Length(hop))
                    level.append(20 * log10(max(r, 1e-6)))
                }
            }
        }
        guard let loudest = level.max(), let first = level.firstIndex(where: { $0 > loudest - 30 }), let last = level.lastIndex(where: { $0 > loudest - 30 }) else { return }
        let step = Double(hop) / Self.rate, core = level[first...last]
        heard = parts.count > 1 ? length : Double(core.count) * step
        // (in small steps: the older compiler of the build machine gives up on long ones)
        let top: Int = (level.firstIndex(of: loudest) ?? first) - first
        peak = Double(top) / Double(max(1, core.count - 1))
        let count = Float(core.count)
        let middle: Float = core.reduce(0, +) / count
        var off: Float = 0
        for v in core { let d: Float = v - middle; off += d * d }
        sway = Double((off / count).squareRoot())
        var strike = -100
        for k in level.indices.dropFirst(3) where level[k] > loudest - 22 && k - strike > 7 {
            let before: Float = level[max(0, k - 4)..<k].min() ?? 0
            if level[k] - before > 8 { hits += 1; strike = k }
        }

        let size = 2048, half = size / 2
        guard let fft = vDSP_create_fftsetup(11, FFTRadix(kFFTRadix2)) else { return }
        defer { vDSP_destroy_fftsetup(fft) }
        var hann = [Float](repeating: 0, count: size)
        vDSP_hann_window(&hann, vDSP_Length(size), Int32(vDSP_HANN_NORM))
        var all = parts.flatMap { $0 }
        if all.count < size { all += [Float](repeating: 0, count: size - all.count) }
        var frames: [(power: Double, pitch: Double, low: Double, hiss: Double)] = []
        let hz = Self.rate / Double(size), from = Int(100 / hz), to = Int(8000 / hz)
        for start in stride(from: 0, to: all.count - size + 1, by: max(half, all.count / 400)) {
            var f = [Float](repeating: 0, count: size), re = [Float](repeating: 0, count: half), im = re, power = re
            all.withUnsafeBufferPointer { vDSP_vmul($0.baseAddress! + start, 1, hann, 1, &f, 1, vDSP_Length(size)) }
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { i in
                    var s = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    f.withUnsafeBytes { vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &s, 1, vDSP_Length(half)) }
                    vDSP_fft_zrip(fft, &s, 1, 11, FFTDirection(FFT_FORWARD))
                    vDSP_zvmags(&s, 1, &power, 1, vDSP_Length(half))
                }
            }
            power[0] = 0
            var sum = 0.0, middle = 0.0, under = 0.0, logs = 0.0, band = 0.0
            for k in 1..<half {
                let p = Double(power[k]), at = Double(k) * hz
                sum += p
                middle += p * at
                if at < 160 { under += p }
                if k >= from, k < to { logs += log(p + 1e-9); band += p + 1e-9 }
            }
            guard sum > 1e-7 else { continue }
            let n = Double(to - from), even: Double = exp(logs / n), usual: Double = band / n
            let noise: Double = 10 * log10(even / usual)
            frames.append((power: sum, pitch: middle / sum, low: under / sum, hiss: noise))
        }
        guard let most = frames.map(\.power).max() else { return }
        var sum = 0.0, high = 0.0, under = 0.0, noise = 0.0
        for f in frames {
            sum += f.power
            high += f.pitch * f.power
            under += f.low * f.power
            noise += f.hiss * f.power
        }
        (pitch, low, hiss) = (high / sum, under / sum, noise / sum)
        let loud = frames.filter { $0.power > most / 316 }, third = max(1, loud.count / 3)
        var a = 0.0, b = 0.0
        for f in loud.prefix(third) { a += f.pitch }
        for f in loud.suffix(third) { b += f.pitch }
        bend = b / max(1, a)
    }

    // MARK: Kept

    private static var folder: URL { Footage.store.appendingPathComponent("ears", isDirectory: true) }

    /// What was heard before, or now. A file has the same print wherever it lies.
    static func of(_ url: URL) async throws -> Ear {
        let kept = folder.appendingPathComponent(try Footage.key(url) + ".json")
        if let d = try? Data(contentsOf: kept), let e = try? JSONDecoder().decode(Ear.self, from: d), e.version == version { return e }
        let e = try await listen(url)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(e).write(to: kept, options: .atomic)
        return e
    }
}
