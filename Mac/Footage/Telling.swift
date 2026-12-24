import AVFoundation
import CoreML
@preconcurrency import FluidAudio

/// Hears who speaks when, on this Mac (`VoicesModel`). Which turns belong to one voice is decided by `VoiceSorting`.
enum Telling {
    /// The sound is heard in pieces of ten minutes: an hour of it takes the same half a gigabyte of memory as a minute,
    /// and the person can have the Mac for themselves in between. The voices are put together at the end.
    private static let piece = 600.0
    private static let rate = 16_000.0

    static func voices(_ url: URL, _ file: FootageFile) async throws -> FileVoices { try await Line.shared.run { try await hear(url, file) } }

    /// One file at a time.
    private actor Line {
        static let shared = Line()
        private var last: Task<Void, Never>?

        func run(_ body: @escaping @Sendable () async throws -> FileVoices) async throws -> FileVoices {
            let before = last
            let mine = Task { () throws -> FileVoices in
                await before?.value
                try Task.checkCancellation()
                return try await body()
            }
            last = Task { _ = try? await mine.value }
            return try await withTaskCancellationHandler { try await mine.value } onCancel: { mine.cancel() }
        }
    }

    private static func hear(_ url: URL, _ file: FootageFile) async throws -> FileVoices {
        let asset = AVURLAsset(url: url)
        guard !file.words.isEmpty, let track = await AudioPick.track(asset) else { return FileVoices() }
        let model = try manager()
        var breath = Breath(), heard: [VoiceSorting.Heard] = []
        // (a short rest goes with the piece before it)
        let pieces = max(1, Int(((file.length - piece / 3) / piece).rounded(.up)))
        for k in 0..<pieces {
            let from = Double(k) * piece
            let part = try sound(asset, track, from: from, length: k == pieces - 1 ? nil : piece)
            heard += try await turns(model, part, from: from)
            await breath.take()
        }
        return VoiceSorting.sort(spoken(heard, file.words))
    }

    /// Every piece is read by its own reader: a reader that goes through hours and resamples may give some samples more
    /// than it should, and the times would run away from the words.
    private static func sound(_ asset: AVAsset, _ track: AVAssetTrack, from: Double, length: Double?) throws -> [Float] {
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: Transcriber.monoSettings)
        reader.add(out)
        let start = CMTime(seconds: from, preferredTimescale: 48_000)
        let long = length.map { CMTime(seconds: $0, preferredTimescale: 48_000) } ?? .positiveInfinity
        reader.timeRange = CMTimeRange(start: start, duration: long)
        guard reader.startReading() else { throw reader.error ?? EditError("the sound can't be read") }
        defer { reader.cancelReading() }
        var sound: [Float] = []
        sound.reserveCapacity(Int((length ?? piece) * rate))
        while let b = out.copyNextSampleBuffer() { add(b, to: &sound) }
        if reader.status == .failed { throw reader.error ?? EditError("the sound can't be read") }
        return sound
    }

    private static func add(_ b: CMSampleBuffer, to sound: inout [Float]) {
        guard let d = CMSampleBufferGetDataBuffer(b) else { return }
        let n = CMBlockBufferGetDataLength(d) / MemoryLayout<Float>.size, was = sound.count
        sound.append(contentsOf: repeatElement(0, count: n))
        sound.withUnsafeMutableBytes { m in _ = CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: n * 4, destination: m.baseAddress! + was * 4) }
    }

    /// Laughter, music and a door are nobody's words.
    static func spoken(_ heard: [VoiceSorting.Heard], _ words: [Spoken.Word]) -> [VoiceSorting.Heard] {
        var start = 0
        return heard.sorted { $0.from < $1.from }.filter { h in
            while start < words.count, words[start].to < h.from - 30 { start += 1 }
            var said = 0.0
            for w in words[start...] {
                if w.from > h.to { break }
                said += max(0, min(w.to, h.to) - max(w.from, h.from))
            }
            return said > 0.3 * h.length
        }
    }

    /// The turns of a piece, each with a print of its own sound.
    private static func turns(_ m: OfflineDiarizerManager, _ sound: [Float], from: Double) async throws -> [VoiceSorting.Heard] {
        let length = Double(sound.count) / rate
        guard length > 0.5 else { return [] }
        let source = ArrayAudioSampleSource(samples: sound)
        let found: [TimedSpeakerSegment]
        do { found = try await m.process(audioSource: source, audioLoadingSeconds: 0).segments } catch OfflineDiarizationError.noSpeechDetected { return [] }
        try Task.checkCancellation()
        let spans: [Range<Double>] = found.compactMap { s in
            let a = max(0, Double(s.startTimeSeconds)), b = min(length, Double(s.endTimeSeconds))
            return b - a > 0.08 ? a..<b : nil
        }
        guard !spans.isEmpty else { return [] }
        let prints = try await m.embedSpans(audioSource: source, spans: spans)
        return zip(spans, prints).map { .init(from: from + $0.lowerBound, to: from + $0.upperBound, print: $1) }
    }

    // MARK: The model

    private struct Numbers: Decodable {
        struct Tensor: Decodable { var data_base64: String }
        var tensors: [String: Tensor]
    }

    /// Opened from the folder it was downloaded to: the library itself would go and download it.
    private static func manager() throws -> OfflineDiarizerManager {
        guard VoicesModel.isHere else { throw EditError("the model that tells voices apart isn't on this Mac") }
        let folder = VoicesModel.folder
        func open(_ name: String, _ on: MLComputeUnits) throws -> MLModel {
            let c = MLModelConfiguration()
            c.computeUnits = on
            return try MLModel(contentsOf: folder.appendingPathComponent(name + ".mlmodelc"), configuration: c)
        }
        let n = try JSONDecoder().decode(Numbers.self, from: Data(contentsOf: folder.appendingPathComponent("plda-parameters.json")))
        guard let psi = n.tensors["psi"].flatMap({ Data(base64Encoded: $0.data_base64, options: .ignoreUnknownCharacters) }) else { throw EditError("the model that tells voices apart is damaged") }
        let models = OfflineDiarizerModels(segmentationModel: try open("Segmentation", .cpuAndNeuralEngine), fbankModel: try open("FBank", .cpuOnly),
                                           embeddingModel: try open("Embedding", .cpuAndNeuralEngine), pldaRhoModel: try open("PldaRho", .cpuAndNeuralEngine),
                                           pldaPsi: psi.withUnsafeBytes { $0.bindMemory(to: Float.self).map(Double.init) }, compilationDuration: 0)
        var c = OfflineDiarizerConfig()
        c.segmentation.batchSize = 8
        // short questions count, and who talks over whom is told
        c.embedding.minSegmentDurationSeconds = 0.1
        c.postProcessing.exclusiveSegments = false
        c.postProcessing.minGapDurationSeconds = 0
        let m = OfflineDiarizerManager(config: c)
        m.initialize(models: models)
        return m
    }
}
