import AVFoundation
import Foundation

// The mix of a podcast with more microphones: each of them is one sound, however many pieces the cutting made of it.

extension Project {
    /// A microphone (or a camera that is heard) and all its pieces on the timeline.
    struct Ear { var id: UUID, file: String, name: String, pieces: [AudioItem] }

    var ears: [Ear] {
        guard isRigged else { return [] }
        let names = Dictionary(rig!.parts.map { ($0.file, $0.name) }, uniquingKeysWith: { a, _ in a })
        let mine = audio.filter { names[$0.file] != nil && !$0.isOff && $0.volume > 0.001 }
        return Dictionary(grouping: mine, by: \.file).map { f, some in Ear(id: .made(from: f, "mix"), file: f, name: names[f]!, pieces: some.sorted { $0.start < $1.start }) }.sorted { $0.file < $1.file }
    }
    /// Everything else that plays, one by one.
    var mixInputs: [AutoMixAnalyzer.Input] {
        guard isRigged else { return AutoMixAnalyzer.inputs(self) }
        let files = Set(rig!.parts.map(\.file))
        var q = self
        q.audio.removeAll { files.contains($0.file) }
        return AutoMixAnalyzer.inputs(q)
    }
    /// All pieces of a microphone as loud as the mix says.
    mutating func level(ears volumes: [UUID: Double]) {
        for e in ears { if let v = volumes[e.id] { for k in audio.indices where audio[k].file == e.file && audio[k].volume > 0.001 { audio[k].volume = v } } }
    }
}

extension Mixing {
    /// How loud a voice is in a recording of hours: a quarter of an hour from all over it says it.
    static func measure(_ e: Project.Ear, in p: Project) async -> AutoMixSource? {
        guard let first = e.pieces.first, let last = e.pieces.last else { return nil }
        let url = SpeechCleanup.readyURL(first) ?? Paths.mediaURL(e.file)
        let a = e.pieces.map(\.inPoint).min() ?? 0, b = e.pieces.map { $0.inPoint + $0.duration * $0.speed }.max() ?? 0
        let key = "\(url.path) \(Int(a / 60)) \(Int(b / 60))"
        var m = levels[key]
        if m == nil { m = await Task.detached(priority: .userInitiated) { await loud(url, a, b) }.value; levels[key] = m }
        guard let m else { return nil }
        // where somebody talks matters only where music plays under it
        let music = p.mixInputs.filter { !$0.isClip }.map { TimeSpan(start: $0.timelineStart, end: $0.timelineEnd) }
        var speech: [TimeSpan] = []
        if !music.isEmpty {
            let said = p.captions?.cues.map { TimeSpan(start: $0.start, end: $0.end) } ?? []
            speech = AutoMixPlan.merge((said.isEmpty ? e.pieces.map { TimeSpan(start: $0.start, end: $0.end) } : said).filter { x in music.contains { x.start < $0.end && x.end > $0.start } }, gap: 0.8)
        }
        return AutoMixSource(id: e.id, isClip: false, name: e.name, guessed: .dialogue, category: .dialogue, lufs: m.lufs, speechLUFS: m.lufs, peakLUFS: m.peak,
                             span: TimeSpan(start: first.start, end: last.end), speech: speech, before: 1)
    }
    struct Level: Sendable { var lufs: Double?, peak: Double? }
    private static var levels: [String: Level] = [:]

    private nonisolated static func loud(_ url: URL, _ a: Double, _ b: Double) async -> Level? {
        let asset = AVURLAsset(url: url)
        guard b > a, let track = await AudioPick.track(asset) else { return nil }
        let window = 30.0, most = 30, n = (b - a) > window * Double(most) ? most : 1
        var meter = LoudnessMeter(channels: 2)
        for k in 0..<n {
            let from = n == 1 ? a : a + (b - a - window) * Double(k) / Double(n - 1), to = n == 1 ? b : from + window
            guard let r = try? AVAssetReader(asset: asset) else { return nil }
            r.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000), end: CMTime(seconds: to, preferredTimescale: 48_000))
            let o = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                                                                            AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false])
            r.add(o)
            guard r.startReading() else { return nil }
            while let s = o.copyNextSampleBuffer() {
                guard let d = CMSampleBufferGetDataBuffer(s) else { continue }
                var some = [Float](repeating: 0, count: CMBlockBufferGetDataLength(d) / 4)
                CMBlockBufferCopyDataBytes(d, atOffset: 0, dataLength: some.count * 4, destination: &some)
                meter.add(some)
            }
        }
        return Level(lufs: meter.integrated(), peak: meter.momentaryMax())
    }
}
