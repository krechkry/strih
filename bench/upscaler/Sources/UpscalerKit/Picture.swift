import Accelerate
import CoreGraphics
import CoreVideo
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A picture as three planes of numbers (red, green, blue; 0...1, the values as they are in the video, not linear).
public struct Picture {
    public let w: Int, h: Int
    public var planes: [[Float]]

    public init(w: Int, h: Int, planes: [[Float]]) {
        precondition(planes.count == 3 && planes.allSatisfy { $0.count == w * h })
        self.w = w
        self.h = h
        self.planes = planes
    }

    public init(w: Int, h: Int, fill: (Int, Int) -> (Float, Float, Float)) {
        var p = [[Float]](repeating: [Float](repeating: 0, count: w * h), count: 3)
        for y in 0..<h {
            for x in 0..<w {
                let c = fill(x, y), i = y * w + x
                p[0][i] = c.0; p[1][i] = c.1; p[2][i] = c.2
            }
        }
        self.init(w: w, h: h, planes: p)
    }

    public var size: String { "\(w)x\(h)" }

    /// Runs `body` on every plane at once.
    public func mapPlanes(w nw: Int, h nh: Int, _ body: @escaping (UnsafePointer<Float>, UnsafeMutablePointer<Float>) -> Void) -> Picture {
        var out = planes.map { _ in [Float](repeating: 0, count: nw * nh) }
        out.withUnsafeMutableBufferPointer { o in
            nonisolated(unsafe) let base = o.baseAddress!
            DispatchQueue.concurrentPerform(iterations: 3) { k in
                planes[k].withUnsafeBufferPointer { s in
                    base[k].withUnsafeMutableBufferPointer { d in body(s.baseAddress!, d.baseAddress!) }
                }
            }
        }
        return Picture(w: nw, h: nh, planes: out)
    }

    public func clamped() -> Picture {
        let n = w * h
        return mapPlanes(w: w, h: h) { s, d in
            var lo: Float = 0, hi: Float = 1
            vDSP_vclip(s, 1, &lo, &hi, d, 1, vDSP_Length(n))
        }
    }

    /// A window of the picture. Outside the edges the last pixel repeats.
    public func window(x: Int, y: Int, w nw: Int, h nh: Int) -> Picture {
        let w = w, h = h
        return mapPlanes(w: nw, h: nh) { s, d in
            for r in 0..<nh {
                let row = s + min(max(y + r, 0), h - 1) * w, out = d + r * nw
                if x >= 0, x + nw <= w {
                    out.update(from: row + x, count: nw)
                } else {
                    for c in 0..<nw { out[c] = row[min(max(x + c, 0), w - 1)] }
                }
            }
        }
    }

    /// Turned by 90 degrees (clockwise or back).
    public func turned(clockwise: Bool) -> Picture {
        let w = w, h = h
        return mapPlanes(w: h, h: w) { s, d in
            for y in 0..<h {
                for x in 0..<w {
                    d[clockwise ? x * h + (h - 1 - y) : (w - 1 - x) * h + y] = s[y * w + x]
                }
            }
        }
    }

    /// Brightness (Rec.709), what the eye judges sharpness by.
    public var luma: [Float] {
        var out = [Float](repeating: 0, count: w * h)
        let n = vDSP_Length(w * h)
        for (k, weight) in [Float(0.2126), 0.7152, 0.0722].enumerated() {
            var c = weight
            vDSP_vsma(planes[k], 1, &c, out, 1, &out, 1, n)
        }
        return out
    }

    /// The same colours with another brightness: every channel moves by the same step.
    public func withLuma(_ y: [Float]) -> Picture {
        let old = luma, n = vDSP_Length(w * h)
        var step = [Float](repeating: 0, count: w * h)
        vDSP_vsub(old, 1, y, 1, &step, 1, n)
        return mapPlanes(w: w, h: h) { s, d in vDSP_vadd(s, 1, step, 1, d, 1, n) }
    }
}

// MARK: Lanczos, the ordinary resize

extension Picture {
    /// Ordinary resize (Lanczos 3, pixel centres kept, smoothed when shrinking), like good editors do it.
    public func resized(w nw: Int, h nh: Int) -> Picture {
        if nw == w, nh == h { return self }
        let across = Taps(from: w, to: nw), down = Taps(from: h, to: nh), w = w, h = h
        return mapPlanes(w: nw, h: nh) { s, d in
            let mid = UnsafeMutablePointer<Float>.allocate(capacity: nw * h)
            defer { mid.deallocate() }
            nonisolated(unsafe) let s = s, d = d, m = mid
            DispatchQueue.concurrentPerform(iterations: h) { y in
                let row = s + y * w, out = m + y * nw
                across.weights.withUnsafeBufferPointer { k in
                    for x in 0..<nw {
                        var v: Float = 0
                        let first = across.first[x], at = x * across.count
                        for t in 0..<across.count { v += k[at + t] * row[min(max(first + t, 0), w - 1)] }
                        out[x] = v
                    }
                }
            }
            DispatchQueue.concurrentPerform(iterations: nh) { y in
                let out = d + y * nw
                vDSP_vclr(out, 1, vDSP_Length(nw))
                for t in 0..<down.count {
                    var k = down.weights[y * down.count + t]
                    vDSP_vsma(m + min(max(down.first[y] + t, 0), h - 1) * nw, 1, &k, out, 1, out, 1, vDSP_Length(nw))
                }
            }
        }
    }

    private struct Taps {
        let count: Int
        var first: [Int] = []
        var weights: [Float] = []

        init(from: Int, to: Int) {
            let ratio = Double(from) / Double(to), wide = max(ratio, 1), reach = 3 * wide
            count = Int(reach.rounded(.up)) * 2 + 1
            func sinc(_ x: Double) -> Double { x == 0 ? 1 : sin(.pi * x) / (.pi * x) }
            for i in 0..<to {
                let centre = (Double(i) + 0.5) * ratio - 0.5, start = Int(centre.rounded(.down)) - count / 2
                let k = (0..<count).map { t -> Double in
                    let x = (Double(start + t) - centre) / wide
                    return abs(x) < 3 ? sinc(x) * sinc(x / 3) : 0
                }
                let sum = k.reduce(0, +)
                first.append(start)
                weights += k.map { Float($0 / sum) }
            }
        }
    }
}

// MARK: Pixel buffers and files

extension Picture {
    /// From a half float RGBA buffer.
    public init(_ b: CVPixelBuffer) {
        precondition(CVPixelBufferGetPixelFormatType(b) == kCVPixelFormatType_64RGBAHalf)
        CVPixelBufferLockBaseAddress(b, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(b, .readOnly) }
        let w = CVPixelBufferGetWidth(b), h = CVPixelBufferGetHeight(b), row = CVPixelBufferGetBytesPerRow(b)
        nonisolated(unsafe) let base = CVPixelBufferGetBaseAddress(b)!
        var red = [Float](repeating: 0, count: w * h), green = red, blue = red
        red.withUnsafeMutableBufferPointer { r in green.withUnsafeMutableBufferPointer { g in blue.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let r = r.baseAddress!, g = g.baseAddress!, b = b.baseAddress!
            DispatchQueue.concurrentPerform(iterations: h) { y in
                let s = (base + y * row).assumingMemoryBound(to: Float16.self), at = y * w
                for x in 0..<w {
                    r[at + x] = Float(s[x * 4]); g[at + x] = Float(s[x * 4 + 1]); b[at + x] = Float(s[x * 4 + 2])
                }
            }
        } } }
        self.init(w: w, h: h, planes: [red, green, blue])
    }

    /// Into a half float RGBA buffer of the same size.
    public func write(to b: CVPixelBuffer) {
        precondition(CVPixelBufferGetWidth(b) == w && CVPixelBufferGetHeight(b) == h)
        CVPixelBufferLockBaseAddress(b, [])
        defer { CVPixelBufferUnlockBaseAddress(b, []) }
        let row = CVPixelBufferGetBytesPerRow(b), w = w
        nonisolated(unsafe) let base = CVPixelBufferGetBaseAddress(b)!
        planes[0].withUnsafeBufferPointer { r in planes[1].withUnsafeBufferPointer { g in planes[2].withUnsafeBufferPointer { b in
            nonisolated(unsafe) let r = r.baseAddress!, g = g.baseAddress!, b = b.baseAddress!
            DispatchQueue.concurrentPerform(iterations: h) { y in
                let d = (base + y * row).assumingMemoryBound(to: Float16.self), at = y * w
                for x in 0..<w {
                    d[x * 4] = Float16(r[at + x]); d[x * 4 + 1] = Float16(g[at + x]); d[x * 4 + 2] = Float16(b[at + x])
                    d[x * 4 + 3] = 1
                }
            }
        } } }
    }

    /// 8 bits per colour, for files and for drawing.
    public var cgImage: CGImage {
        var bytes = [UInt8](repeating: 255, count: w * h * 4)
        for k in 0..<3 {
            planes[k].withUnsafeBufferPointer { s in
                bytes.withUnsafeMutableBufferPointer { d in
                    for i in 0..<(w * h) { d[i * 4 + k] = UInt8(min(max(s[i], 0), 1) * 255 + 0.5) }
                }
            }
        }
        let data = CGDataProvider(data: Data(bytes) as CFData)!
        return CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                       space: Picture.space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: data, decode: nil, shouldInterpolate: false, intent: .defaultIntent)!
    }

    public static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    public init(_ image: CGImage) {
        let w = image.width, h = image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { b in
            let c = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: Picture.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
            c.setFillColor(CGColor(gray: 0.2, alpha: 1))   // behind a see-through picture
            c.fill(CGRect(x: 0, y: 0, width: w, height: h))
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        self.init(w: w, h: h, planes: (0..<3).map { k in (0..<(w * h)).map { Float(bytes[$0 * 4 + k]) / 255 } })
    }

    public init(file: URL) throws {
        guard let s = CGImageSourceCreateWithURL(file as CFURL, nil),
              let full = CGImageSourceCreateImageAtIndex(s, 0, nil) else { throw Trouble("obrázek nejde otevřít: \(file.lastPathComponent)") }
        let info = CGImageSourceCopyPropertiesAtIndex(s, 0, nil) as? [CFString: Any]
        let p = Picture(full)
        switch info?[kCGImagePropertyOrientation] as? Int ?? 1 {
        case 6: self = p.turned(clockwise: true)
        case 8: self = p.turned(clockwise: false)
        case 3: self = p.turned(clockwise: true).turned(clockwise: true)
        default: self = p
        }
    }

    public func save(_ file: URL) throws { try saveImage(cgImage, file) }
}

/// Saves as PNG or JPEG by the name of the file.
public func saveImage(_ image: CGImage, _ file: URL, quality: Double = 0.95) throws {
    let type = file.pathExtension.lowercased() == "png" ? UTType.png : UTType.jpeg
    guard let d = CGImageDestinationCreateWithURL(file as CFURL, type.identifier as CFString, 1, nil) else { throw Trouble("nejde uložit \(file.path)") }
    CGImageDestinationAddImage(d, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
    guard CGImageDestinationFinalize(d) else { throw Trouble("nejde uložit \(file.path)") }
}

public struct Trouble: Error, CustomStringConvertible {
    public let description: String
    public init(_ d: String) { description = d }
}
