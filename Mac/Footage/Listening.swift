import AVFoundation
import SoundAnalysis

/// What is heard in a file: how loud it is, which sounds stand out, what is said, and the beat of a song. A model
/// can't hear, so everything it knows about the sound comes from here. All on this Mac.
enum Listening {
    struct Result: Sendable {
        var loudness: Double?
        var floor: Double?
        var sounds: [FootageFile.Sound] = []
        var noise: [String] = []
        /// Something here may be speech, worth transcribing.
        var voice = false
        var music = 0.0
        /// dBFS every 10 ms, for word edges.
        var levels: [Float] = []
    }

    /// What is worth telling about, and the plain word for it.
    static let special: [String: String] = [
        "shout": "shout", "yell": "shout", "battle_cry": "shout", "children_shouting": "shout", "screaming": "scream",
        "laughter": "laughter", "belly_laugh": "laughter", "giggling": "laughter", "chuckle_chortle": "laughter", "snicker": "laughter", "baby_laughter": "laughter",
        "applause": "applause", "clapping": "applause", "cheering": "cheering", "booing": "booing", "whistling": "whistling", "singing": "singing",
        "choir_singing": "singing", "yodeling": "singing", "rapping": "singing", "dog_bark": "dog", "dog_howl": "dog", "dog_bow_wow": "dog",
        "gunshot_gunfire": "bang", "fireworks": "fireworks", "firecracker": "bang", "boom": "bang", "air_horn": "horn", "car_horn": "horn", "bicycle_bell": "bell",
        "bell": "bell", "church_bell": "bell", "cowbell": "bell", "civil_defense_siren": "siren", "glass_clink": "glasses clink", "thump_thud": "thud", "slap_smack": "slap",
    ]
    /// What only makes the background.
    private static let background: [String: String] = [
        "wind": "wind", "wind_noise_microphone": "wind in the microphone", "wind_rustling_leaves": "leaves", "traffic_noise": "traffic", "car_passing_by": "cars", "engine": "engine",
        "bus": "bus", "truck": "truck", "motorcycle": "motorcycle", "train": "train", "subway_metro": "metro", "aircraft": "aircraft", "crowd": "crowd", "chatter": "people talking", "babble": "people talking",
        "person_running": "running steps", "person_walking": "steps", "person_shuffling": "steps", "breathing": "breathing", "rain": "rain", "water": "water", "ocean": "sea", "bird": "birds",
        "music": "music", "mechanical_fan": "fan", "air_conditioner": "air conditioner", "silence": "silence",
    ]

    static func listen(_ url: URL) async -> Result? {
        let asset = AVURLAsset(url: url)
        guard let track = await AudioPick.track(asset) else { return nil }
        return await Task.detached(priority: Footage.pace) { read(asset, track) }.value
    }

    private static func read(_ asset: AVAsset, _ track: AVAssetTrack) -> Result? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: AutoMixAnalyzer.floatStereo)
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var meter = LoudnessMeter(channels: 2)
        let ears = Ears(), mono = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)!
        let analyzer = SNAudioStreamAnalyzer(format: mono)
        if let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) {
            request.windowDuration = CMTime(value: 48_000, timescale: 48_000)
            request.overlapFactor = 0.75
            try? analyzer.add(request, withObserver: ears)
        }
        var frame: AVAudioFramePosition = 0, samples: [Float] = [], levels: [Float] = [], energy: Float = 0, count = 0
        while let sb = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            let n = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
            guard n >= 2 else { continue }
            if samples.count != n { samples = [Float](repeating: 0, count: n) }
            let ok = samples.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * 4, destination: $0.baseAddress!) == kCMBlockBufferNoErr }
            guard ok else { continue }
            meter.add(samples)
            let frames = n / 2
            guard let buf = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(frames)), let d = buf.floatChannelData?[0] else { continue }
            for f in 0..<frames {
                let v = (samples[2 * f] + samples[2 * f + 1]) * 0.5
                d[f] = v
                energy += v * v
                count += 1
                if count == 480 {
                    levels.append(10 * log10(max(energy / 480, 1e-10)))
                    (energy, count) = (0, 0)
                }
            }
            buf.frameLength = AVAudioFrameCount(frames)
            analyzer.analyze(buf, atAudioFramePosition: frame)
            frame += AVAudioFramePosition(frames)
        }
        analyzer.completeAnalysis()
        guard frame > 0 else { return nil }
        let windows = ears.windows
        var r = Result(loudness: meter.integrated(), levels: levels)
        let sorted = levels.sorted()
        if !sorted.isEmpty { r.floor = Double(sorted[sorted.count / 10]) }
        r.voice = windows.contains { w in ["speech", "shout", "yell", "whispering", "singing", "children_shouting"].contains { (w.sure[$0] ?? 0) > 0.12 } }
        r.music = windows.isEmpty ? 0 : Double(windows.filter { ($0.sure["music"] ?? 0) > 0.5 }.count) / Double(windows.count)
        r.sounds = events(windows, levels)
        var share: [String: Double] = [:]
        for w in windows { for (id, name) in background { share[name] = max(share[name] ?? 0, 0) + (w.sure[id] ?? 0) } }
        r.noise = share.map { ($0.key, $0.value / Double(max(1, windows.count))) }.filter { $0.1 > ($0.0 == "music" ? 0.5 : 0.2) }.sorted { $0.1 > $1.1 }.prefix(3).map(\.0)
        return r
    }

    /// Neighbouring windows with the same sound as one event, its edges pulled in to where it is really loud.
    static func events(_ windows: [Window], _ levels: [Float]) -> [FootageFile.Sound] {
        var out: [FootageFile.Sound] = [], open: [String: FootageFile.Sound] = [:]
        for w in windows {
            var here: [String: Double] = [:]
            for (id, name) in special { if let c = w.sure[id], c > 0.4 { here[name] = max(here[name] ?? 0, c) } }
            for (name, c) in here {
                if var o = open[name], w.from <= o.to + 0.3 {
                    o.to = w.to
                    o.sure = max(o.sure, c)
                    open[name] = o
                } else {
                    if let o = open[name] { out.append(o) }
                    open[name] = FootageFile.Sound(name: name, from: w.from, to: w.to, sure: c)
                }
            }
        }
        out += open.values
        return out.map { tight($0, levels) }.sorted { $0.from < $1.from }
    }

    private static func tight(_ s: FootageFile.Sound, _ levels: [Float]) -> FootageFile.Sound {
        let a = max(0, Int(s.from * 100)), b = min(levels.count, Int(s.to * 100))
        guard b - a > 30, let top = levels[a..<b].max() else { return s }
        // (12 dB under its loudest moment it is still a part of it)
        guard let first = (a..<b).first(where: { levels[$0] > top - 12 }), let last = (a..<b).last(where: { levels[$0] > top - 12 }) else { return s }
        var o = s
        o.from = max(s.from, Double(first) / 100 - 0.05)
        o.to = min(s.to, Double(last + 1) / 100 + 0.1)
        return o.to - o.from < 0.1 ? s : o
    }

    struct Window: Sendable { var from: Double, to: Double, sure: [String: Double] }

    private final class Ears: NSObject, SNResultsObserving, @unchecked Sendable {
        private let lock = NSLock()
        private var list: [Window] = []
        var windows: [Window] { lock.withLock { list.sorted { $0.from < $1.from } } }

        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let r = result as? SNClassificationResult else { return }
            let sure = Dictionary(r.classifications.filter { $0.confidence > 0.05 }.map { ($0.identifier, $0.confidence) }, uniquingKeysWith: { a, _ in a })
            let w = Window(from: r.timeRange.start.seconds, to: r.timeRange.end.seconds, sure: sure)
            lock.withLock { list.append(w) }
        }
    }

    /// What is said, straight from a file.
    static func words(_ url: URL, length: Double, language: String) async throws -> [Spoken.Word] {
        guard await AudioPick.track(AVURLAsset(url: url)) != nil else { return [] }
        let wav = FileManager.default.temporaryDirectory.appendingPathComponent("footage-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: wav) }
        try await Task.detached(priority: Footage.pace) {
            let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
            let file = try AVAudioFile(forWriting: wav, settings: format.settings)
            var written = 0, failed: Error?
            func write(_ x: ArraySlice<Float>) {
                guard failed == nil, !x.isEmpty, let buf = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count)) else { return }
                buf.frameLength = buf.frameCapacity
                x.withUnsafeBufferPointer { buf.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
                do { try file.write(from: buf) } catch { failed = error }
                written += x.count
            }
            // (every word has to be where it is said after three hours too, see `Aligning.read`)
            try await Aligning.read(url, rate: 16_000) { some, t in
                let hole = Int((t * 16_000).rounded()) - written
                if hole > 80, hole < 16_000 * 3600 { write([Float](repeating: 0, count: hole)[...]) }
                write(hole < -80 ? some.dropFirst(-hole) : some[...])
            }
            if let failed { throw failed }
            // (the model needs a second at least)
            if written < 24_000, let quiet = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(24_000 - written)) {
                quiet.frameLength = quiet.frameCapacity
                try file.write(from: quiet)
            }
        }.value
        var said = try await SpeechEngine.shared.transcribe(wav, duration: length, language: language)
        if language == "cs" { said = await SpellCheck.czech(said, keep: []) }
        return said.map { Spoken.Word(text: $0.text, from: $0.start, to: $0.end) }
    }

    /// The beat of a song and how loud each of its bars is.
    static func song(_ url: URL) async -> FootageFile.Song? {
        guard let x = await BeatDetector.samples(url), x.count > Int(BeatDetector.sampleRate * 6) else { return nil }
        return await Task.detached(priority: Footage.pace) {
            guard let a = try? BeatThis.activations(x), let g = BeatFit.grid(a, bpm: nil) else { return nil }
            let bar = 60 / g.bpm * 4, first = g.barLine - (g.barLine / bar).rounded(.down) * bar, rate = BeatDetector.sampleRate
            var bars: [Double] = [], t = first
            while (t + bar) * rate <= Double(x.count) {
                let r = Int(t * rate)..<Int((t + bar) * rate)
                bars.append(10 * log10(max(1e-9, Double(x[r].reduce(0) { $0 + $1 * $1 }) / Double(r.count))))
                t += bar
            }
            let top = bars.max() ?? 0
            return FootageFile.Song(bpm: g.bpm, bar: g.barLine, beats: 4, sure: g.hits * (0.5 + 0.5 * g.barSure), bars: bars.map { (($0 - top) * 10).rounded() / 10 }, firstBar: first)
        }.value
    }
}
