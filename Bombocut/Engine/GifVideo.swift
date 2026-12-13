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

    /// The looping movie for the GIF at `url` (a new file in Media).
    static func make(from url: URL) async throws -> Made {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 1,
              let first = CGImageSourceCreateImageAtIndex(src, 0, nil) else {
            throw NSError(domain: "Bombocut", code: 3, userInfo: [NSLocalizedDescriptionKey: loc("This picture can't be opened.")])
        }
        let delays = delays(src)
        // one loop as the movie plays it (each frame on whole 1/600 s ticks)
        let loop = Double(delays.reduce(Int64(0)) { $0 + ticks($1) }) / 600
        let w0 = CGFloat(first.width), h0 = CGFloat(first.height)
        let k = min(1, maxSide / max(w0, h0))
        let w = max(2, Int((w0 * k / 2).rounded()) * 2), h = max(2, Int((h0 * k / 2).rounded()) * 2)
        let repeats = GifLoop.repeats(loop: loop, frames: delays.count)
        Paths.ensure()
        let out = Paths.mediaURL("gif-" + UUID().uuidString + ".mov")
        do {
            try await write(src, delays: delays, repeats: repeats, width: w, height: h, to: out, alpha: true)
        } catch {
            // no HEVC-with-alpha encoder here (some simulators): the same movie without see-through parts
            try? FileManager.default.removeItem(at: out)
            try await write(src, delays: delays, repeats: repeats, width: w, height: h, to: out, alpha: false)
        }
        return Made(url: out, loop: loop, size: CGSize(width: w, height: h))
    }

    /// A frame's delay on the movie's 1/600 s clock (at least one tick).
    static func ticks(_ d: Double) -> Int64 { max(1, Int64((d * 600).rounded())) }

    private static func write(_ src: CGImageSource, delays: [Double], repeats: Int, width w: Int, height h: Int,
                              to out: URL, alpha: Bool) async throws {
        let writer = try AVAssetWriter(outputURL: out, fileType: .mov)
        var compression: [String: Any] = [
            AVVideoAverageBitRateKey: max(2_000_000, w * h * 8),
            AVVideoAllowFrameReorderingKey: false,
            AVVideoMaxKeyFrameIntervalKey: max(1, min(30, delays.count)),
        ]
        if alpha { compression[kVTCompressionPropertyKey_TargetQualityForAlpha as String] = 1.0 }
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: alpha ? AVVideoCodecType.hevcWithAlpha : AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: compression,
            // Rec. 709, the space the compositor reads video frames in (same as the still videos)
            AVVideoColorPropertiesKey: [
                AVVideoColorPrimariesKey: AVVideoColorPrimaries_ITU_R_709_2,
                AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2,
                AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2,
            ],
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
                       colorSpace: FrameCompositor.videoSpace)
            return pb
        }
        // each frame drawn once and kept while that fits in memory (most GIFs); a huge one is drawn again each loop
        let keep = delays.count * w * h * 4 <= 200 * 1024 * 1024
        var kept: [Int: CVPixelBuffer] = [:]
        var last: CVPixelBuffer?

        var tick: Int64 = 0
        for _ in 0..<repeats {
            for (i, d) in delays.enumerated() {
                guard let pb = kept[i] ?? draw(i) ?? last else { throw CocoaError(.fileWriteUnknown) }
                if keep { kept[i] = pb }
                last = pb
                while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(3)) }
                guard adaptor.append(pb, withPresentationTime: CMTime(value: tick, timescale: 600)) else {
                    throw writer.error ?? CocoaError(.fileWriteUnknown)
                }
                tick += ticks(d)
            }
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: tick, timescale: 600))
        await writer.finishSafely()
        guard writer.status == .completed else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    }
}
