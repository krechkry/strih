import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Create your own GIF (iOS 1.5 26, inbox 2026-12-17, "like Instagram's own stickers"): a part of a video with its
/// subject cut out, every frame, by the same Vision masks as the Mask panel (People or Main subject, on the phone,
/// offline). The result is an animated PNG (full see-through edges, unlike a GIF's on / off ones), cropped to where
/// the subject moves, kept in Mine (MyGifs) and used like any GIF (GifVideo turns it into a looping movie).
enum GifMaker {
    static let fps = 15.0
    static let maxLength = 5.0
    static let maxSide: CGFloat = 480

    enum Failure: LocalizedError {
        case noVideo, nothingFound, cantWrite
        var errorDescription: String? {
            switch self {
            case .noVideo: return loc("This video can't be opened.")
            case .nothingFound: return loc("Nothing to cut out was found in this part. Try another part or Main subject.")
            case .cantWrite: return loc("The GIF couldn't be saved.")
            }
        }
    }

    /// The frame times of a part: `fps` a second from `start`, `length` long (at most `maxLength`), at least one.
    static func times(start: Double, length: Double) -> [Double] {
        let n = max(1, Int((min(length, maxLength) * fps).rounded()))
        return (0..<n).map { start + Double($0) / fps }
    }

    /// One frame of the video with its subject cut out (see-through around it), at most `side` pixels. nil: no
    /// frame there. A frame where nothing is found comes back fully see-through.
    static func cutOut(_ gen: AVAssetImageGenerator, at t: Double, kind: SubjectMask.Kind) async -> CGImage? {
        guard let cg = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)).image else { return nil }
        return cutOut(CIImage(cgImage: cg), kind: kind)
    }

    private static let ctx = CIContext(options: [.cacheIntermediates: false])

    static func cutOut(_ img: CIImage, kind: SubjectMask.Kind) -> CGImage? {
        let frame = img.extent
        let clear = CIImage(color: .clear).cropped(to: frame)
        var out = clear
        if let mask = SubjectMasker.shared.mask(for: img, frame: frame, kind: kind, detail: 768, accurate: kind == .person) {
            out = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear,
                                                                   kCIInputMaskImageKey: mask]).cropped(to: frame)
        }
        return ctx.createCGImage(out, from: frame, format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
    }

    static func generator(for url: URL) -> AVAssetImageGenerator {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: maxSide, height: maxSide)
        let tol = CMTime(seconds: 0.5 / fps, preferredTimescale: 600)
        gen.requestedTimeToleranceBefore = tol
        gen.requestedTimeToleranceAfter = tol
        return gen
    }

    /// The animated PNG of the part of `url` from `start`, `length` long, with `kind` cut out.
    static func make(from url: URL, start: Double, length: Double, kind: SubjectMask.Kind,
                     progress: @escaping @Sendable (Double) -> Void) async throws -> Data {
        let gen = generator(for: url)
        let ts = times(start: start, length: length)
        var frames: [CGImage] = []
        for (i, t) in ts.enumerated() {
            try Task.checkCancellation()
            if let f = await cutOut(gen, at: t, kind: kind) { frames.append(f) }
            progress(Double(i + 1) / Double(ts.count))
        }
        guard !frames.isEmpty else { throw Failure.noVideo }
        guard let box = subjectBox(frames) else { throw Failure.nothingFound }
        let cropped = frames.compactMap { $0.cropping(to: box) }
        guard let data = apng(cropped, delay: 1 / fps) else { throw Failure.cantWrite }
        return data
    }

    /// Where anything is not see-through in any frame (pixels, y down), with a little room; nil when every frame is empty.
    static func subjectBox(_ frames: [CGImage]) -> CGRect? {
        var box: CGRect?
        for f in frames {
            guard let r = opaqueBox(f) else { continue }
            box = box.map { $0.union(r) } ?? r
        }
        guard let b = box, let first = frames.first else { return nil }
        let pad = (max(b.width, b.height) * 0.04).rounded()
        return b.insetBy(dx: -pad, dy: -pad).intersection(CGRect(x: 0, y: 0, width: first.width, height: first.height)).integral
    }

    /// The bounding box of the pixels that are clearly there (alpha over about 6 %), y down.
    static func opaqueBox(_ img: CGImage) -> CGRect? {
        let w = img.width, h = img.height
        guard w > 0, h > 0 else { return nil }
        var alpha = [UInt8](repeating: 0, count: w * h)
        let drawn: Bool = alpha.withUnsafeMutableBytes { buf in
            guard let c = CGContext(data: buf.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
            c.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        guard drawn else { return nil }
        var minX = w, minY = h, maxX = -1, maxY = -1
        for y in 0..<h {
            let row = y * w
            for x in 0..<w where alpha[row + x] > 16 {
                if x < minX { minX = x }
                if x > maxX { maxX = x }
                if y < minY { minY = y }
                if y > maxY { maxY = y }
            }
        }
        guard maxX >= minX, maxY >= minY else { return nil }
        return CGRect(x: minX, y: minY, width: maxX - minX + 1, height: maxY - minY + 1)
    }

    /// An animated PNG that loops for ever, each frame `delay` seconds.
    static func apng(_ frames: [CGImage], delay: Double) -> Data? {
        guard !frames.isEmpty else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, frames.count, nil) else { return nil }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
        let props = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay,
                                                     kCGImagePropertyAPNGUnclampedDelayTime: delay]] as CFDictionary
        for f in frames { CGImageDestinationAddImage(dest, f, props) }
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }
}
