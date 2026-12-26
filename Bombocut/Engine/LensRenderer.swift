import AVFoundation
import CoreImage
import Foundation
import ImageIO

/// Lens distortion and Fisheye (iOS 1.6 12), the math is `LensBend`. The picture is bent while it is being placed on the
/// canvas, straight from its own pixels: the middle gets bigger, so it takes its detail from footage that has more of it
/// than the canvas. One kernel does it all in one pass: the bend, the colors drifting apart, the circle, its shade.
///
/// Where the picture gets smaller (toward the circle's edge several times) each pixel of the result is averaged from up
/// to eight spots across the piece of picture it covers, so fine detail doesn't sparkle there. The same eight spots,
/// each in its own color of the rainbow, make the color fringe a smooth one instead of three shifted copies.
///
/// The kernel answers with nothing outside the picture by itself, so nothing is drawn past its edge or pulled in from
/// around it (see `CIImage.bounded`).
enum LensRenderer {
    /// How the picture is to be bent.
    struct Job {
        var fxs: [ClipFX]             // the lens effects, in order
        var canvas: CGSize
        var box: CGRect               // the picture (its crop) in its own pixels
        var seeThrough = false        // its outline bends too, no circle
        var black = true              // black around the circle (false: nothing there, for a layer)
        /// Only where things are, for a mask that goes along with the picture: no shade, no colors.
        var plain = false
        /// Spots a pixel is averaged from.
        var spots = 8
        /// Put together from other pictures (a Stack): see `detailed`.
        var composed = false
    }

    /// The effects that are lenses; empty when none of them does anything.
    static func lenses(_ fxs: [ClipFX]) -> [ClipFX] { fxs.filter(\.kind.isLens) }

    /// `img` bent and put on the canvas by `onto` (instead of `img.transformed(by: onto)`).
    static func place(_ img: CIImage, onto: CGAffineTransform, _ job: Job) -> CIImage {
        guard let last = job.fxs.last else { return img.transformed(by: onto) }
        var one = job
        one.fxs = [last]
        // (two lenses: the first one on the picture itself, the last one on the way to the canvas)
        var rest = job
        rest.fxs.removeLast()
        return draw(bent(img, onto: onto, rest), onto: onto, flat: true, one) ?? img.transformed(by: onto)
    }

    /// `img` bent, still in its own pixels, for something else to place it by `onto`.
    static func bent(_ img: CIImage, onto: CGAffineTransform, _ job: Job) -> CIImage {
        var out = img
        for f in job.fxs {
            var one = job
            one.fxs = [f]
            out = draw(out, onto: onto, flat: false, one) ?? out
        }
        return out
    }

    /// A finished frame at 0, 0 (what an adjustment layer covers). Lens distortion with its edges left visible shows
    /// `ground` behind them.
    static func frame(_ img: CIImage, _ fxs: [ClipFX], size: CGSize, ground: CIColor) -> CIImage {
        let all = lenses(fxs), frame = CGRect(origin: .zero, size: size)
        guard !all.isEmpty else { return img }
        let job = Job(fxs: all, canvas: size, box: frame)
        let (sharp, onto, fine) = detailed(img, onto: .identity, job)
        return place(sharp, onto: onto, fine).composited(over: CIImage(color: ground).cropped(to: frame)).cropped(to: frame)
    }

    /// A picture put together from others (a Stack, everything under an adjustment layer), asked for in more pixels
    /// where the lens enlarges its middle: Core Image then takes it from the footage itself in that detail.
    static func detailed(_ img: CIImage, onto: CGAffineTransform, _ job: Job) -> (CIImage, CGAffineTransform, Job) {
        let e = job.box
        let most = job.fxs.compactMap { $0.bend(size: e.size, seeThrough: job.seeThrough)?.magnifies }.max() ?? 1
        let k = CGFloat(min(most, 2, 4096 / max(Double(max(e.width, e.height)), 1)))
        guard k > 1.05 else { return (img, onto, job) }
        var fine = job
        fine.box = e.applying(CGAffineTransform(scaleX: k, y: k))
        return (img.transformed(by: CGAffineTransform(scaleX: k, y: k)), CGAffineTransform(scaleX: 1 / k, y: 1 / k).concatenating(onto), fine)
    }

    /// How many times bigger the lenses make the middle of a picture, twice at most (more would be too much for playing).
    static func magnifies(_ fxs: [ClipFX], canvas: CGSize) -> CGFloat {
        CGFloat(min(lenses(fxs).compactMap { $0.bend(size: canvas, seeThrough: false)?.magnifies }.reduce(1) { $0 * max($1, 1) }, 2))
    }

    // MARK: The pass

    /// `flat`: drawn on the canvas, else in the picture's own pixels. nil: nothing to do.
    private static func draw(_ img: CIImage, onto m: CGAffineTransform, flat: Bool, _ job: Job) -> CIImage? {
        let e = img.extent, box = job.box
        guard let k = kernel, let f = job.fxs.first, e.width.isFinite, e.height.isFinite, box.width > 4, box.height > 4,
              job.canvas.width > 1, job.canvas.height > 1, abs(m.a * m.d - m.b * m.c) > 1e-9 else { return nil }
        let lens = job.seeThrough
            ? LensFrame(picture: box, place: m, canvas: CGSize(width: 1e6, height: 1e6))   // all of it, however big
            : LensFrame(picture: box, place: m, canvas: job.canvas)
        guard var b = f.bend(size: lens.size, seeThrough: job.seeThrough) else { return nil }
        if job.plain { b.shade = 0; b.fringe = 0 }
        guard !b.isNothing else { return nil }
        let ux = Double(lens.scale.width), uy = Double(lens.scale.height)
        let back = flat ? m.inverted() : .identity       // from a pixel of the result to one of the picture
        let px = flat ? 1 : (ux + uy) / 2                // how big a pixel of the result is on the canvas
        // the colors past the edge of a picture whose outline bends
        let spill = b.keepsOutline ? 0 : CGFloat(b.fringe * b.reach) + 2
        let room = e.insetBy(dx: -spill / lens.scale.width, dy: -spill / lens.scale.height)
        // always a few empty pixels around it: once it is moved, Core Image would draw its last ones on and on
        let extent = (flat ? room.applying(m) : room).integral.insetBy(dx: -4, dy: -4)
        let bend = b, c = lens.center, scale = lens.scale
        let args: [Any] = [
            img, HDRTone.white,
            CIVector(x: back.a, y: back.c, z: back.tx, w: 0), CIVector(x: back.b, y: back.d, z: back.ty, w: 0),
            CIVector(x: c.x, y: c.y, z: scale.width, w: scale.height),
            CIVector(x: CGFloat(b.curve.rawValue), y: CGFloat(b.angle), z: CGFloat(b.reach), w: CGFloat(b.gain)),
            CIVector(x: CGFloat(b.circle), y: CGFloat(b.soft), z: CGFloat(b.shade), w: CGFloat(b.fringe)),
            CIVector(x: box.minX + 1.5, y: box.minY + 1.5, z: box.maxX - 1.5, w: box.maxY - 1.5),
            CIVector(x: e.minX, y: e.minY, z: e.maxX, w: e.maxY),
            CIVector(x: b.keepsOutline ? 1 : 0, y: job.black ? 1 : 0, z: CGFloat(px), w: CGFloat(min(max(job.spots, 1), 8))),
        ]
        let out = k.apply(extent: extent, roiCallback: { i, r in
            i == 1 ? CGRect(x: 0, y: 0, width: 1, height: 1) : reads(r.applying(back), bend, center: c, scale: scale, box: box, px: px)
        }, arguments: args)
        return flat ? out : out?.cropped(to: room)
    }

    /// The part of the picture the pixels in `r` (in the picture's own pixels) are made from.
    static func reads(_ r: CGRect, _ b: LensBend, center c: CGPoint, scale: CGSize, box: CGRect, px: Double) -> CGRect {
        let l = CGRect(x: (r.minX - c.x) * scale.width, y: (r.minY - c.y) * scale.height,
                       width: r.width * scale.width, height: r.height * scale.height)
        let far = Double(hypot(max(abs(l.minX), abs(l.maxX)), max(abs(l.minY), abs(l.maxY)))) + px
        let near = Double(hypot(max(l.minX, -l.maxX, 0), max(l.minY, -l.maxY, 0)))
        // the picture is only ever pulled toward the middle or pushed from it: the least and the most of it
        var lo = Double.infinity, hi = 0.0
        for i in 0...8 {
            let q = max(near + (far - near) * Double(i) / 8, 0.01)
            let k = b.source(q) / q
            lo = min(lo, k); hi = max(hi, k)
        }
        if near < b.reach, far > b.reach { let k = b.source(b.reach) / b.reach; lo = min(lo, k); hi = max(hi, k) }
        lo *= (1 - b.fringe) * 0.98; hi *= (1 + b.fringe) * 1.02
        func span(_ a: CGFloat, _ z: CGFloat) -> (CGFloat, CGFloat) {
            (min(a * CGFloat(lo), a * CGFloat(hi)), max(z * CGFloat(lo), z * CGFloat(hi)))
        }
        // a pixel's own size where the picture is squeezed the most
        let pad = CGFloat(px * 6) + 2
        let x = span(l.minX, l.maxX), y = span(l.minY, l.maxY)
        var out = CGRect(x: c.x + (x.0 - pad) / scale.width, y: c.y + (y.0 - pad) / scale.height,
                         width: (x.1 - x.0 + 2 * pad) / scale.width, height: (y.1 - y.0 + 2 * pad) / scale.height)
        if b.keepsOutline {
            // what would be past the picture's edge is its edge
            func inside(_ v: CGFloat, _ a: CGFloat, _ z: CGFloat) -> CGFloat { min(max(v, a), z) }
            let x0 = inside(out.minX, box.minX, box.maxX - 1), x1 = inside(out.maxX, box.minX + 1, box.maxX)
            let y0 = inside(out.minY, box.minY, box.maxY - 1), y1 = inside(out.maxY, box.minY + 1, box.maxY)
            out = CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0).union(r)
        }
        return out.insetBy(dx: -2, dy: -2)
    }

    // bx, by: from a pixel of the result to the picture's pixels
    // geo: the lens's middle in the picture, canvas pixels in one pixel of the picture
    // lens: curve (0 none, 1 barrel, 2 pincushion), angle, reach, gain (`LensBend.source`)
    // rim: circle, its soft edge, its shade, fringe
    // box: the picture's outermost whole pixels (the very last ones can be half see-through, when it was made smaller)
    // all: where the picture ends (what Core Image hands over past there can be its last pixel on and on)
    // how: keeps its outline, black around the circle, a result pixel's size on the canvas, spots
    static let source = HDRTone.curves + """
    float bombobend(float r, vec4 lens)
    {
        float a = abs(r);
        float u = min(a, lens.z) / lens.z;
        float g = u;
        if (lens.x > 1.5) { g = atan(u * tan(lens.y)) / lens.y; }
        else if (lens.x > 0.5) { g = tan(u * lens.y) / tan(lens.y); }
        float v = lens.w * lens.z * g + max(a - lens.z, 0.0);
        return r < 0.0 ? -v : v;
    }
    float bombothere(vec2 p, vec4 all)
    {
        vec2 d = min(p - all.xy, all.zw - p);
        return clamp(min(d.x, d.y) + 1.0, 0.0, 1.0);
    }
    kernel vec4 bombolens(sampler src, sampler wht, vec4 bx, vec4 by, vec4 geo, vec4 lens, vec4 rim, vec4 box, vec4 all, vec4 how)
    {
        vec3 dc = vec3(destCoord(), 1.0);
        vec2 at = vec2(dot(bx.xyz, dc), dot(by.xyz, dc));
        vec2 l = (at - geo.xy) * geo.zw;
        float r = length(l);
        bool keeps = how.x > 0.5;
        // the picture's own shape right here: it stays
        float shape = keeps ? sample(src, samplerTransform(src, clamp(at, all.xy + 1.5, all.zw - 1.5))).a * bombothere(at, all) : 1.0;
        if (shape <= 0.0) { return vec4(0.0); }
        float ring = rim.x > 0.0 ? 1.0 - smoothstep(rim.x - rim.y, rim.x, r) : 1.0;
        if (ring <= 0.0) { return vec4(0.0, 0.0, 0.0, how.y * shape); }

        vec2 u = r > 0.001 ? l / r : vec2(1.0, 0.0);
        vec2 t = vec2(-u.y, u.x);
        float px = how.z;
        // how much of the picture one pixel covers, along the radius and across, in the picture's pixels; spots are
        // only spread out where it is more than one, elsewhere they would just blur it
        float one = 2.0 / (geo.z + geo.w);
        float along = (bombobend(r + 0.5 * px, lens) - bombobend(r - 0.5 * px, lens)) * one;
        float across = bombobend(max(r, 0.5), lens) / max(r, 0.5) * px * one;
        float sa = clamp(1.0 - 1.0 / max(along, 0.0001), 0.0, 1.0) * px;
        float sc = clamp(1.0 - 1.0 / max(across, 0.0001), 0.0, 1.0) * px;
        float q = min(r / lens.z, 1.0);
        float drift = rim.w * q * q;
        float n = how.w;
        bool still = sa < 0.01 && sc < 0.01 && drift * r * one < 0.05;
        vec4 sum = vec4(0.0);
        vec3 seen = vec3(0.0);
        vec3 weight = vec3(0.0);
        float count = 0.0;
        for (float i = 0.0; i < 8.0; i += 1.0) {
            if (i >= n || (still && i > 0.5)) { break; }
            // its place along the radius and its color don't go together, so squeezing alone makes no colors
            float turn = (mod(i * 5.0, n) + 0.5) / n - 0.5;
            float hue = still ? 0.0 : (i + 0.5) / n * 2.0 - 1.0;
            float rr = r + (still ? 0.0 : turn * sa);
            float ff = bombobend(rr, lens) * (1.0 + drift * hue);
            float side = still ? 0.0 : (mod(i, 2.0) - 0.5) * 0.5 * sc * (r > 0.5 ? ff / max(rr, 0.5) : 1.0);
            vec2 p = geo.xy + (u * ff + t * side) / geo.zw;
            if (keeps) { p = clamp(p, box.xy, box.zw); }
            vec4 c = sample(src, samplerTransform(src, p)) * bombothere(p, all);
            vec3 w = rim.w > 0.0 && !still ? vec3(max(hue, 0.0), 1.0 - abs(hue), max(-hue, 0.0)) + vec3(0.02) : vec3(1.0);
            sum.rgb += c.rgb * w;
            seen += c.a * w;
            weight += w;
            count += 1.0;
        }
        vec3 rgb = sum.rgb / weight;
        vec3 as = seen / weight;
        float a = max(as.r, max(as.g, as.b));
        if (a <= 0.0) { return vec4(0.0, 0.0, 0.0, (1.0 - ring) * how.y * shape); }
        if (rim.z > 0.0) {
            float d = clamp(r / rim.x, 0.0, 1.0);
            float dark = 1.0 - 0.8 * rim.z * smoothstep(0.45, 1.0, d) * d;
            float white = sample(wht, samplerTransform(wht, vec2(0.5))).r;
            rgb = white > 0.99 ? rgb * dark : bomboVideoToHLG(bomboHLGToVideo(rgb / a) * dark) * a;
        }
        // its edge as it was, not a second time
        float held = keeps ? min(shape / a, 1.0) : 1.0;
        return vec4(rgb * held * ring, a * held * ring + (1.0 - ring) * how.y * shape);
    }
    """

    /// Compiled once (Core Image Kernel Language, like the other kernels here).
    static let kernel: CIKernel? = CIKernel(source: source)
}

// MARK: Pictures with see-through parts

/// Whether a picture or video file really has see-through parts (a sticker GIF, a cut-out): its outline bends with the
/// lens instead of being cut off. Looked at once and kept.
enum SeeThroughMedia {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var known: [String: Bool] = [:]

    static func file(_ file: String?) -> Bool {
        guard let file, !file.isEmpty else { return false }
        lock.lock()
        if let hit = known[file] { lock.unlock(); return hit }
        lock.unlock()
        let url = file.hasPrefix("/") ? URL(fileURLWithPath: file) : Paths.mediaURL(file)
        guard FileManager.default.fileExists(atPath: url.path) else { return false }
        let found = picture(url) ?? video(url)
        lock.lock()
        known[file] = found
        lock.unlock()
        return found
    }

    private static func picture(_ url: URL) -> Bool? {
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil), CGImageSourceGetCount(src) > 0,
              let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 96] as CFDictionary) else { return nil }
        return clear(cg)
    }

    private static func video(_ url: URL) -> Bool {
        final class Box: @unchecked Sendable { var clear = false }
        let box = Box(), done = DispatchSemaphore(value: 0)
        Task.detached {
            defer { done.signal() }
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .video).first,
                  let formats = try? await track.load(.formatDescriptions),
                  formats.contains(where: { CMFormatDescriptionGetExtension($0, extensionKey: kCMFormatDescriptionExtension_ContainsAlphaChannel) as? Bool ?? false })
            else { return }
            // every GIF is written with an alpha channel, also one with nothing see-through
            let g = AVAssetImageGenerator(asset: asset)
            g.maximumSize = CGSize(width: 96, height: 96)
            box.clear = (try? await g.image(at: .zero).image).map(SeeThroughMedia.clear) ?? true
        }
        _ = done.wait(timeout: .now() + 3)
        return box.clear
    }

    /// Anything clearly see-through in it.
    private static func clear(_ cg: CGImage) -> Bool {
        let w = cg.width, h = cg.height
        guard w > 0, h > 0, ![.none, .noneSkipFirst, .noneSkipLast].contains(cg.alphaInfo) else { return false }
        var px = [UInt8](repeating: 0, count: w * h)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGImageAlphaInfo.alphaOnly.rawValue) else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        // (a photo's outermost pixels may be a little see-through after making it smaller)
        return px.filter { $0 < 200 }.count > max(2, w * h / 500)
    }
}

extension Overlay {
    /// A lens bends its outline too: a text, a GIF, a cut-out, a drawn crop.
    var bendsAsShape: Bool {
        if isText || mask != nil || key != nil || crop?.bendsAsShape == true { return true }
        if case .sticker = kind { return !kind.isSolid }
        return SeeThroughMedia.file(kind.mediaFile)
    }
}
