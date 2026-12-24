import AVFoundation

/// Export part of the timeline (iOS 1.5): which stretches of the built composition the export reads, and where each
/// goes in the file. The part between In and Out comes first; the end card (trial) follows it straight after.
struct ExportPlan {
    struct Segment: Equatable {
        /// What is read from the composition.
        var source: CMTimeRange
        /// Where it starts in the exported file.
        var outStart: CMTime

        /// A time read from the composition, moved to where it goes in the file.
        func out(_ t: CMTime) -> CMTime { t - source.start + outStart }
    }

    var segments: [Segment]

    /// How long the exported video is (seconds).
    var length: Double { segments.reduce(0) { $0 + $1.source.duration.seconds } }

    /// nil: no part set, the whole video goes out as before. `total`: the built composition's length (end card
    /// included), `cardStart`: where the end card begins when there is one, `fd`: the export's frame duration.
    static func make(range: ExportRange?, total: Double, cardStart: Double?, frameDuration fd: CMTime) -> ExportPlan? {
        guard let range else { return nil }
        let ts = CompositionBuilder.timescale
        let totalT = CMTime(seconds: total, preferredTimescale: ts)
        func grid(_ t: Double) -> CMTime {
            CMTimeMultiply(fd, multiplier: Int32(ExportRange.frame(atOrAfter: t, fd.seconds)))
        }
        let clipsEnd = cardStart ?? total
        var part = range.timeRange(frameDuration: fd)
        part = CMTimeRange(start: part.start, end: min(part.end, max(grid(clipsEnd), part.start + fd)))
        var segments = [Segment(source: part, outStart: .zero)]
        if let c = cardStart {
            let card = CMTimeRange(start: grid(c), end: totalT)
            if card.duration > .zero {
                if card.start <= part.end {
                    // the part runs up to the card: one stretch
                    segments[0].source = CMTimeRange(start: part.start, end: totalT)
                } else {
                    segments.append(Segment(source: card, outStart: part.duration))
                }
            }
        }
        return ExportPlan(segments: segments)
    }

    /// Fade at each edge of a stretch of sound (seconds): long enough that a cut in the middle of a sound doesn't
    /// click, too short to hear as a fade.
    static let edgeFade = 0.008

    /// Interleaved float samples starting at `t0` (file time, seconds): faded in over `edgeFade` after `start` and
    /// out before `end`, silent outside.
    static func fadeEdges(_ samples: inout [Float], channels: Int, rate: Double, t0: Double, start: Double, end: Double) {
        let frames = samples.count / max(channels, 1)
        let first = t0, last = t0 + Double(frames) / rate
        // nothing near an edge: leave it
        if first >= start + edgeFade && last <= end - edgeFade { return }
        for i in 0..<frames {
            let t = t0 + Double(i) / rate
            let g = Float(max(0, min(1, (t - start) / edgeFade, (end - t) / edgeFade)))
            if g >= 1 { continue }
            for c in 0..<channels { samples[i * channels + c] *= g }
        }
    }

    /// A video frame moved to its time in the file.
    static func retimed(_ sb: CMSampleBuffer, _ seg: Segment) -> CMSampleBuffer? {
        var timing = CMSampleTimingInfo(duration: sb.duration, presentationTimeStamp: seg.out(sb.presentationTimeStamp),
                                        decodeTimeStamp: .invalid)
        var out: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: kCFAllocatorDefault, sampleBuffer: sb, sampleTimingEntryCount: 1,
                                                    sampleTimingArray: &timing, sampleBufferOut: &out) == noErr else { return nil }
        return out
    }

    /// Float stereo sound moved to its time in the file, its edges faded (no click where the part starts or ends).
    static func retimedSound(_ sb: CMSampleBuffer, _ seg: Segment) -> CMSampleBuffer? {
        guard let block = CMSampleBufferGetDataBuffer(sb), let format = CMSampleBufferGetFormatDescription(sb),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(format)?.pointee else { return nil }
        let bytes = CMBlockBufferGetDataLength(block)
        let n = bytes / MemoryLayout<Float>.size
        guard n > 0 else { return nil }
        var samples = [Float](repeating: 0, count: n)
        let read = samples.withUnsafeMutableBytes { raw in
            CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: bytes, destination: raw.baseAddress!)
        }
        guard read == kCMBlockBufferNoErr else { return nil }
        let pts = seg.out(sb.presentationTimeStamp)
        let s = seg.outStart.seconds
        fadeEdges(&samples, channels: Int(max(1, asbd.mChannelsPerFrame)), rate: asbd.mSampleRate > 0 ? asbd.mSampleRate : 48_000,
                  t0: pts.seconds, start: s, end: s + seg.source.duration.seconds)
        var newBlock: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes,
                                                 blockAllocator: kCFAllocatorDefault, customBlockSource: nil,
                                                 offsetToData: 0, dataLength: bytes, flags: 0,
                                                 blockBufferOut: &newBlock) == kCMBlockBufferNoErr,
              let nb = newBlock else { return nil }
        let wrote = samples.withUnsafeBytes { raw in
            CMBlockBufferReplaceDataBytes(with: raw.baseAddress!, blockBuffer: nb, offsetIntoDestination: 0, dataLength: bytes)
        }
        guard wrote == kCMBlockBufferNoErr else { return nil }
        var out: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: nb, formatDescription: format,
            sampleCount: CMSampleBufferGetNumSamples(sb), presentationTimeStamp: pts,
            packetDescriptions: nil, sampleBufferOut: &out) == noErr else { return nil }
        return out
    }
}

/// One pump's place in the plan: which stretch it is reading now (only touched on that pump's queue).
final class PlanCursor: @unchecked Sendable {
    let plan: ExportPlan
    private(set) var index = 0
    init(_ plan: ExportPlan) { self.plan = plan }
    var segment: ExportPlan.Segment { plan.segments[index] }
    /// The next stretch to read, if there is one.
    func advance() -> ExportPlan.Segment? {
        guard index + 1 < plan.segments.count else { return nil }
        index += 1
        return segment
    }
}
