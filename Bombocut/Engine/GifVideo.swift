import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import VideoToolbox

/// Animated GIFs become short looping movies on import (1.5, decisions 2026-12-13): the GIF's frames, repeated
/// for about a minute, written as HEVC with alpha so a sticker GIF stays see-through. Everything that works on
/// videos (trim, speed, look, masks, preview, export) then works on GIFs too; the clip or layer only remembers
/// how long one loop is (`Clip.loop`, `Overlay.loop`) so its edges snap to the loop ends.
/// A GIF with one frame stays a picture, as before.
enum GifVideo {
    struct Made {
        var url: URL
        var loop: Double        // seconds of one loop in the movie
        var size: CGSize
    }

    private static let maxSide: CGFloat = 1080

    /// An animated GIF (more than one frame). Animated PNG and WebP count too: ImageIO reads them the same way.
    static func isAnimated(_ url: URL) -> Bool {
        guard ["gif", "png", "apng", "webp"].contains(url.pathExtension.lowercased()),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return false }
        return CGImageSourceGetCount(src) > 1
    }

    /// How long each frame shows (seconds), as browsers play it.
    static func delays(_ src: CGImageSource) -> [Double] {
        (0..<CGImageSourceGetCount(src)).map { i in
            let props = CGImageSourceCopyPropertiesAtIndex(src, i, nil) as? [CFString: Any] ?? [:]
            let dict = (props[kCGImagePropertyGIFDictionary] ?? props[kCGImagePropertyPNGDictionary]
                        ?? props[kCGImagePropertyWebPDictionary]) as? [CFString: Any] ?? [:]
            let unclamped = (dict[kCGImagePropertyGIFUnclampedDelayTime] ?? dict[kCGImagePropertyAPNGUnclampedDelayTime]
                             ?? dict[kCGImagePropertyWebPUnclampedDelayTime]) as? Double
            let clamped = (dict[kCGImagePropertyGIFDelayTime] ?? dict[kCGImagePropertyAPNGDelayTime]
                           ?? dict[kCGImagePropertyWebPDelayTime]) as? Double
            return GifLoop.playedDelay(unclamped.flatMap { $0 > 0 ? $0 : nil } ?? clamped)
        }
    }

    /// The looping movie for the GIF at `url` (a new file in Media). `exactLoop`: the loop's true length in seconds
    /// when it is known better than the file's frame delays can say (Bombo dances: 4 beats at 132 BPM = 20/11 s);
    /// the frames are then spread over exactly that, on a fine clock, so the loops stay on the beat. `atLeast`: seconds
    /// the movie has to cover, when that is more than the usual minute.
    static func make(from url: URL, exactLoop: Double? = nil, atLeast: Double = 0) async throws -> Made {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 1,
              let first = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw NSError(domain: "Bombocut", code: 3, userInfo: [NSLocalizedDescriptionKey: loc("This picture can't be opened.")])
        }
        let delays = delays(src)
        let clock: Int32
        let steps: [Int64]
        if let exact = exactLoop, exact > 0.02 {
            // frame ends rounded on the running time of a 1/66000 s clock (whole for 132 BPM drawings)
            clock = 66000
            let k = exact / delays.reduce(0, +)
            var run = 0.0, last: Int64 = 0
            steps = delays.map { d in
                run += d * k
                let end = Int64((run * Double(clock)).rounded())
                defer { last = end }
                return max(1, end - last)
            }
        } else {
            // each frame on whole 1/600 s ticks
            clock = 600
            steps = delays.map(ticks)
        }
        // one loop as the movie plays it
        let loop = Double(steps.reduce(0, +)) / Double(clock)
        let w0 = CGFloat(first.width), h0 = CGFloat(first.height)
        let k = min(1, maxSide / max(w0, h0))
        let w = max(2, Int((w0 * k / 2).rounded()) * 2), h = max(2, Int((h0 * k / 2).rounded()) * 2)
        let repeats = max(GifLoop.repeats(loop: loop, frames: delays.count), Int((atLeast / max(loop, 0.01)).rounded(.up)))
        Paths.ensure()
        let out = Paths.mediaURL("gif-" + UUID().uuidString + ".mov")
        // one loop is drawn and encoded, the others are copies of its encoded frames: many times quicker (iOS 1.6 10,
        // Replace shows a tapped GIF at once)
        let one = FileManager.default.temporaryDirectory.appendingPathComponent("gif-loop-" + UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: one) }
        do {
            try await write(src, steps: steps, clock: clock, width: w, height: h, to: one, alpha: true)
        } catch {
            try Task.checkCancellation()
            // no HEVC-with-alpha encoder here (some simulators): the same movie without see-through parts
            try? FileManager.default.removeItem(at: one)
            try await write(src, steps: steps, clock: clock, width: w, height: h, to: one, alpha: false)
        }
        do {
            try await repeated(one, steps: steps, clock: clock, times: repeats, to: out)
        } catch {
            try? FileManager.default.removeItem(at: out)
            throw error
        }
        return Made(url: out, loop: loop, size: CGSize(width: w, height: h))
    }

    /// A frame's delay on the movie's 1/600 s clock (at least one tick).
    static func ticks(_ d: Double) -> Int64 { max(1, Int64((d * 600).rounded())) }

    /// The movie of one loop at `one`, `times` in a row: its encoded frames as they are, each loop on its own times.
    private static func repeated(_ one: URL, steps: [Int64], clock: Int32, times: Int, to out: URL) async throws {
        let asset = AVURLAsset(url: one)
        guard let track = try await asset.loadTracks(withMediaType: .video).first,
              let format = try await track.load(.formatDescriptions).first else { throw CocoaError(.fileReadCorruptFile) }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        var frames: [CMSampleBuffer] = []
        while let s = output.copyNextSampleBuffer() { if CMSampleBufferGetNumSamples(s) == 1 { frames.append(s) } }
        guard frames.count == steps.count else { throw reader.error ?? CocoaError(.fileReadCorruptFile) }

        let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: format)
        input.expectsMediaDataInRealTime = false
        input.mediaTimeScale = clock
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        var tick: Int64 = 0
        for _ in 0..<times {
            for (s, d) in zip(frames, steps) {
                var timing = CMSampleTimingInfo(duration: CMTime(value: d, timescale: clock),
                                                presentationTimeStamp: CMTime(value: tick, timescale: clock), decodeTimeStamp: .invalid)
                var copy: CMSampleBuffer?
                CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: s, sampleTimingEntryCount: 1, sampleTimingArray: &timing,
                                                      sampleBufferOut: &copy)
                while !input.isReadyForMoreMediaData {
                    guard writer.status == .writing else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                    try await Task.sleep(for: .milliseconds(3))
                }
                guard let copy, input.append(copy) else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
                tick += d
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: tick, timescale: clock))
        await writer.finishSafely()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }

    /// One loop. `steps`: each frame's length on a `clock` ticks per second clock.
    private static func write(_ src: CGImageSource, steps: [Int64], clock: Int32, width w: Int, height h: Int,
                              to out: URL, alpha: Bool) async throws {
        let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: max(2_000_000, w * h * 8),
            AVVideoAllowFrameReorderingKey: false,
            AVVideoMaxKeyFrameIntervalKey: max(1, min(30, steps.count)),
        ]
        if alpha { compression[kVTCompressionPropertyKey_TargetQualityForAlpha as String] = 1.0 }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: alpha ? AVVideoCodecType.hevcWithAlpha : AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: compression,
            AVVideoColorPropertiesKey: StillVideo.colorTags,   // the same colors as photos
        ])
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: w,
            kCVPixelBufferHeightKey as String: h,
        ])
        guard writer.canAdd(input) else { throw CocoaError(.fileWriteUnknown) }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
        writer.startSession(atSourceTime: .zero)
        guard let pool = adaptor.pixelBufferPool else { throw writer.error ?? CocoaError(.fileWriteUnknown) }

        let ctx = CIContext(options: [.cacheIntermediates: false])
        let bounds = CGRect(x: 0, y: 0, width: w, height: h)
        // ImageIO hands each frame over already composed (earlier frames under it), transparency kept
        func draw(_ i: Int) -> CVPixelBuffer? {
            var buf: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buf)
            guard let pb = buf, let cg = CGImageSourceCreateImageAtIndex(src, i, nil) else { return nil }
            let ci = CIImage(cgImage: cg).transformed(by: CGAffineTransform(scaleX: CGFloat(w) / CGFloat(cg.width),
                                                                             y: CGFloat(h) / CGFloat(cg.height)))
            ctx.render(ci.composited(over: CIImage(color: .clear).cropped(to: bounds)), to: pb, bounds: bounds,
                       colorSpace: StillVideo.space)
            return pb
        }
        var last: CVPixelBuffer?
        var tick: Int64 = 0
        for (i, d) in steps.enumerated() {
            guard let pb = draw(i) ?? last else { throw CocoaError(.fileWriteUnknown) }
            last = pb
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
            guard adaptor.append(pb, withPresentationTime: CMTime(value: tick, timescale: clock)) else {
                throw writer.error ?? CocoaError(.fileWriteUnknown)
            }
            tick += d
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: tick, timescale: clock))
        await writer.finishSafely()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
