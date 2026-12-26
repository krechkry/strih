import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import SwiftUI

/// Paper Texture (iOS 1.5.2 45): the flaws of a real sheet of paper laid over the picture in Multiply (`PaperFX`).
///
/// The sheets are photos in the app's folder `PaperTextures` (what they are and where they come from:
/// `PaperTextures/sources.json`), made ready by `tools/paper-textures.swift`: gray, evenly lit, the paper itself pure
/// white, and repeating with no seam (the families of alike sheets: `tools/paper-sheets.swift`). So whichever way a sheet is turned and moved, it reaches everywhere, no corner
/// or edge of it can show (`PaperSheet`).
///
/// Only the colors are darkened, the alpha stays: on a GIF, a cut-out or a text the paper is just where the picture
/// is. An HDR export multiplies the same numbers as the preview (`HDRTone`), so it looks the same there.
enum PaperRenderer {
    /// The whole finished picture of a clip, a Stack or what an adjustment layer covers, `size` big at 0, 0.
    static func render(_ img: CIImage, _ p: PaperFX, at t: Double, size: CGSize, key: String,
                       steps: FrameSteps? = nil, lead: Double = 0) -> CIImage {
        let frame = CGRect(origin: .zero, size: size)
        return lay(p.sheet(p.number(at: t, steps: steps, lead: lead), seed: PaperSheet.seed(key)), of: p,
                   on: img, side: PaperSheet.side(size), center: CGPoint(x: frame.midX, y: frame.midY)).cropped(to: frame)
    }

    /// A layer's own picture (at 0, 0, `box` big, see-through around it). `side`: how long the paper is in the
    /// layer's pixels, so the grain is as big as on the clip under it.
    static func layer(_ img: CIImage, _ p: PaperFX, at t: Double, box: CGSize, side: Double, key: String,
                      steps: FrameSteps? = nil) -> CIImage {
        lay(p.sheet(p.number(at: t, steps: steps), seed: PaperSheet.seed(key)), of: p,
            on: img, side: side, center: CGPoint(x: box.width / 2, y: box.height / 2))
    }

    /// The picture with `sheet` over it.
    static func lay(_ sheet: PaperSheet, of p: PaperFX, on img: CIImage, side: Double, center: CGPoint) -> CIImage {
        let area = img.extent
        guard p.strength > 0.001, side.isFinite, side > 1, area.width.isFinite, area.height.isFinite, !area.isEmpty,
              let photo = photo(p.kind, sheet.photo, family: p.alike, side: side),
              let paper = spread(photo, sheet.place(side: side, center: center), over: area),
              let out = over?.apply(extent: area, arguments: [img, paper, HDRTone.white, p.strength]) else { return img }
        return out
    }

    // MARK: The photos

    /// A photo at one of its sizes: `size` pixels a side, with its own other edge added around (`rim` pixels), so it
    /// is read smoothly also where it repeats.
    struct Photo {
        let image: CIImage
        let size: Int
    }

    static let rim = 4
    /// The side of the photos, in pixels: five sheets of a family take no more memory than three single ones.
    static func full(family: Bool) -> Int { family ? 1536 : 2048 }

    /// The folder with the photos (the app's own one).
    nonisolated(unsafe) private(set) static var folder: URL? = Bundle.main.url(forResource: "PaperTextures", withExtension: nil)

    private static let lock = NSLock()
    nonisolated(unsafe) private static var photos: [String: Photo] = [:]
    /// The names in `photos`, the ones not used for the longest time first.
    nonisolated(unsafe) private static var order: [String] = []
    /// The most the kept photos may take: all nine single ones in all their sizes (1.5.2) took this much.
    static let most = 51_000_000
    private static func bytes(_ p: Photo) -> Int { (p.size + 2 * rim) * (p.size + 2 * rim) }
    /// What the kept photos take now.
    static var kept: Int { lock.withLock { photos.values.reduce(0) { $0 + bytes($1) } } }

    /// Photos from another folder (tests).
    static func use(folder url: URL?) {
        lock.lock()
        defer { lock.unlock() }
        folder = url
        photos.removeAll()
        order.removeAll()
    }

    /// The photo in about the size it is shown at (`side` pixels), so a small preview doesn't pick single pixels out of
    /// a big photo and sparkle.
    static func photo(_ kind: PaperKind, _ n: Int, family: Bool, side: Double) -> Photo? {
        let full = full(family: family)
        var size = full
        while size > 128, Double(size) > side * 1.5 { size /= 2 }
        let name = kind.photo(n, family: family)
        let key = "\(name) \(size)"
        lock.lock()
        defer { lock.unlock() }
        if let hit = photos[key] {
            if order.last != key, let i = order.firstIndex(of: key) { order.append(order.remove(at: i)) }
            return hit
        }
        guard let made = load(name, size, full) else { return nil }
        var room = most - bytes(made)
        for p in photos.values { room -= bytes(p) }
        while room < 0, let old = order.first {
            order.removeFirst()
            if let p = photos.removeValue(forKey: old) { room += bytes(p) }
        }
        photos[key] = made
        order.append(key)
        return made
    }

    private static func load(_ name: String, _ n: Int, _ full: Int) -> Photo? {
        guard let url = folder?.appendingPathComponent(name + ".jpg"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateImageAtIndex(src, 0, nil),
              let gray = cg.colorSpace?.model == .monochrome ? cg.colorSpace : CGColorSpace(name: CGColorSpace.genericGrayGamma2_2),
              let ctx = CGContext(data: nil, width: full, height: full, bitsPerComponent: 8, bytesPerRow: full, space: gray,
                                  bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: full, height: full))
        guard let big = ctx.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        // smaller by the average of whole squares: they end where the photo ends, so it still repeats with no seam
        // (Core Graphics would mix the pixels at the edges only from one side)
        let k = full / n
        var px = [UInt8](repeating: 0, count: n * n)
        px.withUnsafeMutableBufferPointer { out in
            for y in 0..<n {
                for x in 0..<n {
                    var sum = 0
                    for j in 0..<k {
                        let row = big + (y * k + j) * full + x * k
                        for i in 0..<k { sum += Int(row[i]) }
                    }
                    out[y * n + x] = UInt8((sum + k * k / 2) / (k * k))
                }
            }
        }
        let w = n + 2 * rim
        var bytes = Data(count: w * w)
        bytes.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            px.withUnsafeBufferPointer { px in
                for y in 0..<w {
                    let row = ((y - rim + n) % n) * n
                    for x in 0..<w { out[y * w + x] = px[row + (x - rim + n) % n] }
                }
            }
        }
        // plain numbers, no color space: how much of the light each spot lets through, the same in SDR and HDR
        return Photo(image: CIImage(bitmapData: bytes, bytesPerRow: w, size: CGSize(width: w, height: w), format: .L8,
                                    colorSpace: nil), size: n)
    }

    /// A little gray picture of a photo for the effect's tile (nil: the photo isn't there).
    @MainActor static func thumb(_ kind: PaperKind, _ n: Int) -> Image? {
        let name = kind.photo(n, family: true)
        if let hit = thumbs[name] { return hit }
        guard let url = folder?.appendingPathComponent(name + ".jpg"),
              let src = CGImageSourceCreateWithURL(url as CFURL, nil),
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 320,
              ] as CFDictionary) else { return nil }
        let img = Image(decorative: cg, scale: 1)
        thumbs[name] = img
        return img
    }
    @MainActor private static var thumbs: [String: Image] = [:]

    // MARK: Kernels

    /// The photo repeated over `area`, turned, moved and mirrored by `m` (from pixels to repeats of the photo).
    private static func spread(_ photo: Photo, _ m: CGAffineTransform, over area: CGRect) -> CIImage? {
        let all = photo.image.extent
        return repeated?.apply(extent: area, roiCallback: { _, _ in all }, image: photo.image, arguments: [
            CIVector(x: m.a, y: m.c, z: m.b, w: m.d),
            CIVector(x: m.tx, y: m.ty, z: CGFloat(photo.size), w: CGFloat(rim)),
        ])
    }

    private static let repeated: CIWarpKernel? = CIWarpKernel(source: """
    kernel vec2 bombopaper(vec4 m, vec4 o)
    {
        vec2 p = destCoord();
        vec2 u = vec2(dot(m.xy, p), dot(m.zw, p)) + o.xy;
        return (u - floor(u)) * o.z + o.w;
    }
    """)

    /// Multiply: each color times what the paper lets through. An HDR frame is taken to the preview's numbers first
    /// and back after (`w`: where white sits there).
    private static let over: CIColorKernel? = CIColorKernel(source: HDRTone.curves + """
    kernel vec4 bombopaperover(__sample c, __sample p, __sample w, float k)
    {
        float f = clamp(1.0 - k * (1.0 - p.r), 0.0, 1.0);
        if (w.r > 0.99) { return vec4(c.rgb * f, c.a); }
        if (c.a < 0.0001) { return c; }
        return vec4(bomboVideoToHLG(bomboHLGToVideo(c.rgb / c.a) * f) * c.a, c.a);
    }
    """)
}
