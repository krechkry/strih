import AppKit
import AVFoundation

/// Pictures of a project as it would be exported, without a window.
@MainActor
enum FrameMaker {
    /// One JPEG with a picture for each time (seconds on the timeline), the time written under it.
    static func sheet(_ p: Project, at times: [Double], longSide: Int = 480) async throws -> Data {
        guard !p.clips.isEmpty else { throw EditError("the timeline is empty") }
        try few(times)
        return try await Drawing.turn {
            LookStore.shared.update(p.clips)
            CutLive.shared.update(p.clips)
            StackStore.shared.update(p)
            CaptionStore.shared.update(p.captionTracks)
            OverlayStore.shared.update(p)
            let shape = p.canvas.size(shortSide: 1000), k = Double(longSide) / max(shape.width, shape.height)
            let size = CGSize(width: Canvas.even(shape.width * k), height: Canvas.even(shape.height * k))
            let built = try await CompositionBuilder.build(project: p, renderSize: size, fps: 25)
            let gen = AVAssetImageGenerator(asset: built.composition)
            gen.videoComposition = built.videoComposition
            gen.requestedTimeToleranceBefore = .zero
            gen.requestedTimeToleranceAfter = .zero
            var pictures: [(CGImage, Double)] = []
            for t in times {
                let at = min(max(0, t), max(0, built.duration - 0.04))
                pictures.append((try await gen.image(at: CMTime(seconds: at, preferredTimescale: 600)).image, at))
            }
            return try lay(pictures.map { ($0.0, $0.1.short + " s") }, size)
        }
    }

    /// The same out of a finished video.
    static func film(_ url: URL, at times: [Double], longSide: Int = 480) async throws -> Data {
        try few(times)
        let asset = AVURLAsset(url: url), gen = AVAssetImageGenerator(asset: asset)
        guard let track = try? await asset.loadTracks(withMediaType: .video).first, let shape = try? await track.load(.naturalSize), let length = try? await asset.load(.duration).seconds else { throw EditError("\(url.lastPathComponent) is not a video that opens") }
        let k = Double(longSide) / max(shape.width, shape.height), size = CGSize(width: Canvas.even(shape.width * k), height: Canvas.even(shape.height * k))
        gen.maximumSize = size
        (gen.requestedTimeToleranceBefore, gen.requestedTimeToleranceAfter) = (.zero, .zero)
        var pictures: [(image: CGImage, text: String)] = []
        for t in times {
            let at = min(max(0, t), max(0, length - 0.05))
            pictures.append((try await gen.image(at: CMTime(seconds: at, preferredTimescale: 600)).image, at.short + " s"))
        }
        return try lay(pictures, size)
    }

    private static func few(_ times: [Double]) throws {
        guard !times.isEmpty, times.count <= 20 else { throw EditError("1 to 20 pictures at a time") }
    }

    /// Pictures side by side as one JPEG, a line of text under each.
    static func lay(_ pictures: [(image: CGImage, text: String)], _ size: CGSize, columns: Int? = nil, quality: Double = 0.75) throws -> Data {
        let columns = columns ?? min(pictures.count, size.width > size.height ? 3 : 6), rows = (pictures.count + columns - 1) / columns
        let gap = 6, strip = 18, w = Int(size.width) + gap
        func fit(_ i: CGImage) -> CGSize {
            let k = min(size.width / Double(i.width), size.height / Double(i.height))
            return CGSize(width: Double(i.width) * k, height: Double(i.height) * k)
        }
        // a row of wide pictures isn't as high as a row with a tall one
        let high = (0..<rows).map { r in Int(pictures[(r * columns)..<min(pictures.count, (r + 1) * columns)].map { fit($0.image).height }.max() ?? size.height) }
        let whole = high.reduce(0) { $0 + $1 + strip + gap } - gap
        guard let ctx = CGContext(data: nil, width: columns * w - gap, height: whole, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw EditError("the picture can't be made")
        }
        ctx.setFillColor(gray: 0.12, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: ctx.width, height: ctx.height))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        for (i, (image, text)) in pictures.enumerated() {
            let row = i / columns, above = high[..<row].reduce(0) { $0 + $1 + strip + gap }
            let x = i % columns * w, y = whole - above - high[row], s = fit(image)
            // (in steps: the older compiler of the CI can't tell the types apart in one line)
            let left: CGFloat = CGFloat(x) + (size.width - s.width) / 2
            let low: CGFloat = CGFloat(y) + (CGFloat(high[row]) - s.height) / 2
            ctx.draw(image, in: CGRect(x: left, y: low, width: s.width, height: s.height))
            text.draw(at: CGPoint(x: x + 4, y: y - strip + 2), withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium), .foregroundColor: NSColor.white])
        }
        NSGraphicsContext.restoreGraphicsState()
        guard let made = ctx.makeImage(), let jpg = NSBitmapImageRep(cgImage: made).representation(using: .jpeg, properties: [.compressionFactor: quality]) else {
            throw EditError("the picture can't be made")
        }
        return jpg
    }
}
