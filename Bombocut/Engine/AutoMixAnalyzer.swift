import AVFoundation
import CoreMedia
import SoundAnalysis

/// Auto Mix's ears: decodes the used part of every sound, runs Apple's on-device sound classifier over it
/// (speech / music, about one window a second) and measures its loudness. Nothing leaves the phone.
enum AutoMixAnalyzer {
    struct Input: Sendable {
        let id: UUID
        let isClip: Bool
        let name: String
        let url: URL
        let sourceStart: Double
        let sourceEnd: Double
        let timelineStart: Double
        let timelineEnd: Double
        let voiceover: Bool
        let volume: Double
    }

    /// Every sound in the project that plays: the clips' own sound and the sound items (muted and switched off
    /// ones are left alone).
    static func inputs(_ p: Project) -> [Input] {
        var out: [Input] = []
        let starts = p.clipStarts
        for (i, c) in p.clips.enumerated() where c.volume > 0.001 && !c.isOff && !c.still && c.outPoint - c.inPoint > 0.05 {
            let url = SpeechCleanup.readyURL(c) ?? Paths.mediaURL(c.mediaFile)
            out.append(Input(id: c.id, isClip: true, name: String(format: loc("Clip %lld"), i + 1), url: url,
                             sourceStart: c.inPoint, sourceEnd: c.outPoint,
                             timelineStart: starts[i], timelineEnd: starts[i] + c.duration,
                             voiceover: false, volume: c.volume))
        }
        let end = p.duration
        for a in p.audio where a.volume > 0.001 && !a.isOff && a.start < end {
            let len = min(a.duration, end - a.start)
            guard len > 0.05 else { continue }
            let url = SpeechCleanup.readyURL(a) ?? Paths.mediaURL(a.file)
            out.append(Input(id: a.id, isClip: false, name: a.name, url: url,
                             sourceStart: a.inPoint, sourceEnd: a.inPoint + len * a.speed,
                             timelineStart: a.start, timelineEnd: a.start + len,
                             voiceover: a.file.hasPrefix("voiceover-"), volume: a.volume))
        }
        return out
    }

    /// One source after the other (the classifier and the decoder are heavy enough on their own).
    static func analyze(_ inputs: [Input], progress: @escaping @Sendable (Int) -> Void) async -> [AutoMixSource] {
        var out: [AutoMixSource] = []
        for (n, inp) in inputs.enumerated() {
            if Task.isCancelled { break }
            if let s = await measure(inp) { out.append(s) }
            progress(n + 1)
        }
        return out
    }

    static func measure(_ inp: Input) async -> AutoMixSource? {
        let asset = AVURLAsset(url: inp.url)
        guard let track = await AudioPick.track(asset) else { return nil }   // a photo, a silent video
        return await Task.detached(priority: .userInitiated) { () -> AutoMixSource? in
            guard let heard = listen(asset: asset, track: track, from: inp.sourceStart, to: inp.sourceEnd) else { return nil }
            let srcLen = max(0.001, inp.sourceEnd - inp.sourceStart)
            let scale = (inp.timelineEnd - inp.timelineStart) / srcLen
            let speech = AutoMixPlan.merge(heard.speech, gap: 0.4)
            let speechTL = speech.map {
                TimeSpan(start: inp.timelineStart + $0.start * scale, end: inp.timelineStart + $0.end * scale)
            }
            let guess = AutoMixPlan.guess(speech: heard.speechShare, music: heard.musicShare,
                                          length: inp.timelineEnd - inp.timelineStart, voiceover: inp.voiceover)
            let speechLUFS = speech.isEmpty ? nil : heard.meter.integrated(where: { t in
                speech.contains { t >= $0.start && t <= $0.end }
            })
            return AutoMixSource(id: inp.id, isClip: inp.isClip, name: inp.name, guessed: guess, category: guess,
                                 lufs: heard.meter.integrated(), speechLUFS: speechLUFS, peakLUFS: heard.meter.momentaryMax(),
                                 span: TimeSpan(start: inp.timelineStart, end: inp.timelineEnd),
                                 speech: speechTL, before: inp.volume)
        }.value
    }

    private struct Heard {
        var meter: LoudnessMeter
        var speech: [TimeSpan]      // seconds from `from`
        var speechShare: Double
        var musicShare: Double
    }

    /// Decodes `from...to` of the track to 48 kHz stereo float: the meter gets it all, the classifier a mono mix.
    private static func listen(asset: AVAsset, track: AVAssetTrack, from: Double, to: Double) -> Heard? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 48_000),
                                       end: CMTime(seconds: to, preferredTimescale: 48_000))
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: 48_000,
            AVNumberOfChannelsKey: 2,
            AVLinearPCMBitDepthKey: 32,
            AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false,
        ])
        output.alwaysCopiesSampleData = false
        guard reader.canAdd(output) else { return nil }
        reader.add(output)
        guard reader.startReading() else { return nil }

        var meter = LoudnessMeter(channels: 2)
        let ears = Ears()
        let mono = AVAudioFormat(standardFormatWithSampleRate: 48_000, channels: 1)
        var analyzer: SNAudioStreamAnalyzer?
        // the classifier's own window (about 1 s) and overlap (half)
        if let mono, let request = try? SNClassifySoundRequest(classifierIdentifier: .version1) {
            let a = SNAudioStreamAnalyzer(format: mono)
            if (try? a.add(request, withObserver: ears)) != nil { analyzer = a }
        }
        var frame: AVAudioFramePosition = 0
        var samples: [Float] = []
        while let sb = output.copyNextSampleBuffer() {
            guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
            let bytes = CMBlockBufferGetDataLength(block)
            let n = bytes / MemoryLayout<Float>.size
            guard n >= 2 else { continue }
            if samples.count != n { samples = [Float](repeating: 0, count: n) }
            let ok = samples.withUnsafeMutableBytes { raw in
                CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * MemoryLayout<Float>.size,
                                           destination: raw.baseAddress!) == kCMBlockBufferNoErr
            }
            guard ok else { continue }
            meter.add(samples)
            let frames = n / 2
            if let analyzer, let mono, let buf = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(frames)),
               let d = buf.floatChannelData?[0] {
                for f in 0..<frames { d[f] = (samples[2 * f] + samples[2 * f + 1]) * 0.5 }
                buf.frameLength = AVAudioFrameCount(frames)
                analyzer.analyze(buf, atAudioFramePosition: frame)
            }
            frame += AVAudioFramePosition(frames)
        }
        analyzer?.completeAnalysis()
        guard reader.status == .completed || frame > 0 else { return nil }
        let windows = ears.windows
        let total = max(1, windows.count)
        let speechShare = Double(windows.filter(\.speech).count) / Double(total)
        let musicShare = Double(windows.filter(\.music).count) / Double(total)
        let speech = windows.filter(\.speech).map { TimeSpan(start: $0.start, end: $0.end) }
        return Heard(meter: meter, speech: speech, speechShare: windows.isEmpty ? 0 : speechShare,
                     musicShare: windows.isEmpty ? 0 : musicShare)
    }

    /// Collects the classifier's windows (called on the analyzer's own queue).
    private final class Ears: NSObject, SNResultsObserving, @unchecked Sendable {
        struct Window { let start: Double; let end: Double; let speech: Bool; let music: Bool }
        private let lock = NSLock()
        private var list: [Window] = []
        var windows: [Window] { lock.lock(); defer { lock.unlock() }; return list.sorted { $0.start < $1.start } }

        func request(_ request: SNRequest, didProduce result: SNResult) {
            guard let r = result as? SNClassificationResult else { return }
            // a little under half: speech over music or noise still counts (a video's own sound was heard as effects)
            let speech = (r.classification(forIdentifier: "speech")?.confidence ?? 0) > 0.35
            let music = max(r.classification(forIdentifier: "music")?.confidence ?? 0,
                            r.classification(forIdentifier: "singing")?.confidence ?? 0) > 0.5
            let w = Window(start: r.timeRange.start.seconds, end: r.timeRange.end.seconds, speech: speech, music: music)
            lock.lock(); list.append(w); lock.unlock()
        }
    }

    /// Loudness of the finished mix as the export will read it (the composition with its audio mix), for the
    /// master stage. Audio only, so it takes a few seconds even for long projects.
    static func mixLoudness(_ composition: AVAsset, mix: AVAudioMix?, range: CMTimeRange?) async -> Double? {
        guard let tracks = try? await composition.loadTracks(withMediaType: .audio), !tracks.isEmpty,
              let reader = try? AVAssetReader(asset: composition) else { return nil }
        if let range { reader.timeRange = range }
        let o = AVAssetReaderAudioMixOutput(audioTracks: tracks, audioSettings: floatStereo)
        o.audioMix = mix
        o.audioTimePitchAlgorithm = .spectral
        guard reader.canAdd(o) else { return nil }
        reader.add(o)
        return await Task.detached(priority: .userInitiated) { () -> Double? in
            guard reader.startReading() else { return nil }
            var meter = LoudnessMeter(channels: 2)
            var samples: [Float] = []
            while let sb = o.copyNextSampleBuffer() {
                if Task.isCancelled { reader.cancelReading(); return nil }
                guard let block = CMSampleBufferGetDataBuffer(sb) else { continue }
                let n = CMBlockBufferGetDataLength(block) / MemoryLayout<Float>.size
                guard n >= 2 else { continue }
                if samples.count != n { samples = [Float](repeating: 0, count: n) }
                _ = samples.withUnsafeMutableBytes { raw in
                    CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: n * MemoryLayout<Float>.size,
                                               destination: raw.baseAddress!)
                }
                meter.add(samples)
            }
            return meter.integrated()
        }.value
    }

    /// 48 kHz interleaved float stereo, what the meter and the master stage read.
    static let floatStereo: [String: Any] = [
        AVFormatIDKey: kAudioFormatLinearPCM,
        AVSampleRateKey: 48_000,
        AVNumberOfChannelsKey: 2,
        AVLinearPCMBitDepthKey: 32,
        AVLinearPCMIsFloatKey: true,
        AVLinearPCMIsBigEndianKey: false,
        AVLinearPCMIsNonInterleaved: false,
    ]

    /// The master stage on one export buffer: a new buffer with the processed samples (same format and time).
    static func master(_ sb: CMSampleBuffer, _ limiter: MasterLimiter) -> CMSampleBuffer? {
        guard let block = CMSampleBufferGetDataBuffer(sb), let format = CMSampleBufferGetFormatDescription(sb) else { return sb }
        let bytes = CMBlockBufferGetDataLength(block)
        let n = bytes / MemoryLayout<Float>.size
        guard n > 0 else { return sb }
        var samples = [Float](repeating: 0, count: n)
        let read = samples.withUnsafeMutableBytes { raw in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: raw.baseAddress!)
        }
        guard read == kCMBlockBufferNoErr else { return sb }
        limiter.process(&samples)
        var newBlock: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: 0,
                                                 blockBufferOut: &newBlock) == kCMBlockBufferNoErr,
              let nb = newBlock else { return sb }
        let wrote = samples.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: nb, offsetIntoDestination: 0, dataLength: bytes)
        }
        guard wrote == kCMBlockBufferNoErr else { return sb }
        var out: CMSampleBuffer?
        let status = CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: nb, formatDescription: format,
            sampleCount: CMSampleBufferGetNumSamples(sb), presentationTimeStamp: sb.presentationTimeStamp,
            packetDescriptions: nil, sampleBufferOut: &out)
        return status == noErr ? out : sb
    }
}
